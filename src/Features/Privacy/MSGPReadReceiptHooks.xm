// Read Chats Anonymously: open a thread and read it without the other side
// being told.
//
// The thread view carries its own switch for this, set at init for the previews
// the app opens silently, and the receipt leaves only while it is clear. Raising
// that switch beats blocking a send: it is read at the moment the receipt would
// go out. The app's own value is kept, so a silent preview stays silent.

#import "MSGPHeaders.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"
#import "MSGPlus.h"

#import <objc/runtime.h>

static const void *kMSGPReceiptOriginalKey = &kMSGPReceiptOriginalKey;

/// Reached through its offset: object_getIvar answers for object ivars only.
static void MSGPApplyAnonymousRead(id controller) {
    Ivar flagIvar = class_getInstanceVariable([controller class], "_disableReadReceipts");
    if (!flagIvar) return;

    BOOL *flag = (BOOL *)((char *)(__bridge void *)controller + ivar_getOffset(flagIvar));
    NSNumber *original = objc_getAssociatedObject(controller, kMSGPReceiptOriginalKey);
    if (!original) {
        original = @(*flag);
        objc_setAssociatedObject(controller, kMSGPReceiptOriginalKey, original,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    *flag = original.boolValue || MSGPEnabled(MSGPKeyReadChatsAnonymously);
}

%group MSGPReadReceipt

%hook MSGMessageListViewController

- (void)viewDidLoad {
    %orig;
    MSGPApplyAnonymousRead(self);
}

// Re-read per appearance: the preference can change between two visits.
- (void)viewWillAppear:(BOOL)animated {
    MSGPApplyAnonymousRead(self);
    %orig;
}

%end

%end // MSGPReadReceipt

void MSGPInitReadReceiptHooks(void) {
    Class list = objc_getClass("MSGMessageListViewController");
    if (list && class_getInstanceVariable(list, "_disableReadReceipts")) {
        MSGP_ONCE(gReadReceipt) {
            %init(MSGPReadReceipt);
            MSGPDiag(@"receipt", @"read receipts gated on the thread view's own flag");
        }
    }
}
