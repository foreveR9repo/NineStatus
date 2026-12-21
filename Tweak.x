// NineStatus : overlay isolé dans SpringBoard.
// Volontairement AUCUN %hook : si une API privée change, au pire une option
// ne fait rien. Logos ne sert ici que pour %ctor.

#import <UIKit/UIKit.h>
#import <Network/Network.h>
#import <objc/message.h>
#import "RSBSafety.h"
#import "RSBBarView.h"
#import "RSBSignal.h"

static const NSTimeInterval kRSBTick = 0.5;
static const NSTimeInterval kRSBStableSeconds = 60.0;
static const NSInteger kRSBMaxSceneRetries = 40; // ~20 s

typedef NS_ENUM(NSInteger, RSBMask) {
    RSBMaskNone = 0,       // test visuel : se superpose à la barre native
    RSBMaskOpaque = 1,     // bandeau opaque par-dessus (repli)
    RSBMaskHideNative = 2  // EXPÉRIMENTAL : alpha 0 sur _UIStatusBar
};

#pragma mark - Fenêtre passive

// Fixé AVANT la création de la fenêtre : UIKit peut le lire pendant l'init.
static BOOL gRSBSecure = NO;

@interface RSBWindow : UIWindow
@end

@implementation RSBWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
// À VÉRIFIER SUR DUMP : -[UIWindow _isSecure] (affichage sur l'écran verrouillé).
// Surcharge de NOTRE sous-classe uniquement ; inerte si UIKit ne l'appelle pas.
- (BOOL)_isSecure { return gRSBSecure; }
@end

@interface RSBRootController : UIViewController
@end
@implementation RSBRootController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)prefersStatusBarHidden { return NO; }
@end

#pragma mark - Contrôleur

@interface RSBController : NSObject
+ (instancetype)shared;
- (void)start;
- (void)reloadPreferences;
@end

@implementation RSBController {
    RSBWindow *_window;
    RSBBarView *_bar;
    NSTimer *_timer;
    NSDateFormatter *_formatter;
    nw_path_monitor_t _monitor;
    BOOL _wifiUp;
    RSBSignal *_signal;
    NSInteger _sceneRetries;
    NSString *_lastFingerprint;

    BOOL _enabled, _fake, _lockScreen, _hideCaptured, _hideInCC;
    NSInteger _mask, _theme;
    NSString *_carrier;
    NSMapTable<UIView *, NSNumber *> *_originalAlpha;
    NSHashTable<UIView *> *_cachedBars;
    CFTimeInterval _cachedAt;
    NSString *_hiddenReason;
    BOOL _faulted;
    NSString *_lastWindowSummary;
    UIVisualEffectView *_blur;
    CADisplayLink *_link;
    NSUInteger _frame;
    NSUInteger _resets;
}

+ (instancetype)shared {
    static RSBController *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [RSBController new]; });
    return s;
}

static id RSBPref(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, RSB_DOMAIN));
}
static NSInteger RSBPrefInt(NSString *key, NSInteger fallback) {
    id v = RSBPref(key);
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : fallback;
}

- (void)reloadPreferences {
    CFPreferencesAppSynchronize(RSB_DOMAIN);
    _enabled = RSBPrefInt(@"enabled", 1) != 0;
    _fake = RSBPrefInt(@"fakeData", 0) != 0;
    _lockScreen = RSBPrefInt(@"showOnLockScreen", 1) != 0;
    _hideInCC = RSBPrefInt(@"hideInControlCenter", 0) != 0;
    _hideCaptured = RSBPrefInt(@"hideWhenCaptured", 0) != 0;
    _mask = RSBPrefInt(@"maskMode", RSBMaskHideNative);
    if (_mask < RSBMaskNone || _mask > RSBMaskHideNative) _mask = RSBMaskHideNative;
    RSBLogSetVerbose(RSBPrefInt(@"debugLog", 0) != 0);
    _theme = RSBPrefInt(@"theme", 0);
    id c = RSBPref(@"carrierText");
    _carrier = [c isKindOfClass:NSString.class] ? c : @"";
    RSBLogI(@"reglages : actif=%d factice=%d masque=%ld theme=%ld verrou=%d capture=%d cc=%d",
            _enabled, _fake, (long)_mask, (long)_theme, _lockScreen, _hideCaptured, _hideInCC);
    _lastFingerprint = nil;

    // L'option écran verrouillé impose de recréer la fenêtre.
    if (_window && gRSBSecure != _lockScreen) {
        _window.hidden = YES;
        _window = nil;
        _bar = nil;
    }
}

