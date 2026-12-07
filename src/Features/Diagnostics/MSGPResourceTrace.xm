// Startup-only, metadata-only tracing for standard NSURLSession requests.
// Never records paths, query strings, headers, bodies or error descriptions.
#import <Foundation/Foundation.h>
#import "MSGPlus.h"
#import "MSGPTrace.h"
#import <objc/runtime.h>
#include <string.h>

static NSTimeInterval gMSGPResourceTraceStart;
static NSUInteger gMSGPResourceTraceCount;
static NSObject *gMSGPResourceTraceLock;
static NSUInteger gMSGPLanguageTasksObserved;
static const void *kMSGPObservedTask = &kMSGPObservedTask;
static void MSGPResourceEnd(NSUInteger identifier, NSURLResponse *response, NSError *error, long long bytes);

static NSString *MSGPResourceSearchText(NSURL *url, NSData *body) {
    NSString *path = url.path.lowercaseString ?: @"";
    // Inspect only small in-memory bodies for category keywords; never log them.
    if (body.length && body.length <= 65536) {
        NSString *bodyText = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (bodyText) {
            NSString *decoded = bodyText.stringByRemovingPercentEncoding ?: bodyText;
            path = [path stringByAppendingString:decoded.lowercaseString];
        }
    }
    return path;
}

static NSString *MSGPResourceCategory(NSURL *url, NSData *body) {
    NSString *path = MSGPResourceSearchText(url, body);
    NSString *category = @"other";
    if ([path containsString:@"lang"] || [path containsString:@"locale"] || [path containsString:@"fbt"]) category = @"language";
    else if ([path containsString:@"audio"] || [path containsString:@"sound"] || [path containsString:@"notif"]) category = @"audio";
    return category;
}

static NSString *MSGPLanguageOperationHint(NSURL *url, NSData *body) {
    NSString *text = MSGPResourceSearchText(url, body);
    if ([text containsString:@"languagepackresolvefbtv2"]) return @"LanguagePackResolveFbtV2";
    if ([text containsString:@"languagepackresolvefbt"]) return @"LanguagePackResolveFbt";
    if ([text containsString:@"fbt_language_pack"]) return @"fbt_language_pack";
    if ([text containsString:@"language_pack"]) return @"language_pack";
    return @"unidentified";
}

static NSUInteger MSGPResourceStart(NSURL *url, NSString *method, NSData *body) {
    if (!url || NSProcessInfo.processInfo.systemUptime - gMSGPResourceTraceStart > 300) return 0;
    NSUInteger identifier = 0;
    @synchronized (gMSGPResourceTraceLock) {
        if (gMSGPResourceTraceCount < 250) identifier = ++gMSGPResourceTraceCount;
    }
    if (!identifier) return 0;
    NSString *category = MSGPResourceCategory(url, body);
    MSGPDiag(@"resource", @"start=%lu method=%@ host=%@ category=%@ operation=%@", (unsigned long)identifier,
             method ?: @"GET", url.host.lowercaseString ?: @"none", category,
             [category isEqualToString:@"language"] ? MSGPLanguageOperationHint(url, body) : @"none");
    return identifier;
}

// Observe public task state without changing delegate methods or callbacks.
// Keep at most 40 candidate tasks alive for up to 90 seconds so a fast task
// remains observable; this is diagnostic instrumentation, not app behavior.
static void MSGPPollLanguageTask(NSURLSessionTask *task, NSUInteger identifier, NSUInteger attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSURLSessionTask *observed = task;
        NSURLSessionTaskState state = observed.state;
        if (state == NSURLSessionTaskStateCompleted) {
            MSGPResourceEnd(identifier, observed.response, observed.error, observed.countOfBytesReceived);
        } else if (attempt >= 45) {
            MSGPDiag(@"resource", @"observe=%lu still_not_complete state=%ld after=90s", (unsigned long)identifier, (long)state);
        } else {
            MSGPPollLanguageTask(observed, identifier, attempt + 1);
        }
    });
}

