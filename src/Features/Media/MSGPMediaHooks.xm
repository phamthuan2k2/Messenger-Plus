// Media: HD uploads, and view-once media that can be opened again.
//
// HD is answered at the source, not by tapping Messenger's own chip: the chip is
// a toggle, so a synthetic tap turns HD off whenever it was already on. The
// sticky preference is the only persisted HD store in the binary, and Messenger
// threads its answer through the picker, the export and the upload.
//
// The per-send paths are hooked too: that store is Swift, and a Swift caller
// reaching it by direct dispatch never passes through the runtime.

#import "MSGPHeaders.h"
#import "MSGPPrefs.h"
#import "MSGPResources.h"
#import "MSGPToast.h"
#import "MSGPTrace.h"
#import "MSGPlus.h"

#import <Photos/Photos.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Core/fishhook/fishhook.h"

static const void *kMSGPSaveGestureKey = &kMSGPSaveGestureKey;

/// A long press this long saves the open media.
static const NSTimeInterval kMSGPSavePressDuration = 0.8;

#pragma mark - The persisted answer

%group MSGPMediaHD

%hook _TtC21MSGStickyHDPreference21MSGStickyHDPreference

+ (BOOL)isEnabledWithMailbox:(id)mailbox {
    if (MSGPEnabled(MSGPKeyUploadHDPhotos)) return YES;
    return %orig;
}

%end

%end // MSGPMediaHD

#pragma mark - The per-send paths

%group MSGPMediaHDComposer

%hook LSVisualComposerViewController

- (BOOL)_shouldTranscodeInHd:(id)arg {
    if (MSGPEnabled(MSGPKeyUploadHDPhotos)) return YES;
    return %orig;
}

%end

%end // MSGPMediaHDComposer

%group MSGPMediaHDEditor

%hook MSGMediaEditorViewController

// viewOnce is passed through untouched: this toggle is about quality only.
- (void)setTranscodeInHD:(BOOL)hd viewOnce:(BOOL)viewOnce {
    %orig(hd || MSGPEnabled(MSGPKeyUploadHDPhotos), viewOnce);
}

%end

%end // MSGPMediaHDEditor

#pragma mark - View once

// "Opened" is reported along paths that differ by app version, so each installs
// on its own gate and a class or selector missing on one build never blocks the
// others. All are void, so skipping any one leaves the message unopened:
//   - markViewOnceMessageAsOpened: the generic viewer (media source, not chat).
//   - +_markMediaAsSeenForMailbox:mediaId: the chat trigger on v589; this class
//     method does not exist on v588, whose chat path is caught at the C leaf below.
//   - _updateSeenStatusStoreForCurrentMedia the ephemeral/stories viewer.

%group MSGPViewOnceGeneric
%hook LSMediaViewController
- (void)markViewOnceMessageAsOpened:(id)message {
    if (MSGPEnabled(MSGPKeyUnlimitedViewOnce)) return;
    %orig;
}
%end
%end // MSGPViewOnceGeneric

%group MSGPViewOnceEphemeral
%hook MSGEphemeralMediaViewController
- (void)_updateSeenStatusStoreForCurrentMedia {
    if (MSGPEnabled(MSGPKeyUnlimitedViewOnce)) return;
    %orig;
}
%end
%end // MSGPViewOnceEphemeral

// Suppressed for ordinary media too, which only withholds a media read receipt,
// of a piece with the tweak.
%group MSGPViewOnceChat
%hook LSThreadMediaViewerBucketViewController
+ (void)_markMediaAsSeenForMailbox:(id)mailbox mediaId:(id)mediaId {
    if (MSGPEnabled(MSGPKeyUnlimitedViewOnce)) return;
    %orig;
}
%end
%end // MSGPViewOnceChat

// The convergence leaf. Every "mark a received view-once opened" path (the ObjC
// selectors above, and the Swift chat route on v588 that reaches none of them)
// ends at this one LightSpeedEngine export, so rebinding its import is the only
// version-proof lever. Its own SQL filters message_ephemerality_type, so it acts
// on view-once/ephemeral messages alone: suppressing it withholds nothing but a
// view-once's opened state and receipt. The caller reads the status, 0 = success.
static uint64_t (*gOrigVisualMessageOpened)(uint64_t, uint64_t, uint64_t, uint64_t);