- (void)start {
    if (_timer) return;
    [self reloadPreferences];

    _formatter = [NSDateFormatter new];
    [_formatter setLocalizedDateFormatFromTemplate:@"jmm"];
    _originalAlpha = [NSMapTable weakToStrongObjectsMapTable];
    [self logSymbols];
    _signal = [RSBSignal new];

    // Ne jamais remettre à NO : SpringBoard s'en sert aussi.
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;

    _monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(_monitor, dispatch_get_main_queue());
    __weak RSBController *weakSelf = self;
    nw_path_monitor_set_update_handler(_monitor, ^(nw_path_t path) {
        RSBController *me = weakSelf;
        if (me) me->_wifiUp = nw_path_get_status(path) == nw_path_status_satisfied
                           && nw_path_uses_interface_type(path, nw_interface_type_wifi);
    });
    nw_path_monitor_start(_monitor);

    _timer = [NSTimer timerWithTimeInterval:kRSBTick target:self
                                   selector:@selector(tick) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (UIWindowScene *)mainScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.screen != UIScreen.mainScreen) continue;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        fallback = ws;
    }
    return fallback;
}

- (BOOL)ensureWindow {
    if (_window) return YES;
    UIWindowScene *scene = [self mainScene];
    if (!scene) {
        if (++_sceneRetries == kRSBMaxSceneRetries) {
            RSBLogE(@"aucune UIWindowScene : overlay desactive");
            [_timer invalidate];
        }
        return NO;
    }
    gRSBSecure = _lockScreen;
    _window = [[RSBWindow alloc] initWithWindowScene:scene];
    _window.frame = scene.screen.bounds;
    // Au-dessus du volet de notifications et de l'écran verrouillé (fenêtres SpringBoard) :
    // sans ça, la barre native réapparaîtrait dans ces menus. Sans interaction, donc sans risque tactile.
    _window.windowLevel = UIWindowLevelAlert + 10000.0;
    _window.userInteractionEnabled = NO;
    _window.backgroundColor = UIColor.clearColor;
    _window.rootViewController = [RSBRootController new];
    _window.rootViewController.view.userInteractionEnabled = NO;

    _blur = [[UIVisualEffectView alloc] initWithEffect:nil];
    _blur.userInteractionEnabled = NO;
    _blur.hidden = YES;
    [_window.rootViewController.view addSubview:_blur];
    _bar = [[RSBBarView alloc] initWithFrame:CGRectZero];
    [_window.rootViewController.view addSubview:_bar];
    RSBLogI(@"overlay cree, ecran %@", NSStringFromCGRect(_window.frame));
    return YES;
}

#pragma mark Barre native (mode expérimental)

- (void)collectViewsOfClass:(Class)cls in:(UIView *)view depth:(NSInteger)depth
                       into:(NSMutableArray *)out {
    if (depth > 12) return; // parcours borné
    if ([view isKindOfClass:cls]) { [out addObject:view]; return; }
    for (UIView *sub in view.subviews) [self collectViewsOfClass:cls in:sub depth:depth + 1 into:out];
}

// _UIStatusBar existe en 17.0.3. À VÉRIFIER SUR APPAREIL : sa présence dans les
// fenêtres de SpringBoard sur 17.4.1.
- (NSArray<UIView *> *)nativeStatusBars {
    Class cls = NSClassFromString(@"_UIStatusBar");
    if (!cls || ![cls isSubclassOfClass:UIView.class]) return @[];
    NSMutableArray *found = [NSMutableArray array];
    NSMutableArray<NSString *> *seen = [NSMutableArray array];
    // Les barres de SpringBoard vivent souvent dans des fenêtres internes, absentes de
    // scene.windows : on ajoute +[UIWindow allWindowsIncludingInternalWindows:onlyVisibleWindows:]
    // (vu dans les headers 17.0.3, signature vérifiée avant l'appel).
    NSMutableOrderedSet<UIWindow *> *windows = [NSMutableOrderedSet orderedSet];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows) [windows addObject:w];
    }
    SEL allSel = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:allSel]) {
        NSMethodSignature *sig = [UIWindow methodSignatureForSelector:allSel];
        if (sig && sig.numberOfArguments == 4 && sig.methodReturnType[0] == '@') {
            id all = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, allSel, YES, NO);
            if ([all isKindOfClass:NSArray.class])
                for (id w in all) if ([w isKindOfClass:UIWindow.class]) [windows addObject:w];
        }
    }
    {
        for (UIWindow *w in windows) {
            if (w == _window) continue;
            NSUInteger before = found.count;
            [self collectViewsOfClass:cls in:w depth:0 into:found];
            [seen addObject:[NSString stringWithFormat:@"%@%@%@", NSStringFromClass(w.class),
                             w.hidden ? @"(cachee)" : @"", found.count > before ? @"*" : @""]];
        }
    }
    // Diagnostic : où vivent réellement les barres ? (une ligne par changement)
    NSString *summary = [seen componentsJoinedByString:@", "];
    if (![summary isEqualToString:_lastWindowSummary]) {
        _lastWindowSummary = [summary copy];
        RSBLogI(@"fenetres (* = _UIStatusBar) : %@", summary);
    }
    return found;
}

