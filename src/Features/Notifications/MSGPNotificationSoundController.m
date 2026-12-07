#import "MSGPNotificationSoundController.h"
#import "MSGPResources.h"
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSArray<NSString *> *MSGPSoundNames(void) {
    return @[@"Bird", @"Blip", @"Gem", @"Whirl", @"Percolate", @"Pop Ding", @"Pop Swing"];
}

static NSArray<NSString *> *MSGPSoundFiles(void) {
    return @[@"bird_notif.aac", @"blip_notif.aac", @"gem_notif.aac", @"whirl_notif.aac", @"percolate_notif.aac", @"pop_ding_notif.aac", @"pop_swing_notif.aac"];
}

@interface MSGPNotificationSoundController () <UIDocumentPickerDelegate>
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic, strong) AVAudioPlayer *previewPlayer;
@end

@implementation MSGPNotificationSoundController

- (NSString *)soundsDirectory {
    return [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Sounds"];
}

- (NSString *)backupDirectory {
    return [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"MessengerPlus/SoundBackups"];
}

- (NSString *)backupPath:(NSInteger)index {
    return [[self backupDirectory] stringByAppendingPathComponent:MSGPSoundFiles()[index]];
}

- (NSString *)markerPath:(NSInteger)index {
    return [[self backupPath:index] stringByAppendingString:@".absent"];
}

- (NSString *)sourceNameKey:(NSInteger)index {
    return [@"MSGPNotificationSoundSource." stringByAppendingString:MSGPSoundFiles()[index]];
}

- (NSString *)originalPath:(NSInteger)index {
    NSString *filename = MSGPSoundFiles()[index];
    return [NSBundle.mainBundle pathForResource:filename.stringByDeletingPathExtension
                                        ofType:filename.pathExtension];
}

- (BOOL)isCustomized:(NSInteger)index {
    NSFileManager *fm = NSFileManager.defaultManager;
    return [fm fileExistsAtPath:[self backupPath:index]] || [fm fileExistsAtPath:[self markerPath:index]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MSGPL(@"sounds.title");
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = MSGPPanelColor();
    self.tableView.tintColor = MSGPTintColor();
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 64)];
    footer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIButton *restoreAll = [UIButton buttonWithType:UIButtonTypeSystem];
    restoreAll.frame = CGRectInset(footer.bounds, 20, 10);
    restoreAll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [restoreAll setTitle:MSGPL(@"sounds.restoreAll") forState:UIControlStateNormal];
    [restoreAll addTarget:self action:@selector(confirmRestoreAll) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:restoreAll];
    self.tableView.tableFooterView = footer;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MSGPSoundNames().count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"sound"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"sound"];
    cell.backgroundColor = MSGPCardColor();
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.textLabel.text = MSGPSoundNames()[path.row];
    BOOL customized = [self isCustomized:path.row];
    NSString *sourceName = [NSUserDefaults.standardUserDefaults stringForKey:[self sourceNameKey:path.row]];
    cell.detailTextLabel.text = customized && sourceName.length ? sourceName : MSGPL(customized ? @"sounds.custom" : @"sounds.default");
    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    [play setImage:[UIImage systemImageNamed:@"play.circle"] forState:UIControlStateNormal];
    play.accessibilityLabel = MSGPL(@"sounds.preview");
    play.tag = path.row;
    [play addTarget:self action:@selector(previewSound:) forControlEvents:UIControlEventTouchUpInside];
    [play.widthAnchor constraintEqualToConstant:44].active = YES;
    [play.heightAnchor constraintEqualToConstant:44].active = YES;
    NSMutableArray<UIView *> *accessories = [NSMutableArray arrayWithObject:play];
    if (customized) {
        cell.accessoryType = UITableViewCellAccessoryNone;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
        button.accessibilityLabel = MSGPL(@"sounds.restore");
        button.tag = path.row;
        [button.widthAnchor constraintEqualToConstant:44].active = YES;
        [button.heightAnchor constraintEqualToConstant:44].active = YES;
        [button addTarget:self action:@selector(restoreSound:) forControlEvents:UIControlEventTouchUpInside];
        [accessories addObject:button];
    }
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:accessories];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.frame = CGRectMake(0, 0, customized ? 88 : 44, 44);
    cell.accessoryView = stack;
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return MSGPL(@"sounds.footer");
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    self.selectedIndex = path.row;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)showError:(NSError *)error {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:MSGPL(@"sounds.error") message:error.localizedDescription ?: MSGPL(@"sounds.failed") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:MSGPL(@"common.ok") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)restoreIndex:(NSInteger)index error:(NSError **)outError {
    if (![self isCustomized:index]) return YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *target = [[self soundsDirectory] stringByAppendingPathComponent:MSGPSoundFiles()[index]];
    NSString *backup = [self backupPath:index];
    NSError *error = nil;
    NSString *source = [self originalPath:index] ?: ([fm fileExistsAtPath:backup] ? backup : nil);
    if (source) {
        NSData *original = [NSData dataWithContentsOfFile:source options:0 error:&error];
        if (!original || ![original writeToFile:target options:NSDataWritingAtomic error:&error]) { if (outError) *outError = error; return NO; }
    } else {
        if (outError) *outError = [NSError errorWithDomain:@"MessengerPlusSound" code:1 userInfo:@{NSLocalizedDescriptionKey:MSGPL(@"sounds.originalMissing")}];
        return NO;
    }
    for (NSString *path in @[backup, [self markerPath:index]]) {
        if ([fm fileExistsAtPath:path] && ![fm removeItemAtPath:path error:&error]) { if (outError) *outError = error; return NO; }
    }
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[self sourceNameKey:index]];
    return YES;
}