static uint64_t MSGPVisualMessageOpened(uint64_t a0, uint64_t a1, uint64_t a2, uint64_t a3) {
    if (MSGPEnabled(MSGPKeyUnlimitedViewOnce)) return 0;
    return gOrigVisualMessageOpened(a0, a1, a2, a3);
}

#pragma mark - Long-press to save

@interface MSGPMediaSaveTarget : NSObject
@property (nonatomic, weak) LSMediaViewController *controller;
@end

/// An ivar by name, or nil.
static id MSGPIvarValue(id object, const char *name) {
    Ivar ivar = object ? class_getInstanceVariable([object class], name) : NULL;
    return ivar ? object_getIvar(object, ivar) : nil;
}

/// The full-resolution source the viewer loaded the photo from, or nil. The
/// view keeps the preview and the full bundle apart, and only the second one
/// carries the original: the image on screen has been decoded to fit.
static NSURL *MSGPFullMediaURL(id imageView) {
    id bundle = MSGPIvarValue(imageView, "_fullMediaURLInfoBundle");
    if (![bundle respondsToSelector:@selector(mediaURL)]) return nil;
    NSURL *url = [(LSMediaURLInfoBundle *)bundle mediaURL];
    return [url isKindOfClass:NSURL.class] ? url : nil;
}

@implementation MSGPMediaSaveTarget

/// Writes the bytes as they arrived, so the file in Photos is the one the
/// sender uploaded rather than a re-encode of what was drawn.
- (void)saveOriginalData:(NSData *)data {
    [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
        PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
        [request addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
    } completionHandler:^(BOOL success, NSError *error) {
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{
            [MSGPToastManager.shared
                showMessage:MSGPL(success ? @"toast.mediaSaved" : @"toast.mediaSaveFailed")
                    success:success];
        });
    }];
}

