// Lists the languages the resource bundle actually carries, each by its own
// name with the English name beneath, and writes the chosen one to
// MSGPKeyLanguage. The list is filtered against the bundle rather than
// hardcoded, so shipping another .lproj needs no change here.

#import "MSGPLanguageController.h"
#import "MSGPPrefs.h"
#import "MSGPResources.h"

static NSString *const kCode = @"code";
static NSString *const kName = @"name";   // endonym
static NSString *const kEng  = @"eng";    // English name

static NSString *const kCell = @"msgp.language.row";

/// Every language the project has translations for. Base ("") is always shown.
static NSArray<NSDictionary<NSString *, NSString *> *> *MSGPKnownLanguages(void) {
    return @[
        @{ kCode:@"",        kName:@"English",            kEng:@"English" },
        @{ kCode:@"ar",      kName:@"العربية",             kEng:@"Arabic" },
        @{ kCode:@"bn",      kName:@"বাংলা",               kEng:@"Bengali" },
        @{ kCode:@"de",      kName:@"Deutsch",            kEng:@"German" },
        @{ kCode:@"es",      kName:@"Español",            kEng:@"Spanish" },
        @{ kCode:@"fr",      kName:@"Français",           kEng:@"French" },
        @{ kCode:@"hi",      kName:@"हिन्दी",                kEng:@"Hindi" },
        @{ kCode:@"id",      kName:@"Bahasa Indonesia",   kEng:@"Indonesian" },
        @{ kCode:@"it",      kName:@"Italiano",           kEng:@"Italian" },
        @{ kCode:@"pt-BR",   kName:@"Português (Brasil)", kEng:@"Portuguese (Brazil)" },
        @{ kCode:@"ru",      kName:@"Русский",            kEng:@"Russian" },
        @{ kCode:@"tr",      kName:@"Türkçe",             kEng:@"Turkish" },
        @{ kCode:@"vi",      kName:@"Tiếng Việt",         kEng:@"Vietnamese" },
        @{ kCode:@"ja",      kName:@"日本語",              kEng:@"Japanese" },
        @{ kCode:@"ko",      kName:@"한국어",              kEng:@"Korean" },
        @{ kCode:@"zh-Hans", kName:@"简体中文",            kEng:@"Chinese (Simplified)" },
    ];
}

#pragma mark - Cell

/// MSGP-prefixed so a palette sweep leaves its card colour alone.
@interface MSGPLanguageCell : UITableViewCell
@end

@implementation MSGPLanguageCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleSubtitle
                     reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = MSGPCardColor();
        self.textLabel.font = MSGPFont(16.0, UIFontWeightRegular);
        self.textLabel.textColor = UIColor.labelColor;
        self.detailTextLabel.font = MSGPFont(12.5, UIFontWeightRegular);
        self.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        UIView *selected = [[UIView alloc] init];
        selected.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
        self.selectedBackgroundView = selected;
    }
    return self;
}
@end

#pragma mark - Controller

@interface MSGPLanguageController ()
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *languages;
@end

@implementation MSGPLanguageController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        NSMutableArray *bundled = [NSMutableArray array];
        for (NSDictionary *entry in MSGPKnownLanguages()) {
            NSString *code = entry[kCode];
            NSString *localization = code.length ? code : @"Base";
            if (code.length == 0 ||
                [NSBundle.msgp_resourceBundle pathForResource:@"Localizable"
                                                        ofType:@"strings"
                                                   inDirectory:nil
                                               forLocalization:localization]) {
                [bundled addObject:entry];
            }
        }
        _languages = bundled;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MSGPL(@"row.language.title");
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.tintColor = MSGPTintColor();
    self.tableView.backgroundColor = MSGPPanelColor();
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    [self.tableView registerClass:MSGPLanguageCell.class forCellReuseIdentifier:kCell];
    [self applyNavigationChrome];
}

/// An opaque panel-coloured bar with the tweak's own title treatment.
- (void)applyNavigationChrome {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    bar.tintColor = MSGPTintColor();

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = MSGPPanelColor();
    appearance.shadowColor = UIColor.clearColor;
    appearance.titleTextAttributes = @{
        NSForegroundColorAttributeName : MSGPIconColor(),
        NSFontAttributeName : MSGPFont(17.0, UIFontWeightSemibold),
    };
    bar.standardAppearance = appearance;
    bar.scrollEdgeAppearance = appearance;
    bar.compactAppearance = appearance;
}

- (NSString *)currentCode {
    return [MSGPPrefs.shared stringForKey:MSGPKeyLanguage] ?: @"";
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.languages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MSGPLanguageCell *cell = [tableView dequeueReusableCellWithIdentifier:kCell
                                                            forIndexPath:indexPath];
    NSDictionary *entry = self.languages[indexPath.row];
    cell.textLabel.text = entry[kName];
    cell.detailTextLabel.text = entry[kEng];
    cell.accessoryType = [entry[kCode] isEqualToString:[self currentCode]]
                             ? UITableViewCellAccessoryCheckmark
                             : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSString *code = self.languages[indexPath.row][kCode];
    if ([code isEqualToString:[self currentCode]]) return;

    [MSGPPrefs.shared setString:code forKey:MSGPKeyLanguage];
    [MSGPPrefs.shared commit];

    // Re-localize this page's own chrome; the settings screen behind rebuilds
    // itself when it comes back.
    self.title = MSGPL(@"row.language.title");
    [self applyNavigationChrome];
    [tableView reloadData];
}

@end
