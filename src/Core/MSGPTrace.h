// Trace entry points emit at os_log's default level, so they survive into a
// `log collect` archive; MSGPLog (MSGPlus.h) uses NSLog under DEBUG only.

#import <Foundation/Foundation.h>
#import <os/log.h>

NS_ASSUME_NONNULL_BEGIN

// C linkage: these live in a plain .m, every .xm call site in Objective-C++.
#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - The log handle

os_log_t MSGPTraceLog(void);

#pragma mark - The record

void MSGPLogRecord(BOOL ok, NSString *_Nullable tag, NSString *message);

void MSGPTraceEmit(NSString *line);

NSUInteger MSGPLogLineCount(void);

NSString *MSGPTraceFilePath(void);

/// YES once the record landed in the shared App-Group container rather than
/// this process's own Caches directory.
BOOL MSGPTraceFileIsShared(void);

void MSGPLogClear(void);

/// Clears once every twelve hours (00:00 and 12:00 UTC), and the record also
/// restarts on its own at 10,000 lines. Call at launch.
void MSGPLogClearIfDue(void);

#pragma mark - Feature diagnostics

void MSGPDiag(NSString *feature, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

void MSGPDiagFail(NSString *feature, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

/// Our own work inside a hook, after %orig: an exception a host change raises
/// is recorded under `feature` and swallowed, so it costs the feature, not the app.
#define MSGP_GUARD(feature, ...)                                                   \
    @try {                                                                         \
        __VA_ARGS__;                                                               \
    } @catch (NSException *exception) {                                            \
        MSGPDiagFail(feature, @"%@: %@", exception.name, exception.reason);        \
    }

#pragma mark - Fire accounting

void MSGPTraceDidFire(const char *name);

#pragma mark - Export

NSString *MSGPLogExportText(void);

NSURL *_Nullable MSGPLogWriteExportFile(void);

#pragma mark - Device information

/// Preferred over UIDevice.name, which is what the owner called the phone.
NSString *MSGPDeviceDisplayName(void);

void MSGPResolveDeviceName(void);

#ifdef __cplusplus
}
#endif

/// One line the first time this call site is reached. The latch is
/// deliberately unsynchronized: a lock on a layout path is the worse risk.
#define MSGPTraceFire(name)                                                     \
    do {                                                                       \
        static BOOL _msgp_fired = NO;                                           \
        if (!_msgp_fired) { _msgp_fired = YES; MSGPTraceDidFire(name); }           \
    } while (0)

#define MSGPTraceEvent(name, fmt, ...)                                          \
    MSGPTraceEmit([NSString stringWithFormat:@"%s · %@", (name),                 \
                  [NSString stringWithFormat:(fmt), ##__VA_ARGS__]])

#define MSGPTraceLine(fmt, ...)                                                 \
    MSGPTraceEmit([NSString stringWithFormat:(fmt), ##__VA_ARGS__])

NS_ASSUME_NONNULL_END