/// Fetches the original and saves it; falls back to the drawn image, so a
/// expired or unreachable URL still saves something.
- (void)saveOriginalFromURL:(NSURL *)url fallback:(UIImage *)image {
    [MSGPToastManager.shared showMessage:MSGPL(@"toast.mediaSaving") success:YES];
    __weak __typeof(self) weakSelf = self;
    [[NSURLSession.sharedSession dataTaskWithURL:url
                               completionHandler:^(NSData *data, NSURLResponse *response,
                                                   NSError *error) {
        __typeof(self) target = weakSelf;
        if (!target) return;
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                               ? [(NSHTTPURLResponse *)response statusCode] : 200;
        if (!error && data.length && status < 400) {
            [target saveOriginalData:data];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImageWriteToSavedPhotosAlbum(
                image, target, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
        });
    }] resume];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    LSMediaViewController *controller = self.controller;
    if (!controller) return;

    // A photo is saved from the open image directly: Messenger's own save drives
    // a navigation/shared-album flow that view-once has no coordinator for, and
    // it crashed on a nil block inside it. A video has no local image to read,
    // it is DASH-streamed, so for that one there is no choice but the native
    // save, handed real (empty) blocks so nothing derefs nil.
    id contentVC = MSGPIvarValue(controller, "_mediaContentVC");
    NSString *mime = MSGPIvarValue(controller, "_mimeType");
    BOOL isPhoto = [mime hasPrefix:@"image"] ||
                   [contentVC isKindOfClass:objc_getClass("LSMediaPhotoViewController")];

    if (isPhoto) {
        id imageView = MSGPIvarValue(contentVC, "_networkImageView");
        UIImage *image = [imageView respondsToSelector:@selector(image)]
            ? ((UIImage *(*)(id, SEL))objc_msgSend)(imageView, @selector(image)) : nil;
        if (![image isKindOfClass:UIImage.class]) {
            [MSGPToastManager.shared showMessage:MSGPL(@"toast.mediaSaveFailed") success:NO];
            return;
        }
        NSURL *original = MSGPEnabled(MSGPKeyDownloadHDMedia) ? MSGPFullMediaURL(imageView) : nil;
        if (original) {
            [self saveOriginalFromURL:original fallback:image];
            return;
        }
        // The "Saved" toast waits for the callback below, so it reports the real
        // result rather than guessing.
        UIImageWriteToSavedPhotosAlbum(
            image, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
    } else if ([controller respondsToSelector:
                   @selector(saveMediaWithDownloadProgressBlock:completionBlock:)]) {
        // A video downloads first, so it says so now and confirms on completion.
        [MSGPToastManager.shared showMessage:MSGPL(@"toast.mediaSaving") success:YES];
        [controller saveMediaWithDownloadProgressBlock:^(double progress) { (void)progress; }
                                       completionBlock:^(BOOL success) {
            (void)success;
            dispatch_async(dispatch_get_main_queue(), ^{
                [MSGPToastManager.shared showMessage:MSGPL(@"toast.mediaSaved") success:YES];
            });
        }];
    }
}

- (void)image:(UIImage *)image
    didFinishSavingWithError:(NSError *)error
                 contextInfo:(void *)contextInfo {
    [MSGPToastManager.shared
        showMessage:MSGPL(error ? @"toast.mediaSaveFailed" : @"toast.mediaSaved")
            success:(error == nil)];
}

@end

%group MSGPMediaSave

%hook LSMediaViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!MSGPEnabled(MSGPKeySaveOnLongPress)) return;
    if (![self respondsToSelector:
            @selector(saveMediaWithDownloadProgressBlock:completionBlock:)]) {
        return;
    }
    if (objc_getAssociatedObject(self, kMSGPSaveGestureKey)) return;

    MSGPMediaSaveTarget *target = [[MSGPMediaSaveTarget alloc] init];
    target.controller = self;
    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:target
                                                      action:@selector(handleLongPress:)];
    press.minimumPressDuration = kMSGPSavePressDuration;
    [self.view addGestureRecognizer:press];
    objc_setAssociatedObject(self, kMSGPSaveGestureKey, target,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%end

%end // MSGPMediaSave

void MSGPInitMediaHooks(void) {
    Class sticky = objc_getClass("_TtC21MSGStickyHDPreference21MSGStickyHDPreference");
    Class composer = objc_getClass("LSVisualComposerViewController");
    Class editor = objc_getClass("MSGMediaEditorViewController");

    if (sticky && [sticky respondsToSelector:@selector(isEnabledWithMailbox:)]) {
        MSGP_ONCE(gMediaHD) { %init(MSGPMediaHD); }
    }
    if (composer && [composer instancesRespondToSelector:@selector(_shouldTranscodeInHd:)]) {
        MSGP_ONCE(gMediaHDComposer) { %init(MSGPMediaHDComposer); }
    }
    if (editor && [editor instancesRespondToSelector:@selector(setTranscodeInHD:viewOnce:)]) {
        MSGP_ONCE(gMediaHDEditor) { %init(MSGPMediaHDEditor); }
    }

    Class viewer = objc_getClass("LSMediaViewController");
    Class ephemeral = objc_getClass("MSGEphemeralMediaViewController");
    Class bucket = objc_getClass("LSThreadMediaViewerBucketViewController");

    // The C leaf under every version's chat path, rebound once; fishhook catches
    // LightSpeedCore whenever it is dlopened. The shim reads the toggle per call,
    // so it is left installed and toggling needs no reinstall.
    MSGP_ONCE(gViewOnceLeaf) {
        struct rebinding r = { "MCQTamClientVisualMessageOpened",
                               (void *)MSGPVisualMessageOpened,
                               (void **)&gOrigVisualMessageOpened };
        rebind_symbols(&r, 1);
        MSGPDiag(@"media", @"view-once leaf rebind installed");
    }

    // The chat trigger is the one that matters, and it installs on its own gate.
    if (bucket && [bucket respondsToSelector:@selector(_markMediaAsSeenForMailbox:mediaId:)]) {
        MSGP_ONCE(gViewOnceChat) {
            %init(MSGPViewOnceChat);
            MSGPDiag(@"media", @"view-once chat consumption suppressed");
        }
    }
    if (viewer && [viewer instancesRespondToSelector:@selector(markViewOnceMessageAsOpened:)]) {
        MSGP_ONCE(gViewOnceGeneric) { %init(MSGPViewOnceGeneric); }
    }
    if (ephemeral && [ephemeral instancesRespondToSelector:
            @selector(_updateSeenStatusStoreForCurrentMedia)]) {
        MSGP_ONCE(gViewOnceEphemeral) { %init(MSGPViewOnceEphemeral); }
    }
    if (viewer && [viewer instancesRespondToSelector:
            @selector(saveMediaWithDownloadProgressBlock:completionBlock:)]) {
        MSGP_ONCE(gMediaSave) {
            %init(MSGPMediaSave);
            MSGPDiag(@"media", @"long-press-to-save installed");
        }
    }
}