// Le parcours des vues est coûteux : résultat réutilisé pendant maxAge secondes.
- (NSArray<UIView *> *)statusBarsNoOlderThan:(CFTimeInterval)maxAge {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (!_cachedBars || now - _cachedAt > maxAge) {
        _cachedBars = [NSHashTable weakObjectsHashTable];
        for (UIView *v in [self nativeStatusBars]) [_cachedBars addObject:v];
        _cachedAt = now;
        RSBLogD(@"barres natives trouvees : %lu", (unsigned long)_cachedBars.allObjects.count);
    }
    return _cachedBars.allObjects;
}

// Applique alpha 0 aux barres natives ; renvoie la couleur de premier plan native.
- (UIColor *)hideNativeBars:(NSArray<UIView *> *)bars {
    UIColor *color = nil;
    for (UIView *v in bars) {
        if (!color) color = [self nativeForeground:v];
        if (v.alpha > 0.0) {
            if (![_originalAlpha objectForKey:v]) [_originalAlpha setObject:@(v.alpha) forKey:v];
            v.alpha = 0.0;
        }
    }
    return color;
}

// iOS remet l'alpha de la barre à 1 pendant ses animations (changement d'app,
// déverrouillage, rotation) : on le corrige à CHAQUE image, pas toutes les 0,5 s.
- (void)startEnforcing {
    if (_link) return;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(enforce:)];
    _link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    RSBLogD(@"surveillance image par image demarree");
}

- (void)stopEnforcing {
    [_link invalidate];
    _link = nil;
}

- (void)enforce:(CADisplayLink *)link {
    if (_faulted) return;
    @try {
        for (UIView *v in _originalAlpha.keyEnumerator.allObjects) {
            BOOL reset = v.alpha != 0.0 || v.layer.opacity != 0.0;
            if (v.alpha != 0.0) v.alpha = 0.0;
            // Une animation d'opacité en cours ferait réapparaître la barre malgré alpha 0.
            if ([v.layer animationForKey:@"opacity"]) { [v.layer removeAnimationForKey:@"opacity"]; reset = YES; }
            if (reset && (++_resets % 20) == 1)
                RSBLogD(@"iOS a retabli la barre native (%lu fois), recachee", (unsigned long)_resets);
        }
        // Nouvelle instance de barre (changement d'app, rotation) : nouveau balayage ~4 fois/s.
        if ((++_frame % 15) == 0 && _originalAlpha.count)
            [self hideNativeBars:[self statusBarsNoOlderThan:0.0]];
    } @catch (NSException *e) {
        _faulted = YES;
        RSBLogE(@"EXCEPTION surveillance, overlay coupe : %@ %@", e.name, e.reason);
        [self stopEnforcing];
        _window.hidden = YES;
        [self restoreNative];
    }
}

- (void)restoreNative {
    [self stopEnforcing];
    for (UIView *v in _originalAlpha.keyEnumerator.allObjects)
        v.alpha = [_originalAlpha objectForKey:v].doubleValue;
    [_originalAlpha removeAllObjects];
}

// Rapport au démarrage : ce qui existe réellement sur cet appareil.
- (void)logSymbols {
    NSDictionary<NSString *, NSString *> *probes = @{
        @"SBTelephonyManager": @"telephonyStateProvider",
        @"STWifiStatusDomain": @"data",
        @"CoreTelephonyClient": @"getSignalStrengthInfo:error:",
        @"SBWiFiManager": @"signalStrengthBars",
        @"_UIStatusBar": @"currentAggregatedData",
        @"SBControlCenterController": @"isVisible",
        @"SBReachabilityManager": @"reachabilityModeActive",
        @"SBLockScreenManager": @"isUILocked",
    };
    for (NSString *name in probes) {
        Class cls = NSClassFromString(name);
        BOOL ok = cls && [cls instancesRespondToSelector:NSSelectorFromString(probes[name])];
        RSBLogI(@"symbole %@ %@ : %@", name, probes[name],
                ok ? @"ok" : (cls ? @"SELECTEUR ABSENT" : @"CLASSE ABSENTE"));
    }
}

