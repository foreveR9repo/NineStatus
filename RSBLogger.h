#import <Foundation/Foundation.h>

// Journal double : os_log (subsystem com.raphetsoso.ninestatus) et fichier
// /var/mobile/Library/Logs/NineStatus.log (+ .1 après rotation à 256 Ko).
// Aucune donnée personnelle (ni nom d'opérateur, ni nom de réseau).
// Aucun gestionnaire de signaux : les crashs restent au CrashReporter.
typedef NS_ENUM(NSInteger, RSBLogLevel) { RSBLogDebug, RSBLogInfo, RSBLogError };

void RSBLogSetVerbose(BOOL verbose);
void RSBLogWrite(RSBLogLevel level, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

#define RSBLogD(...) RSBLogWrite(RSBLogDebug, __VA_ARGS__)
#define RSBLogI(...) RSBLogWrite(RSBLogInfo, __VA_ARGS__)
#define RSBLogE(...) RSBLogWrite(RSBLogError, __VA_ARGS__)
