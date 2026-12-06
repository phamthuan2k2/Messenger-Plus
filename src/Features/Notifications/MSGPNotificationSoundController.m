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
    cell.detailTextLabel.text = MSGPL(customized ? @"sounds.custom" : @"sounds.default");
    if (customized) {
        cell.accessoryType = UITableViewCellAccessoryNone;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
        button.accessibilityLabel = MSGPL(@"sounds.restore");
        button.tag = path.row;
        button.frame = CGRectMake(0, 0, 44, 44);
        [button addTarget:self action:@selector(restoreSound:) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = button;
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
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

- (void)restoreSound:(UIButton *)sender {
    NSInteger index = sender.tag;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *target = [[self soundsDirectory] stringByAppendingPathComponent:MSGPSoundFiles()[index]];
    NSString *backup = [self backupPath:index];
    NSError *error = nil;
    if ([fm fileExistsAtPath:backup]) {
        NSData *original = [NSData dataWithContentsOfFile:backup options:0 error:&error];
        if (!original || ![original writeToFile:target options:NSDataWritingAtomic error:&error]) { [self showError:error]; return; }
        if (![fm removeItemAtPath:backup error:&error]) { [self showError:error]; return; }
    } else if ([fm fileExistsAtPath:[self markerPath:index]]) {
        if ([fm fileExistsAtPath:target] && ![fm removeItemAtPath:target error:&error]) { [self showError:error]; return; }
        if (![fm removeItemAtPath:[self markerPath:index] error:&error]) { [self showError:error]; return; }
    }
    [self.tableView reloadData];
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
    [self.tableView reloadData];
}

@end
