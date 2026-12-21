#import "RSBLogger.h"
#import <os/log.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *const kPath = "/var/mobile/Library/Logs/NineStatus.log";
static const char *const kOld  = "/var/mobile/Library/Logs/NineStatus.log.1";
static const off_t kMaxBytes = 256 * 1024;
static BOOL gVerbose = NO;

void RSBLogSetVerbose(BOOL verbose) { gVerbose = verbose; }

void RSBLogWrite(RSBLogLevel level, NSString *format, ...) {
    if (level == RSBLogDebug && !gVerbose) return;

    static dispatch_queue_t queue;
    static os_log_t oslog;
    static NSDateFormatter *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.raphetsoso.ninestatus.log", DISPATCH_QUEUE_SERIAL);
        oslog = os_log_create("com.raphetsoso.ninestatus", "tweak");
        stamp = [NSDateFormatter new];
        stamp.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        stamp.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });

    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    os_log_with_type(oslog, level == RSBLogError ? OS_LOG_TYPE_ERROR : OS_LOG_TYPE_DEFAULT,
                     "%{public}@", message);

    // Synchrone : la dernière ligne avant un crash doit être sur le disque.
    // Volume faible (seuls les changements sont journalisés).
    dispatch_sync(queue, ^{
        struct stat st;
        if (stat(kPath, &st) == 0 && st.st_size > kMaxBytes) rename(kPath, kOld);
        int fd = open(kPath, O_WRONLY | O_APPEND | O_CREAT, 0644);
        if (fd < 0) return;
        NSString *line = [NSString stringWithFormat:@"%@ %c %@\n",
            [stamp stringFromDate:NSDate.date], "DIE"[level], message];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (write(fd, data.bytes, data.length) < 0) { /* disque plein : on ignore */ }
        close(fd);
    });
}
