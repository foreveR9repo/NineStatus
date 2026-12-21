#import "RSBSignal.h"
#import "RSBSafety.h"
#import <objc/message.h>

// Vérifie existence, nombre d'arguments et type de retour avant d'appeler.
static BOOL RSBCan(id target, SEL sel, NSUInteger args, const char *types) {
    if (!target || ![target respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    return sig && sig.numberOfArguments == args + 2 && strchr(types, sig.methodReturnType[0]);
}

static id RSBObject(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (!RSBCan(target, sel, 0, "@")) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

static BOOL RSBBool(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (!RSBCan(target, sel, 0, "Bc")) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
}

// int ('i') ou long long ('q').
static NSInteger RSBInteger(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (RSBCan(target, sel, 0, "qQ")) return (NSInteger)((long long (*)(id, SEL))objc_msgSend)(target, sel);
    if (RSBCan(target, sel, 0, "i")) return ((int (*)(id, SEL))objc_msgSend)(target, sel);
    return -1;
}

static NSInteger RSBScaleToDots(NSInteger bars, NSInteger max) {
    if (bars < 0 || max <= 0) return -1;
    return MIN(5, (NSInteger)lround(bars * 5.0 / max));
}

@implementation RSBSignal {
    dispatch_queue_t _queue;
    dispatch_queue_t _clientQueue; // callbacks du client, JAMAIS _queue
    BOOL _broken;         // sur _queue : exception => source coupée
    BOOL _stuckLogged;
    id _client;           // CoreTelephonyClient, utilisé uniquement sur _queue
    BOOL _pending;        // thread principal
    CFTimeInterval _last; // thread principal
}

static NSString *gLastTelephonyLog;

+ (BOOL)readTelephonyDots:(NSInteger *)dots carrier:(NSString **)carrier {
    *dots = -1;
    *carrier = nil;
    Class cls = NSClassFromString(@"SBTelephonyManager");
    id manager = (cls && RSBCan(cls, NSSelectorFromString(@"sharedTelephonyManager"), 0, "@"))
        ? RSBObject(cls, @"sharedTelephonyManager") : nil;
    id provider = RSBObject(manager, @"telephonyStateProvider");
    SEL slotSel = NSSelectorFromString(@"subscriptionInfoForSlot:");
    if (!provider || !RSBCan(provider, slotSel, 1, "@")) return NO;

    // Slots 1 et 2 : celui qui porte les données, sinon celui qui a le plus de barres.
    id best = nil;
    NSInteger bestScore = -1;
    for (long long slot = 1; slot <= 2; slot++) {
        id info = ((id (*)(id, SEL, long long))objc_msgSend)(provider, slotSel, slot);
        if (!info) continue;
        NSInteger score = MAX(RSBInteger(info, @"signalStrengthBars"), 0)
            + (RSBBool(info, @"isProvidingDataConnection") ? 100 : 0)
            + (RSBBool(info, @"isPreferredForDataConnections") ? 50 : 0);
        if (score > bestScore) { bestScore = score; best = info; }
    }
    if (!best) return NO;

    NSInteger bars = RSBInteger(best, @"signalStrengthBars");
    NSInteger max = RSBInteger(best, @"maxSignalStrengthBars");
    id name = RSBObject(best, @"operatorName");
    if ([name isKindOfClass:NSString.class] && [name length]) *carrier = name;
    *dots = RSBScaleToDots(bars, max > 0 ? max : 4);

    NSString *line = [NSString stringWithFormat:@"telephonie : barres=%ld max=%ld -> %ld/5, operateur %@",
                      (long)bars, (long)max, (long)*dots, *carrier ? @"lu" : @"absent"];
    if (![line isEqualToString:gLastTelephonyLog]) { gLastTelephonyLog = line; RSBLogI(@"%@", line); }
    return YES;
}

- (instancetype)init {
    if ((self = [super init])) {
        _cellDots = -1;
        _queue = dispatch_queue_create("com.raphetsoso.ninestatus.ct", DISPATCH_QUEUE_SERIAL);
        _clientQueue = dispatch_queue_create("com.raphetsoso.ninestatus.ct.client",
                                             DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

// Sur _queue : ces appels font de l'XPC, jamais sur le thread principal.
- (NSInteger)queryCellDots {
    if (!_client) {
        Class cls = NSClassFromString(@"CoreTelephonyClient");
        SEL init = NSSelectorFromString(@"initWithQueue:");
        if (!cls || ![cls instancesRespondToSelector:init]) return -1;
        // Un init consomme self et rend +1 : le cast doit le dire à ARC,
        // sinon sur-libération possible.
        typedef id (*RSBInit)(__attribute__((ns_consumed)) id, SEL, dispatch_queue_t)
            __attribute__((ns_returns_retained));
        _client = ((RSBInit)objc_msgSend)([cls alloc], init, _clientQueue);
    }

    SEL ctxSel = NSSelectorFromString(@"getCurrentDataSubscriptionContextSync:");
    SEL infoSel = NSSelectorFromString(@"getSignalStrengthInfo:error:");
    if (!RSBCan(_client, ctxSel, 1, "@") || !RSBCan(_client, infoSel, 2, "@")) return -1;

    NSError *__autoreleasing error = nil;
    id context = ((id (*)(id, SEL, NSError *__autoreleasing *))objc_msgSend)(_client, ctxSel, &error);
    id info = context ? ((id (*)(id, SEL, id, NSError *__autoreleasing *))objc_msgSend)
                            (_client, infoSel, context, &error) : nil;
    if (!info) {
        NSError *reason = error;
        static dispatch_once_t once;
        // (une seule ligne : l'échec se répète toutes les 2 s)
        dispatch_once(&once, ^{
            RSBLogE(@"CoreTelephony sans reponse : %@", reason);
        });
        return -1;
    }

    NSNumber *bars = RSBObject(info, @"displayBars") ?: RSBObject(info, @"bars");
    NSNumber *max = RSBObject(info, @"maxDisplayBars");
    if (![bars isKindOfClass:NSNumber.class]) return -1;
    NSInteger top = [max isKindOfClass:NSNumber.class] && max.integerValue > 0 ? max.integerValue : 4;
    return RSBScaleToDots(bars.integerValue, top);
}

- (void)refreshCellular {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (_pending) {
        if (!_stuckLogged && now - _last > 30.0) {
            _stuckLogged = YES;
            RSBLogE(@"CoreTelephony bloque depuis plus de 30 s");
        }
        return;
    }
    if (now - _last < 2.0) return;
    _pending = YES;
    _last = now;
    dispatch_async(_queue, ^{
        NSInteger dots = -1;
        if (!self->_broken) {
            // Une NSException non attrapée ici ferait tomber SpringBoard.
            @try {
                dots = [self queryCellDots];
            } @catch (NSException *e) {
                self->_broken = YES;
                RSBLogE(@"exception CoreTelephony, source coupee : %@ %@", e.name, e.reason);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (dots != self->_cellDots)
                RSBLogI(@"cellulaire CoreTelephony : %ld/5", (long)dots);
            self->_cellDots = dots;
            self->_pending = NO;
        });
    });
}

static NSString *gLastWifiLog;

// iOS 17 : la barre lit STWifiStatusDomain (via SBTelephonyManager.wifiDomain.data).
// L'ancien SBWiFiManager peut rester à 0 barre : c'est ce qui donnait « toujours 1 ».
- (NSInteger)wifiLevelFromStatusDomain {
    Class tcls = NSClassFromString(@"SBTelephonyManager");
    id manager = (tcls && RSBCan(tcls, NSSelectorFromString(@"sharedTelephonyManager"), 0, "@"))
        ? RSBObject(tcls, @"sharedTelephonyManager") : nil;
    id data = RSBObject(RSBObject(manager, @"wifiDomain"), @"data");
    if (!data || !RSBCan(data, NSSelectorFromString(@"signalStrengthBars"), 0, "qQ")) return -1;
    BOOL active = RSBBool(data, @"isWifiActive");
    NSInteger bars = RSBInteger(data, @"signalStrengthBars");
    NSString *line = [NSString stringWithFormat:@"wifi domaine : actif=%d barres=%ld", active, (long)bars];
    if (![line isEqualToString:gLastWifiLog]) { gLastWifiLog = line; RSBLogI(@"%@", line); }
    if (!active) return 0;
    return MAX(0, MIN(3, bars));
}

- (NSInteger)wifiLevel {
    NSInteger fromDomain = [self wifiLevelFromStatusDomain];
    if (fromDomain >= 0) return fromDomain;
    Class cls = NSClassFromString(@"SBWiFiManager");
    id manager = cls ? RSBObject(cls, @"sharedInstance") : nil;
    if (!RSBCan(manager, NSSelectorFromString(@"isAssociated"), 0, "Bc")) return -1;
    if (!RSBBool(manager, @"isPowered") || !RSBBool(manager, @"isAssociated")) return 0;
    NSInteger bars = RSBInteger(manager, @"signalStrengthBars");
    return bars < 0 ? -1 : MAX(1, MIN(3, bars));
}

// Première entrée active trouvée : _UIStatusBarData -> cellularEntry / wifiEntry.
+ (id)entry:(NSString *)name inBars:(NSArray<UIView *> *)bars {
    for (UIView *bar in bars) {
        id data = RSBObject(bar, @"currentAggregatedData") ?: RSBObject(bar, @"currentData");
        id entry = RSBObject(data, name);
        if (entry && RSBBool(entry, @"isEnabled")) return entry;
    }
    return nil;
}

+ (NSInteger)nativeCellDotsFromBars:(NSArray<UIView *> *)bars {
    id entry = [self entry:@"cellularEntry" inBars:bars];
    return entry ? RSBScaleToDots(RSBInteger(entry, @"displayValue"), 4) : -1;
}

+ (NSInteger)nativeWifiLevelFromBars:(NSArray<UIView *> *)bars {
    id entry = [self entry:@"wifiEntry" inBars:bars];
    NSInteger value = entry ? RSBInteger(entry, @"displayValue") : -1;
    return value < 0 ? -1 : MIN(3, value);
}

+ (NSString *)nativeCarrierFromBars:(NSArray<UIView *> *)bars {
    id value = RSBObject([self entry:@"cellularEntry" inBars:bars], @"string");
    return [value isKindOfClass:NSString.class] ? value : nil;
}
@end
