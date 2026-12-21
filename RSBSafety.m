#import "RSBSafety.h"
#import <objc/message.h>
#import <rootless.h>

static const NSInteger kRSBMaxFailedBoots = 3;
static NSString *const kRSBSentinel =
    @"/var/mobile/Library/Preferences/com.raphetsoso.ninestatus.boot";
static NSString *const kRSBUserFlag =
    @"/var/mobile/Library/Preferences/com.raphetsoso.ninestatus.disable";

BOOL RSBEnvironmentIsSafe(void) {
    // 1. SpringBoard uniquement (en plus du filtre .plist).
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return NO;

    // 2. Safe Mode : normalement le loader n'injecte pas, double vérification.
    if (getenv("_SafeMode") || getenv("_MSSafeMode")) return NO;

    // 3. Versions testables seulement. Une mise à jour majeure désactive le tweak.
    NSInteger major = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    return major == 16 || major == 17;
}

NSInteger RSBBootFailures(void) {
    return [NSString stringWithContentsOfFile:kRSBSentinel
                                     encoding:NSUTF8StringEncoding error:NULL].integerValue;
}

BOOL RSBArmBootSentinel(void) {
    NSInteger count = RSBBootFailures();
    if (count >= kRSBMaxFailedBoots) return NO;

    // Fail closed : sans compteur fiable, pas d'overlay.
    return [[@(count + 1) stringValue] writeToFile:kRSBSentinel atomically:YES
                                          encoding:NSUTF8StringEncoding error:NULL];
}

void RSBDisarmBootSentinel(void) {
    [NSFileManager.defaultManager removeItemAtPath:kRSBSentinel error:NULL];
}

BOOL RSBKillSwitchPresent(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    return [fm fileExistsAtPath:ROOT_PATH_NS(@"/etc/ninestatus.disable")]
        || [fm fileExistsAtPath:kRSBUserFlag];
}

// Vérifie le type de retour avant tout objc_msgSend typé.
static BOOL RSBReturnTypeIs(id target, SEL sel, const char *accepted) {
    if (![target respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2) return NO;
    return strchr(accepted, sig.methodReturnType[0]) != NULL;
}

BOOL RSBReadPrivateBool(NSString *className, NSString *singletonSel, NSString *boolSel) {
    Class cls = NSClassFromString(className);
    if (!cls) return NO;

    SEL shared = NSSelectorFromString(singletonSel);
    SEL flag = NSSelectorFromString(boolSel);
    if (!RSBReturnTypeIs(cls, shared, "@")) return NO;

    // Les casts typés d'objc_msgSend sont sûrs vis-à-vis de PAC (arm64e).
    id instance = ((id (*)(id, SEL))objc_msgSend)(cls, shared);
    if (!instance || !RSBReturnTypeIs(instance, flag, "Bc")) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(instance, flag);
}