- (void)noteHidden:(NSString *)reason {
    if (reason == _hiddenReason || [reason isEqualToString:_hiddenReason]) return;
    _hiddenReason = [reason copy];
    RSBLogI(@"overlay %@%@", reason ? @"masque : " : @"affiche", reason ?: @"");
}

// À VÉRIFIER SUR DUMP : -[_UIStatusBar foregroundColor]
- (UIColor *)nativeForeground:(UIView *)bar {
    SEL sel = NSSelectorFromString(@"foregroundColor");
    if (![bar respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [bar methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
    id color = ((id (*)(id, SEL))objc_msgSend)(bar, sel);
    return [color isKindOfClass:UIColor.class] ? color : nil;
}

#pragma mark État

- (NSString *)reasonToHide {
    UIScreen *screen = UIScreen.mainScreen;
    if (_hideCaptured && screen.isCaptured) return @"enregistrement";

    // iPhone en paysage : iOS masque la barre, nous aussi.
    CGSize s = _window.bounds.size;
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && s.width > s.height)
        return @"paysage";

    // Vus en 17.0.3, À VÉRIFIER SUR APPAREIL en 17.4.1.
    // Si le symbole manque, elles valent NO (aucun crash, pas de masquage).
    if (_hideInCC && RSBReadPrivateBool(@"SBControlCenterController", @"sharedInstanceIfExists", @"isVisible"))
        return @"Control Center";
    if (_hideInCC && RSBReadPrivateBool(@"SBReachabilityManager", @"sharedInstance", @"reachabilityModeActive"))
        return @"Reachability";
    if (!_lockScreen &&
        RSBReadPrivateBool(@"SBLockScreenManager", @"sharedInstanceIfExists", @"isUILocked"))
        return @"ecran verrouille";
    return nil;
}

- (RSBState *)currentState {
    RSBState *st = [RSBState new];
    st.carrier = _carrier;
    if (_fake) {
        st.time = @"20:51"; st.cellBars = 3; st.wifiLevel = 3; st.battery = 100;
        if (!st.carrier.length) st.carrier = @"O2-UK";
        return st;
    }
    st.time = [_formatter stringFromDate:NSDate.date];
    // Cellulaire : CoreTelephony, sinon barre native.
    // Wi-Fi : SBWiFiManager, sinon barre native, sinon connecté / non connecté.
    // Ordre : télécom iOS (comme la barre native), CoreTelephony, barre native.
    NSInteger telDots = -1;
    NSString *telCarrier = nil;
    [RSBSignal readTelephonyDots:&telDots carrier:&telCarrier];
    if (!st.carrier.length && telCarrier.length) st.carrier = telCarrier;
    [_signal refreshCellular];
    st.cellBars = telDots >= 0 ? telDots : _signal.cellDots;
    st.wifiLevel = [_signal wifiLevel];
    if (st.cellBars < 0 || st.wifiLevel < 0 || !st.carrier.length) {
        NSArray<UIView *> *bars = [self statusBarsNoOlderThan:5.0];
        if (st.cellBars < 0) st.cellBars = [RSBSignal nativeCellDotsFromBars:bars];
        if (st.wifiLevel < 0) st.wifiLevel = [RSBSignal nativeWifiLevelFromBars:bars];
        if (!st.carrier.length) st.carrier = [RSBSignal nativeCarrierFromBars:bars] ?: @"";
    }
    if (st.wifiLevel < 0) st.wifiLevel = _wifiUp ? 3 : 0;
    UIDevice *dev = UIDevice.currentDevice;
    float level = dev.batteryLevel;
    st.battery = level < 0 ? -1 : (NSInteger)lroundf(level * 100.0f);
    st.charging = dev.batteryState == UIDeviceBatteryStateCharging;
    return st;
}

- (void)deactivate {
    _window.hidden = YES;
    [self restoreNative];
    _lastFingerprint = nil;
}

// Coupe-circuit à chaud : une NSException coupe l'overlay jusqu'au respring.
// (Ne couvre pas un accès mémoire invalide, qu'on ne doit pas masquer.)
- (void)tick {
    if (_faulted) return;
    @try {
        [self update];
    } @catch (NSException *e) {
        _faulted = YES;
        RSBLogE(@"EXCEPTION, overlay coupe : %@ %@\n%@", e.name, e.reason, e.callStackSymbols);
        [_timer invalidate];
        _window.hidden = YES;
        [self restoreNative];
    }
}

- (void)update {
    NSString *off = !_enabled ? @"desactive dans les reglages"
                  : (RSBKillSwitchPresent() ? @"kill switch" : nil);
    if (off) { [self noteHidden:off]; [self deactivate]; return; }
    if (![self ensureWindow]) return;
    NSString *reason = [self reasonToHide];
    if (reason) { [self noteHidden:reason]; [self deactivate]; return; }

    UIColor *nativeColor = nil;
    NSInteger mask = _mask;
    if (mask == RSBMaskHideNative) {
        NSArray<UIView *> *bars = [self statusBarsNoOlderThan:0.0];
        // Pas de _UIStatusBar trouvée : repli sur le bandeau flou (jamais deux barres visibles).
        if (!bars.count && !_originalAlpha.count) {
            static dispatch_once_t once;
            dispatch_once(&once, ^{ RSBLogE(@"_UIStatusBar introuvable : repli sur le bandeau flou"); });
            mask = RSBMaskOpaque;
        }
        if (bars.count) {
            nativeColor = [self hideNativeBars:bars];
            [self startEnforcing];
        }
    }
    if (mask != RSBMaskHideNative && _originalAlpha.count) [self restoreNative];

    _window.hidden = NO; // jamais makeKeyAndVisible
    [self noteHidden:nil];

    // Géométrie issue uniquement de la fenêtre et de ses safe area insets.
    UIEdgeInsets safe = _window.safeAreaInsets;
    CGRect frame = CGRectMake(0, 0, CGRectGetWidth(_window.bounds), MAX(safe.top, 20.0));

    BOOL dark = _theme == 2 ? NO : (_theme == 1 ? YES :
                _window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    // Bandeau flou : texte noir en clair, blanc en sombre. Sans bandeau : couleur de la barre native.
    UIColor *fg = dark ? UIColor.whiteColor : UIColor.blackColor;
    UIColor *bg = UIColor.clearColor;
    if (mask == RSBMaskHideNative && _theme == 0) fg = nativeColor ?: UIColor.whiteColor;

    RSBState *state = [self currentState];
    NSString *print = [NSString stringWithFormat:@"%@|%@|%@|%ld|%d", state.fingerprint,
                       NSStringFromCGRect(frame), fg, (long)mask, dark];
    if ([print isEqualToString:_lastFingerprint]) return; // rien à redessiner
    _lastFingerprint = print;

    _blur.hidden = mask != RSBMaskOpaque;
    _blur.frame = frame;
    _blur.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    _blur.effect = mask == RSBMaskOpaque
        ? [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial] : nil;
    _bar.frame = frame;
    _bar.backgroundColor = bg;
    _bar.foreground = fg;
    _bar.state = state;
    RSBLogD(@"dessin : cell=%ld wifi=%ld batterie=%ld", (long)state.cellBars,
            (long)state.wifiLevel, (long)state.battery);
    [_bar setNeedsDisplay];
}

@end

#pragma mark - Initialisation

static void RSBPrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                            const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[RSBController shared] reloadPreferences]; });
}