static void MSGPObserveLanguageTask(NSURLSessionTask *task, NSUInteger identifier, NSURL *url, NSData *body) {
    if (!task || !identifier || ![MSGPResourceCategory(url, body) isEqualToString:@"language"]) return;
    @synchronized (gMSGPResourceTraceLock) {
        if (gMSGPLanguageTasksObserved >= 40 || objc_getAssociatedObject(task, kMSGPObservedTask)) return;
        objc_setAssociatedObject(task, kMSGPObservedTask, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ++gMSGPLanguageTasksObserved;
    }
    MSGPDiag(@"resource", @"observe=%lu delegate_task", (unsigned long)identifier);
    MSGPPollLanguageTask(task, identifier, 1);
}

static void MSGPResourceEnd(NSUInteger identifier, NSURLResponse *response, NSError *error, long long bytes) {
    if (!identifier) return;
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    MSGPDiag(@"resource", @"end=%lu status=%ld errorDomain=%@ errorCode=%ld bytes=%lld",
             (unsigned long)identifier, (long)status, error.domain ?: @"none", (long)error.code, bytes);
}

%group MSGPResourceTrace
%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completion {
    NSUInteger identifier = MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    if (!identifier || !completion) return %orig;
    return %orig(request, ^(NSData *data, NSURLResponse *response, NSError *error) {
        MSGPResourceEnd(identifier, response, error, data ? (long long)data.length : -1);
        completion(data, response, error);
    });
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completion {
    NSUInteger identifier = MSGPResourceStart(url, @"GET", nil);
    if (!identifier || !completion) return %orig;
    return %orig(url, ^(NSData *data, NSURLResponse *response, NSError *error) {
        MSGPResourceEnd(identifier, response, error, data ? (long long)data.length : -1);
        completion(data, response, error);
    });
}

- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))completion {
    NSUInteger identifier = MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    if (!identifier || !completion) return %orig;
    return %orig(request, ^(NSURL *location, NSURLResponse *response, NSError *error) {
        MSGPResourceEnd(identifier, response, error, response.expectedContentLength);
        completion(location, response, error);
    });
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    NSUInteger identifier = MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    NSURLSessionDataTask *task = %orig;
    MSGPObserveLanguageTask(task, identifier, request.URL, request.HTTPBody);
    return task;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url {
    NSUInteger identifier = MSGPResourceStart(url, @"GET", nil);
    NSURLSessionDataTask *task = %orig;
    MSGPObserveLanguageTask(task, identifier, url, nil);
    return task;
}

- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))completion {
    NSUInteger identifier = MSGPResourceStart(url, @"GET", nil);
    if (!identifier || !completion) return %orig;
    return %orig(url, ^(NSURL *location, NSURLResponse *response, NSError *error) {
        MSGPResourceEnd(identifier, response, error, response.expectedContentLength);
        completion(location, response, error);
    });
}

- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request {
    NSUInteger identifier = MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    NSURLSessionDownloadTask *task = %orig;
    MSGPObserveLanguageTask(task, identifier, request.URL, request.HTTPBody);
    return task;
}

%end
%end

// Observe the blocking screen's state on the main queue without calling any
// private methods or logging the selected language context and its contents.
static void MSGPTraceLanguageState(id controller, NSString *phase) {
    Class cls = object_getClass(controller);
    Ivar state = class_getInstanceVariable(cls, "_downloadState");
    Ivar retries = class_getInstanceVariable(cls, "_retriesCount");
    if (!state || !retries || strcmp(ivar_getTypeEncoding(state), "Q") != 0 ||
        strcmp(ivar_getTypeEncoding(retries), "i") != 0) {
        MSGPDiag(@"language-probe", @"%@ state layout unavailable", phase);
        return;
    }
    uint64_t stateValue = 0;
    int retryValue = 0;
    const uint8_t *base = (const uint8_t *)(__bridge const void *)controller;
    memcpy(&stateValue, base + ivar_getOffset(state), sizeof(stateValue));
    memcpy(&retryValue, base + ivar_getOffset(retries), sizeof(retryValue));
    MSGPDiag(@"language-probe", @"%@ state=%llu retries=%d", phase,
             (unsigned long long)stateValue, retryValue);
}

%group MSGPLanguageStateTrace
%hook MSGLanguagePackBlockingViewController
- (void)loadView {
    %orig;
    MSGPTraceLanguageState(self, @"opened");
    __weak id weakController = self;
    for (NSNumber *delay in @[@1, @5, @15, @45, @90]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            id controller = weakController;
            if (controller) MSGPTraceLanguageState(controller, [NSString stringWithFormat:@"after_%@s", delay]);
        });
    }
}
%end
%end

void MSGPInitResourceTrace(void) {
    MSGP_ONCE(gResourceTrace) {
        gMSGPResourceTraceLock = [NSObject new];
        gMSGPResourceTraceStart = NSProcessInfo.processInfo.systemUptime;
        %init(MSGPResourceTrace);
        MSGPDiag(@"resource", @"startup tracing enabled for 300 seconds (up to 250 requests); NSURLSession only");
    }
    Class blocker = objc_getClass("MSGLanguagePackBlockingViewController");
    Method loadView = blocker ? class_getInstanceMethod(blocker, @selector(loadView)) : NULL;
    if (loadView && strcmp(method_getTypeEncoding(loadView), "v16@0:8") == 0) {
        MSGP_ONCE(gLanguageStateTrace) { %init(MSGPLanguageStateTrace); }
    }
}