- (void)restoreSound:(UIButton *)sender {
    NSError *error = nil;
    if (![self restoreIndex:sender.tag error:&error]) [self showError:error];
    [self.tableView reloadData];
}

- (void)confirmRestoreAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:MSGPL(@"sounds.restoreAll") message:MSGPL(@"sounds.restoreAllConfirm") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:MSGPL(@"common.cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:MSGPL(@"sounds.restoreAll") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        for (NSInteger i = 0; i < (NSInteger)MSGPSoundFiles().count; i++) {
            NSError *error = nil;
            if (![self restoreIndex:i error:&error]) { [self.tableView reloadData]; [self showError:error]; return; }
        }
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)previewSound:(UIButton *)sender {
    NSInteger index = sender.tag;
    NSString *path = [self isCustomized:index] ? [[self soundsDirectory] stringByAppendingPathComponent:MSGPSoundFiles()[index]] : [self originalPath:index];
    if (!path) { [self showError:nil]; return; }
    NSError *error = nil;
    self.previewPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&error];
    if (!self.previewPlayer || ![self.previewPlayer play]) [self showError:error];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    NSInteger index = self.selectedIndex;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *error = nil;
    AVAudioFile *input = [[AVAudioFile alloc] initForReading:url error:&error];
    if (!input) { if (scoped) [url stopAccessingSecurityScopedResource]; [self showError:error]; return; }
    AVAudioFormat *format = input.processingFormat;
    AVAudioFramePosition frames = MIN(input.length, (AVAudioFramePosition)(format.sampleRate * 29.0));
    if (frames <= 0 || format.sampleRate <= 0) { if (scoped) [url stopAccessingSecurityScopedResource]; [self showError:nil]; return; }
    NSURL *temporary = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"msgp-%@.caf", NSUUID.UUID.UUIDString]]];
    NSDictionary *settings = @{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(format.sampleRate), AVNumberOfChannelsKey:@(format.channelCount), AVLinearPCMBitDepthKey:@16, AVLinearPCMIsFloatKey:@NO, AVLinearPCMIsBigEndianKey:@NO};
    AVAudioFile *output = [[AVAudioFile alloc] initForWriting:temporary settings:settings commonFormat:format.commonFormat interleaved:format.interleaved error:&error];
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:4096];
    BOOL ok = output && buffer;
    while (ok && frames > 0) {
        AVAudioFrameCount amount = (AVAudioFrameCount)MIN(frames, 4096);
        ok = [input readIntoBuffer:buffer frameCount:amount error:&error] && buffer.frameLength > 0;
        if (ok) { ok = [output writeFromBuffer:buffer error:&error]; frames -= buffer.frameLength; }
    }
    output = nil;
    if (scoped) [url stopAccessingSecurityScopedResource];
    NSData *converted = ok ? [NSData dataWithContentsOfURL:temporary options:0 error:&error] : nil;
    [NSFileManager.defaultManager removeItemAtURL:temporary error:nil];
    if (!converted.length) { [self showError:error]; return; }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *target = [[self soundsDirectory] stringByAppendingPathComponent:MSGPSoundFiles()[index]];
    if (![fm createDirectoryAtPath:[self soundsDirectory] withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![fm createDirectoryAtPath:[self backupDirectory] withIntermediateDirectories:YES attributes:nil error:&error]) { [self showError:error]; return; }
    if (![self isCustomized:index]) {
        if ([fm fileExistsAtPath:target]) {
            if (![fm copyItemAtPath:target toPath:[self backupPath:index] error:&error]) { [self showError:error]; return; }
        } else if (![@"absent" writeToFile:[self markerPath:index] atomically:YES encoding:NSUTF8StringEncoding error:&error]) { [self showError:error]; return; }
    }
    if (![converted writeToFile:target options:NSDataWritingAtomic error:&error]) { [self showError:error]; return; }
    [NSUserDefaults.standardUserDefaults setObject:url.lastPathComponent forKey:[self sourceNameKey:index]];
    [self.tableView reloadData];
}

@end
