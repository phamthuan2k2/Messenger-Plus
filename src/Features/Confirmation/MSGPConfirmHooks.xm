// Call Confirmation: a tap on the audio or video button asks first.
//
// Every call button in the app is one class, and its inner control sends
// -handleButtonTap on touch up, so the question belongs there: before that
// method does anything, and in front of whichever screen the button sits on.
// A confirmed call replays the same method behind a latch, so the call starts
// down the app's own path rather than a rebuilt one.

#import "MSGPAlert.h"
#import "MSGPHeaders.h"
#import "MSGPPrefs.h"
#import "MSGPResources.h"
#import "MSGPTrace.h"
#import "MSGPlus.h"

#import <objc/runtime.h>

static BOOL gMSGPCallReplaying = NO;

/// The name shown in the header the button sits in, or nil away from a thread.
static NSString *MSGPCallPartnerName(UIView *button) {
    Class titleClass = objc_getClass("MSGNavigationThreadViewTitleView");
    if (!titleClass) return nil;

    UIView *title = button;
    while (title && ![title isKindOfClass:titleClass]) title = title.superview;
    if (!title) return nil;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:title];
    while (queue.count) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:UILabel.class]) {
            NSString *text = [(UILabel *)view text];
            if (text.length) return text;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

%group MSGPCallConfirm

%hook LSRTCCallButton

- (void)handleButtonTap {
    if (gMSGPCallReplaying || !MSGPEnabled(MSGPKeyCallConfirmation)) {
        %orig;
        return;
    }

    // The getter is named, not synthesised: a build without it reads as video,
    // which costs a word in the prompt rather than the prompt itself.
    BOOL audio = [self respondsToSelector:@selector(isAudioCallButton)] && self.audioCallButton;
    NSString *name = MSGPCallPartnerName(self);
    NSString *title = audio ? MSGPL(@"alert.call.audio.title") : MSGPL(@"alert.call.video.title");
    NSString *message = name.length
                            ? [NSString stringWithFormat:MSGPL(@"alert.call.message"), name]
                            : nil;

    [MSGPAlert showWithTitle:title
                     message:message
                 cancelTitle:MSGPL(@"common.cancel")
                confirmTitle:MSGPL(@"alert.call.confirm")
                 destructive:NO
                   onConfirm:^{
        gMSGPCallReplaying = YES;
        %orig;
        gMSGPCallReplaying = NO;
    }
                    onCancel:nil];
}

%end

%end // MSGPCallConfirm

void MSGPInitCallHooks(void) {
    Class button = objc_getClass("LSRTCCallButton");
    if (button && [button instancesRespondToSelector:@selector(handleButtonTap)]) {
        MSGP_ONCE(gCallConfirm) {
            %init(MSGPCallConfirm);
            MSGPDiag(@"calls", @"call buttons ask before dialling");
        }
    }
}
