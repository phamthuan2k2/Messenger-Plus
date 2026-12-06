// Main-app half of the duplicate-notification fix; see MSGPNotificationDedup.h.
// The app posts the real text of a synced message through addNotificationRequest:,
// which is the moment to evict the extension's stubs for that thread.

#import "MSGPlus.h"
#import "MSGPTrace.h"
#import "MSGPNotificationDedup.h"
#import <objc/runtime.h>
#include <stdlib.h>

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
}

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
    }
    Class option = objc_getClass("MSGNotificationSoundOption");
    if (option) {
        MSGP_ONCE(gSoundOptionProbe) { MSGPDescribeSoundClass(option); }
    }
}
