// Main-app half of the duplicate-notification fix; see MSGPNotificationDedup.h.
// The app posts the real text of a synced message through addNotificationRequest:,
// which is the moment to evict the extension's stubs for that thread.

#import "MSGPlus.h"
#import "MSGPTrace.h"
#import "MSGPNotificationDedup.h"
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>

// Record only runtime method metadata, never messages, contact names, or audio.
// Called again as frameworks load so the classes need not exist at startup.
static void MSGPDescribeSoundClass(Class cls) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    MSGPDiag(@"sound-probe", @"class=%s methods=%u", class_getName(cls), count);
    for (unsigned int i = 0; i < count; i++) {
        SEL selector = method_getName(methods[i]);
        const char *types = method_getTypeEncoding(methods[i]);
        MSGPDiag(@"sound-probe", @"%s %s %s", class_getName(cls),
                 sel_getName(selector), types ?: "?");
    }
    free(methods);
    unsigned int ivarCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &ivarCount);
    for (unsigned int i = 0; i < ivarCount; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        MSGPDiag(@"sound-probe", @"ivar %s %s %s", class_getName(cls),
                 name ?: "?", type ?: "?");
    }
    free(ivars);
}

// Read only ivars whose runtime encoding matches the expected object type.
static id MSGPSoundObjectIvar(id instance, const char *name, const char *expected) {
    Ivar ivar = class_getInstanceVariable(object_getClass(instance), name);
    const char *encoding = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!encoding || strcmp(encoding, expected) != 0) return nil;
    return object_getIvar(instance, ivar);
}

%group MSGPSoundSelectionProbe

%hook MSGNotificationSoundSelectionViewController

- (void)viewDidLoad {
    %orig;
    id key = MSGPSoundObjectIvar(self, "_threadKey", "@\"NSNumber\"");
    id serverKey = MSGPSoundObjectIvar(self, "_serverThreadKey", "@\"NSNumber\"");
    id options = MSGPSoundObjectIvar(self, "_soundOptions", "@\"NSArray\"");
    if (![key isKindOfClass:NSNumber.class]) key = nil;
    if (![serverKey isKindOfClass:NSNumber.class]) serverKey = nil;
    if (![options isKindOfClass:NSArray.class]) options = nil;
    MSGPDiag(@"sound-probe", @"selection thread=%@ server=%@ count=%lu",
             key ?: @"none", serverKey ?: @"none", (unsigned long)[options count]);
    NSMutableSet *classes = [NSMutableSet set];
    for (id option in (NSArray *)options) {
        NSString *name = NSStringFromClass([option class]);
        if ([option isKindOfClass:NSNumber.class]) {
            MSGPDiag(@"sound-probe", @"option number=%@", option);
        }
        if (name && ![classes containsObject:name]) {
            [classes addObject:name];
            MSGPDiag(@"sound-probe", @"option class=%@", name);
            if ([name hasPrefix:@"MSG"] || [name hasPrefix:@"LS"]) {
                MSGPDescribeSoundClass([option class]);
            }
        }
    }
}

%end
%end

%group MSGPNotificationDedup

%hook UNUserNotificationCenter

- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *error))completionHandler {
    %orig;

    UNNotificationContent *posted = request.content;
    MSGPDiag(@"notify", @"app posted id=%@ thread=%@ body=%lu keys=%@", request.identifier,
             posted.threadIdentifier, (unsigned long)posted.body.length,
             [posted.userInfo.allKeys componentsJoinedByString:@","]);
    MSGPNotificationCollapse(self, posted, request.identifier, ^(NSUInteger dropped) {
        if (dropped) {
            MSGPDiag(@"notify", @"dropped %lu stub(s) for %@", (unsigned long)dropped,
                     posted.threadIdentifier.length ? posted.threadIdentifier : posted.title);
        }
    });
}

%end

%end // MSGPNotificationDedup

void MSGPInitNotificationHooks(void) {
    // UNUserNotificationCenter is an Apple class, always present: no host gate.
    MSGP_ONCE(gNotificationDedup) { %init(MSGPNotificationDedup); }
    Class selector = objc_getClass("MSGNotificationSoundSelectionViewController");
    if (selector) {
        MSGP_ONCE(gSoundSelectorProbe) { MSGPDescribeSoundClass(selector); }
        Method viewDidLoad = class_getInstanceMethod(selector, @selector(viewDidLoad));
        if (viewDidLoad && strcmp(method_getTypeEncoding(viewDidLoad), "v16@0:8") == 0) {
            MSGP_ONCE(gSoundSelectionProbe) { %init(MSGPSoundSelectionProbe); }
        }
    }
    Class option = objc_getClass("MSGNotificationSoundOption");
    if (option) {
        MSGP_ONCE(gSoundOptionProbe) { MSGPDescribeSoundClass(option); }
    }
    Class info = objc_getClass("MSGNotificationSoundInfo");
    if (info) {
        MSGP_ONCE(gSoundInfoProbe) { MSGPDescribeSoundClass(info); }
    }
    Class context = objc_getClass("LSThreadDetailsContext");
    if (context) {
        MSGP_ONCE(gSoundContextProbe) { MSGPDescribeSoundClass(context); }
    }
    // Language-pack loading is Messenger-owned; inspect its runtime API before
    // attempting a workaround, without recording downloaded data or credentials.
    Class loader = objc_getClass("FBLanguagePackLoader");
    if (loader) {
        MSGP_ONCE(gLanguageLoaderProbe) { MSGPDescribeSoundClass(loader); }
    }
    Class fetcher = objc_getClass("FBLanguagePackFetcher");
    if (fetcher) {
        MSGP_ONCE(gLanguageFetcherProbe) { MSGPDescribeSoundClass(fetcher); }
    }
    Class blocker = objc_getClass("MSGLanguagePackBlockingViewController");
    if (blocker) {
        MSGP_ONCE(gLanguageBlockerProbe) { MSGPDescribeSoundClass(blocker); }
    }
}
