// Startup-only, metadata-only tracing for standard NSURLSession requests.
// Never records paths, query strings, headers, bodies or error descriptions.
#import <Foundation/Foundation.h>
#import "MSGPlus.h"
#import "MSGPTrace.h"

static NSTimeInterval gMSGPResourceTraceStart;
static NSUInteger gMSGPResourceTraceCount;
static NSObject *gMSGPResourceTraceLock;

static NSUInteger MSGPResourceStart(NSURL *url, NSString *method, NSData *body) {
    if (!url || NSProcessInfo.processInfo.systemUptime - gMSGPResourceTraceStart > 300) return 0;
    NSUInteger identifier = 0;
    @synchronized (gMSGPResourceTraceLock) {
        if (gMSGPResourceTraceCount < 250) identifier = ++gMSGPResourceTraceCount;
    }
    if (!identifier) return 0;
    NSString *path = url.path.lowercaseString ?: @"";
    // Inspect only small in-memory bodies for category keywords; never log them.
    if (body.length && body.length <= 65536) {
        NSString *bodyText = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (bodyText) path = [path stringByAppendingString:bodyText.lowercaseString];
    }
    NSString *category = @"other";
    if ([path containsString:@"lang"] || [path containsString:@"locale"] || [path containsString:@"fbt"]) category = @"language";
    else if ([path containsString:@"audio"] || [path containsString:@"sound"] || [path containsString:@"notif"]) category = @"audio";
    MSGPDiag(@"resource", @"start=%lu method=%@ host=%@ category=%@", (unsigned long)identifier,
             method ?: @"GET", url.host.lowercaseString ?: @"none", category);
    return identifier;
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
    MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url {
    MSGPResourceStart(url, @"GET", nil);
    return %orig;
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
    MSGPResourceStart(request.URL, request.HTTPMethod, request.HTTPBody);
    return %orig;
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
}