static void RSBStart(void) {
    [[RSBController shared] start];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        RSBPrefsChanged, RSB_NOTIFY, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRSBStableSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        RSBDisarmBootSentinel();
        RSBLogI(@"demarrage stable, compteur remis a zero");
    });
}

%ctor {
    @autoreleasepool {
        if (!RSBEnvironmentIsSafe()) return;
        if (RSBKillSwitchPresent()) {
            RSBLogI(@"kill switch present au lancement : overlay en attente");
        }
        NSInteger failures = RSBBootFailures();
        RSBLogI(@"---- chargement 0.4.3, %@ ----", NSProcessInfo.processInfo.operatingSystemVersionString);
        if (failures > 0)
            RSBLogE(@"%ld demarrage(s) precedent(s) non stabilise(s) : voir CrashReporter", (long)failures);
        if (!RSBArmBootSentinel()) {
            RSBLogE(@"coupe-circuit anti-boucle actif : tweak inerte");
            return;
        }
        RSBLogI(@"arme : attente de la fin du lancement de SpringBoard");
        // On ne touche à aucune UI avant la fin du lancement de SpringBoard.
        __block id token = [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
            [NSNotificationCenter.defaultCenter removeObserver:token];
            token = nil;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ RSBStart(); });
        }];
    }
}
