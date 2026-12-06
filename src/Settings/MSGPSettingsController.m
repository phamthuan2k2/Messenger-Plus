// Settings UI.
//
// A top-level menu of categories (each a row with a monochrome glyph, a title
// and a short summary) plus an info card (developer, links, versions). Tapping a
// category pushes a page holding only that category's switches: the iOS Settings
// pattern, short per screen rather than one long mixed list.
//
// The whole panel uses a fixed dark palette (MSGPPanelColor / MSGPCardColor),
// pinned regardless of the host app's dark / light setting.
//
// The category catalog is empty: this is the skeleton, and a feature adds its
// own category (or a row in an existing one) as it is added. The machinery below
// (the cell, the table base class, the row builders, the detail page) is
// complete and unchanged, so a feature only ever edits MSGPCategoryCatalog().
// .agents/features/settings-ui.md has the shipped catalog row-for-row.

#import "MSGPSettingsController.h"
#import "MSGPAppIconController.h"
#import "MSGPCacheCleaner.h"
#import "MSGPLanguageController.h"
#import "MSGPNotificationSoundController.h"
#import "MSGPUpdateChecker.h"
#import "MSGPWelcomeController.h"
#import "MSGPPrefs.h"
#import "MSGPResources.h"
#import "MSGPAlert.h"
#import "MSGPSheet.h"
#import "MSGPToast.h"
#import "MSGPTrace.h"
#import <objc/runtime.h>

// The tweak's version is injected from the control file at build time
// (-DMSGP_VERSION in the Makefile), so it is never hardcoded here.
#ifndef MSGP_VERSION
#define MSGP_VERSION @"-"
#endif

#pragma mark - Row / section model keys

static NSString *const kRowType     = @"type";
static NSString *const kRowKey      = @"key";      // pref key, action id, or link URL
static NSString *const kRowTitle    = @"title";
static NSString *const kRowDesc     = @"desc";
static NSString *const kRowIcon     = @"icon";
static NSString *const kRowValue    = @"value";    // trailing value text (info / action)
static NSString *const kRowLink     = @"link";     // tappable URL (info rows)
static NSString *const kRowDanger   = @"danger";
static NSString *const kRowCategory = @"category"; // detail sections for a menu row
static NSString *const kRowConfirm  = @"confirmOnEnable"; // {title,message,confirm} alert before a switch turns on
static NSString *const kRowDisabled = @"disabled";   // shown muted, and not tappable

static NSString *const kTypeSwitch   = @"switch";
static NSString *const kTypeAction   = @"action";
static NSString *const kTypeInfo     = @"info";
static NSString *const kTypeCategory = @"catnav";

static NSString *const kSecRows   = @"rows";
static NSString *const kSecFooter = @"footer";

static NSString *const kActionReset   = @"reset";
static NSString *const kActionSuspend = @"suspend";
static NSString *const kActionAppIcon = @"appIcon";
static NSString *const kActionLanguage   = @"language";
static NSString *const kActionNotificationSounds = @"notificationSounds";
static NSString *const kActionClearCache = @"clearCache";
static NSString *const kActionCacheSchedule = @"cacheSchedule";
static NSString *const kActionTabBarStyle   = @"tabBarStyle";
static NSString *const kActionWelcome    = @"welcome";
static NSString *const kActionCheckUpdate = @"checkUpdate";
static NSString *const kActionLogExport  = @"logExport";
static NSString *const kActionLogClear   = @"logClear";

/// Associated-object key for a switch's confirm-on-enable payload.
static const void *kMSGPSwitchConfirmKey = &kMSGPSwitchConfirmKey;

/// YES for a switch whose state changes how another row in the same page reads,
/// so the page has to be rebuilt rather than just the preference written.
static BOOL MSGPRowGatesOtherRows(NSString *key);

static NSString *const kCellIdentifier = @"msgp.settings.row";
static NSString *const kTelegramURL    = @"https://t.me/ReFacebookPlus";
static NSString *const kGitHubOwner    = @"shajon-dev";
static NSString *const kGitHubURL      = @"https://github.com/shajon-dev/Messenger-Plus";

// The row follows contentView's own layout margins, the guide system cells lay
// out against, so it tracks whatever inset UIKit draws the card with. This is
// the hard floor for when those margins come back at zero.
static const CGFloat kContentFloor = 12.0;

#pragma mark - Icon loading

/// Monochrome bundled glyph / SF Symbol by default; the app logo is rendered in
/// its own colours instead of flattened to white.
static UIImage *MSGPSettingsIcon(NSString *name) {
    static NSSet *original;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ original = [NSSet setWithArray:@[@"logo"]]; });

    if ([original containsObject:name]) {
        UIImage *img = [UIImage imageNamed:name
                                  inBundle:NSBundle.msgp_resourceBundle
             compatibleWithTraitCollection:nil];
        return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    UIImage *img = [UIImage msgp_imageNamed:name];
    if (!img) img = [UIImage msgp_symbolNamed:name size:20 weight:UIImageSymbolWeightRegular];
    return img;
}

#pragma mark - Cell

@interface MSGPSettingsCell : UITableViewCell
@property (nonatomic, strong) UIView *iconTile;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *descLabel;
@property (nonatomic, strong) UIStackView *labelStack;
@property (nonatomic, strong) UIView *accessoryContainer;
@end

@implementation MSGPSettingsCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = MSGPCardColor();
        self.clipsToBounds = YES;
        self.contentView.clipsToBounds = NO;

        UIView *selected = [[UIView alloc] init];
        selected.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
        self.selectedBackgroundView = selected;

        // Invisible slot that keeps the glyph aligned and the label indent
        // consistent; the glyph is monochrome, with no coloured tile.
        _iconTile = [[UIView alloc] init];
        _iconTile.backgroundColor = UIColor.clearColor;
        _iconTile.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_iconTile];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.tintColor = MSGPIconColor();
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        [_iconTile addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = MSGPFont(16, UIFontWeightRegular);
        _titleLabel.textColor = UIColor.labelColor;
        _titleLabel.numberOfLines = 0;
        _titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
        _titleLabel.allowsDefaultTighteningForTruncation = YES;
        [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                     forAxis:UILayoutConstraintAxisHorizontal];
        [_titleLabel setContentHuggingPriority:UILayoutPriorityDefaultLow
                                       forAxis:UILayoutConstraintAxisHorizontal];

        _descLabel = [[UILabel alloc] init];
        _descLabel.font = MSGPFont(12, UIFontWeightRegular);
        _descLabel.textColor = UIColor.secondaryLabelColor;
        _descLabel.numberOfLines = 0;
        _descLabel.lineBreakMode = NSLineBreakByWordWrapping;
        [_descLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                    forAxis:UILayoutConstraintAxisHorizontal];
        [_descLabel setContentHuggingPriority:UILayoutPriorityDefaultLow
                                      forAxis:UILayoutConstraintAxisHorizontal];

        _labelStack = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _descLabel]];
        _labelStack.axis = UILayoutConstraintAxisVertical;
        _labelStack.alignment = UIStackViewAlignmentLeading;
        _labelStack.spacing = 1.5;
        _labelStack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_labelStack];

        _accessoryContainer = [[UIView alloc] init];
        _accessoryContainer.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_accessoryContainer];

        [_labelStack setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                     forAxis:UILayoutConstraintAxisHorizontal];
        [_accessoryContainer setContentHuggingPriority:UILayoutPriorityRequired
                                               forAxis:UILayoutConstraintAxisHorizontal];
        [_accessoryContainer setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                             forAxis:UILayoutConstraintAxisHorizontal];

        NSLayoutConstraint *centerY = [_labelStack.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor];
        centerY.priority = UILayoutPriorityDefaultHigh;

        NSLayoutConstraint *cvWidth = [self.contentView.widthAnchor constraintEqualToAnchor:self.widthAnchor];
        cvWidth.priority = UILayoutPriorityDefaultHigh;

        // Equal distances on both sides, from the same guide, so the icon and the
        // switch are always the same distance from the border as each other.
        // Breakable, so the floor below wins if the margins are ever zero.
        UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
        NSLayoutConstraint *iconLeadingToMargin =
            [_iconTile.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor];
        NSLayoutConstraint *accessoryTrailingToMargin =
            [_accessoryContainer.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor];
        iconLeadingToMargin.priority = UILayoutPriorityDefaultHigh;
        accessoryTrailingToMargin.priority = UILayoutPriorityDefaultHigh;

        [NSLayoutConstraint activateConstraints:@[
            cvWidth,

            iconLeadingToMargin,
            [_iconTile.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor
                                                                constant:kContentFloor],
            [_iconTile.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconTile.widthAnchor constraintEqualToConstant:29],
            [_iconTile.heightAnchor constraintEqualToConstant:29],

            [_iconView.centerXAnchor constraintEqualToAnchor:_iconTile.centerXAnchor],
            [_iconView.centerYAnchor constraintEqualToAnchor:_iconTile.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:22],
            [_iconView.heightAnchor constraintEqualToConstant:22],

            [_labelStack.leadingAnchor constraintEqualToAnchor:_iconTile.trailingAnchor constant:12],
            centerY,
            [_labelStack.topAnchor constraintGreaterThanOrEqualToAnchor:self.contentView.topAnchor
                                                               constant:9],
            [self.contentView.bottomAnchor constraintGreaterThanOrEqualToAnchor:_labelStack.bottomAnchor
                                                                       constant:9],
            [_labelStack.trailingAnchor constraintLessThanOrEqualToAnchor:_accessoryContainer.leadingAnchor
                                                                 constant:-10],

            accessoryTrailingToMargin,
            [_accessoryContainer.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                                                        constant:-kContentFloor],
            [_accessoryContainer.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:52],
        ]];
    }
    return self;
}

- (void)layoutSubviews {
    CGFloat accessoryW = self.accessoryContainer.frame.size.width;
    if (accessoryW <= 0) accessoryW = 51.0;
    CGFloat textWidth = self.contentView.layoutMarginsGuide.layoutFrame.size.width
                        - 29 - 12 - 10 - accessoryW;
    if (textWidth > 0) {
        if (self.titleLabel.preferredMaxLayoutWidth != textWidth) {
            self.titleLabel.preferredMaxLayoutWidth = textWidth;
        }
        if (self.descLabel.preferredMaxLayoutWidth != textWidth) {
            self.descLabel.preferredMaxLayoutWidth = textWidth;
        }
    }
    [super layoutSubviews];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    for (UIView *subview in self.accessoryContainer.subviews) [subview removeFromSuperview];
    for (NSLayoutConstraint *c in self.accessoryContainer.constraints.copy) {
        [self.accessoryContainer removeConstraint:c];
    }
    self.titleLabel.text = nil;
    self.titleLabel.textColor = UIColor.labelColor;
    self.descLabel.text = nil;
    self.descLabel.hidden = YES;
    self.iconView.image = nil;
    self.iconView.tintColor = MSGPIconColor();
    self.selectionStyle = UITableViewCellSelectionStyleNone;
}

@end

#pragma mark - Base table controller

@interface MSGPTableController : UITableViewController
/// Rebuilt rather than just redrawn: a row that reads a preference is built by
/// the catalog, so a plain -reloadData would redraw the stale row. The base
/// class has no catalog of its own, so this redraws; the detail page overrides
/// it to rebuild its sections first.
- (void)reloadCurrentCategory;
@end

@implementation MSGPTableController

- (void)reloadCurrentCategory {
    [self.tableView reloadData];
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Pin a fixed dark appearance so the host app's theme can never shift it.
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MSGPPanelColor();
    self.view.tintColor = MSGPTintColor();

    // In a UITableViewController self.view *is* the table, so the panel colour has
    // to live on the table itself; a clear table let the cards show for a frame
    // over whatever was behind during a push/present, which read as the background
    // arriving late. A backgroundView keeps the surface solid through overscroll.
    self.tableView.backgroundColor = MSGPPanelColor();
    UIView *panelBackground = [[UIView alloc] init];
    panelBackground.backgroundColor = MSGPPanelColor();
    self.tableView.backgroundView = panelBackground;
    self.tableView.separatorInset = UIEdgeInsetsZero;
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.08];
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 0;
    [self.tableView registerClass:MSGPSettingsCell.class forCellReuseIdentifier:kCellIdentifier];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = MSGPPanelColor();
    appearance.shadowColor = UIColor.clearColor;
    appearance.titleTextAttributes = @{
        NSForegroundColorAttributeName : UIColor.whiteColor,
        NSFontAttributeName : MSGPFont(20, UIFontWeightSemibold),
    };
    self.navigationController.navigationBar.standardAppearance = appearance;
    self.navigationController.navigationBar.scrollEdgeAppearance = appearance;
    self.navigationController.navigationBar.compactAppearance = appearance;
    self.navigationController.navigationBar.tintColor = MSGPTintColor();
}

#pragma mark Spacing (tight, even gaps between cards)

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return section == 0 ? 4 : 12;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return [[UIView alloc] init];
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    if ([self respondsToSelector:@selector(tableView:titleForFooterInSection:)]) {
        NSString *footer = [(id<UITableViewDataSource>)self tableView:tableView
                                             titleForFooterInSection:section];
        if (footer.length) return UITableViewAutomaticDimension;
    }
    return CGFLOAT_MIN;
}

#pragma mark Cell configuration (shared)

- (void)configureCell:(MSGPSettingsCell *)cell withRow:(NSDictionary *)row {
    BOOL disabled = [row[kRowDisabled] boolValue];

    cell.titleLabel.text = row[kRowTitle];
    cell.titleLabel.textColor = disabled ? UIColor.tertiaryLabelColor
                              : [row[kRowDanger] boolValue] ? UIColor.systemRedColor
                                                            : UIColor.labelColor;
    NSString *desc = row[kRowDesc];
    cell.descLabel.text = desc;
    cell.descLabel.hidden = (desc.length == 0);

    cell.iconView.image = MSGPSettingsIcon(row[kRowIcon]);
    cell.iconView.tintColor = MSGPIconColor();

    NSString *type = row[kRowType];

    if ([type isEqualToString:kTypeSwitch]) {
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.onTintColor = MSGPTintColor();
        toggle.on = MSGPEnabled(row[kRowKey]);
        [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        objc_setAssociatedObject(toggle, @selector(tag), row[kRowKey],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (row[kRowConfirm]) {
            objc_setAssociatedObject(toggle, kMSGPSwitchConfirmKey, row[kRowConfirm],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [toggle addTarget:self action:@selector(msgpToggleSwitch:)
         forControlEvents:UIControlEventValueChanged];
        [self setAccessory:toggle inCell:cell];

    } else if ([type isEqualToString:kTypeInfo]) {
        NSString *link = row[kRowLink];
        UILabel *value = [[UILabel alloc] init];
        value.text = row[kRowValue];
        value.font = MSGPFont(15, link.length ? UIFontWeightMedium : UIFontWeightRegular);
        value.textColor = link.length ? MSGPTintColor() : UIColor.labelColor;
        value.textAlignment = NSTextAlignmentRight;
        [self setAccessory:value inCell:cell];
        cell.selectionStyle = link.length ? UITableViewCellSelectionStyleDefault
                                          : UITableViewCellSelectionStyleNone;

    } else {   // action / category: value and/or chevron
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        NSMutableArray<UIView *> *pieces = [NSMutableArray array];
        NSString *value = row[kRowValue];
        if (value.length) {
            UILabel *valueLabel = [[UILabel alloc] init];
            valueLabel.font = MSGPFont(15, UIFontWeightRegular);
            valueLabel.textColor = UIColor.secondaryLabelColor;
            valueLabel.text = value;
            [pieces addObject:valueLabel];
        }
        // An action row that pushes a page of its own adds its id to this test
        // (e.g. `|| [row[kRowKey] isEqualToString:kActionAppIcon]`).
        BOOL showChevron = [type isEqualToString:kTypeCategory] ||
                           row[kRowCategory] != nil ||
                           [row[kRowKey] isEqualToString:kActionAppIcon] ||
                           [row[kRowKey] isEqualToString:kActionLanguage] ||
                           [row[kRowKey] isEqualToString:kActionNotificationSounds] ||
                           [row[kRowKey] isEqualToString:kActionWelcome];
        if (showChevron) {
            UIImageView *chevron = [[UIImageView alloc] initWithImage:
                [UIImage msgp_symbolNamed:@"chevron.right" size:13 weight:UIImageSymbolWeightSemibold]];
            chevron.tintColor = UIColor.tertiaryLabelColor;
            [chevron setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [chevron setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [pieces addObject:chevron];
        }
        if (pieces.count) {
            UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:pieces];
            stack.axis = UILayoutConstraintAxisHorizontal;
            stack.alignment = UIStackViewAlignmentCenter;
            stack.spacing = 7;
            [stack setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [stack setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [self setAccessory:stack inCell:cell];
        }
    }

    // The colours are what stop the user reaching for it; the flag below is
    // what actually stops the touch. Cells are reused, so the enabled case
    // resets every one of these explicitly.
    cell.contentView.alpha = disabled ? 0.4 : 1.0;
    cell.userInteractionEnabled = !disabled;
    if (disabled) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.iconView.tintColor = UIColor.tertiaryLabelColor;
    }
}

- (void)setAccessory:(UIView *)view inCell:(MSGPSettingsCell *)cell {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.accessoryContainer addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:cell.accessoryContainer.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:cell.accessoryContainer.trailingAnchor],
        [view.centerYAnchor constraintEqualToAnchor:cell.accessoryContainer.centerYAnchor],
        [view.topAnchor constraintGreaterThanOrEqualToAnchor:cell.accessoryContainer.topAnchor],
        [view.bottomAnchor constraintLessThanOrEqualToAnchor:cell.accessoryContainer.bottomAnchor],
    ]];
    // The switch sizes the container, never a constant: iOS 26 made UISwitch
    // wider than the 51x31 it had been for years, so a fixed width is a
    // conflicting required constraint and the solver picks which one loses.
    if ([view isKindOfClass:UISwitch.class]) {
        [NSLayoutConstraint activateConstraints:@[
            [view.topAnchor constraintEqualToAnchor:cell.accessoryContainer.topAnchor],
            [view.bottomAnchor constraintEqualToAnchor:cell.accessoryContainer.bottomAnchor],
        ]];
    }
}

- (void)confirmReset {
    // MSGPAlert, not UIAlertController: iOS 27 lays an alert's title and message
    // out leading-aligned and resets any alignment set beforehand while it is
    // presenting, so the text cannot be kept centred in a system alert.
    __weak __typeof(self) weakSelf = self;
    [MSGPAlert showWithTitle:MSGPL(@"reset.title")
                     message:MSGPL(@"reset.message")
                 cancelTitle:MSGPL(@"common.cancel")
                confirmTitle:MSGPL(@"reset.confirm")
                 destructive:YES
                   onConfirm:^{
        [MSGPPrefs.shared resetToDefaults];
        [weakSelf.tableView reloadData];
        [MSGPToastManager.shared showMessage:MSGPL(@"toast.settingsReset") success:YES];
        MSGPDiag(@"settings", @"preferences reset to defaults");
    }
                    onCancel:nil];
}

- (void)clearCache {
    [MSGPCacheCleaner clearAllCachesWithCompletion:^(unsigned long long bytesFreed) {
        [MSGPToastManager.shared
            showMessage:[NSString stringWithFormat:MSGPL(@"toast.cacheCleared"),
                            [MSGPCacheCleaner formattedByteSize:bytesFreed]]
                success:YES];
    }];
}

// Write the recorded diagnostic log to a text file and hand it to the share
// sheet, so a bug report can carry it.
- (void)exportLogs {
    if (MSGPLogLineCount() == 0) {
        [MSGPToastManager.shared showMessage:MSGPL(@"toast.logEmpty") success:NO];
        return;
    }
    NSURL *file = MSGPLogWriteExportFile();
    if (!file) {
        [MSGPToastManager.shared showMessage:MSGPL(@"toast.logEmpty") success:NO];
        return;
    }
    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view;
    share.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
    [self presentViewController:share animated:YES completion:nil];
}

- (void)msgpToggleSwitch:(UISwitch *)sender {
    NSString *key = objc_getAssociatedObject(sender, @selector(tag));
    if (!key) return;

    NSDictionary *confirm = objc_getAssociatedObject(sender, kMSGPSwitchConfirmKey);
    if (sender.isOn && confirm) {
        // Snapped back first, so cancelling (or dismissing the card) leaves
        // both the switch and the stored preference exactly as they were.
        [sender setOn:NO animated:NO];
        [MSGPAlert showWithTitle:confirm[kRowTitle]
                         message:confirm[@"message"]
                     cancelTitle:MSGPL(@"common.cancel")
                    confirmTitle:confirm[@"confirm"]
                     destructive:YES
                       onConfirm:^{
            [sender setOn:YES animated:YES];
            [MSGPPrefs.shared setBool:YES forKey:key];
            [MSGPPrefs.shared commit];
            if (MSGPRowGatesOtherRows(key)) [self reloadCurrentCategory];
        }
                        onCancel:nil];
        return;
    }

    [MSGPPrefs.shared setBool:sender.isOn forKey:key];
    [MSGPPrefs.shared commit];
    if (MSGPRowGatesOtherRows(key)) [self reloadCurrentCategory];
}

@end

#pragma mark - Row builders (shared helpers)

static NSDictionary *MSGPSwitchRow(NSString *key, NSString *title, NSString *desc, NSString *icon) {
    NSMutableDictionary *row = [@{ kRowType : kTypeSwitch, kRowKey : key,
                                   kRowTitle : title, kRowIcon : icon } mutableCopy];
    if (desc.length) row[kRowDesc] = desc;
    return row;
}
/// A switch that asks before it turns ON. Turning it back off never asks.
static NSDictionary *MSGPSwitchRowConfirm(NSString *key, NSString *title, NSString *desc,
                                          NSString *icon, NSString *alertTitle,
                                          NSString *alertMessage, NSString *confirmButton) {
    NSMutableDictionary *row = [MSGPSwitchRow(key, title, desc, icon) mutableCopy];
    row[kRowConfirm] = @{ kRowTitle  : alertTitle    ?: @"",
                          @"message" : alertMessage  ?: @"",
                          @"confirm" : confirmButton ?: @"" };
    return row;
}
static NSDictionary *MSGPActionRow(NSString *action, NSString *title, NSString *desc,
                                   NSString *icon, BOOL danger) {
    NSMutableDictionary *row = [@{ kRowType : kTypeAction, kRowKey : action,
                                   kRowTitle : title, kRowIcon : icon } mutableCopy];
    if (desc.length) row[kRowDesc] = desc;
    if (danger) row[kRowDanger] = @YES;
    return row;
}
static NSDictionary *MSGPInfoRow(NSString *title, NSString *value, NSString *icon, NSString *link) {
    NSMutableDictionary *row = [@{ kRowType : kTypeInfo, kRowTitle : title,
                                   kRowValue : value, kRowIcon : icon } mutableCopy];
    if (link.length) row[kRowLink] = link;
    return row;
}
/// The launch switch decides whether the schedule row is frozen.
static BOOL MSGPRowGatesOtherRows(NSString *key) {
    return [key isEqualToString:MSGPKeyAutoClearCache];
}

/// Maps a stored tab-bar choice to the words for it.
static NSString *MSGPTabBarStyleLabel(NSString *style) {
    if ([style isEqualToString:@"black"]) return MSGPL(@"row.tabbarstyle.black");
    if ([style isEqualToString:@"grey"]) return MSGPL(@"row.tabbarstyle.grey");
    return MSGPL(@"row.tabbarstyle.glass");
}

static NSDictionary *MSGPTabBarStyleRow(void) {
    NSMutableDictionary *row =
        [MSGPActionRow(kActionTabBarStyle, MSGPL(@"row.tabbarstyle.title"),
                       MSGPL(@"row.tabbarstyle.desc"), @"square.on.square",
                       NO) mutableCopy];
    row[kRowValue] = MSGPTabBarStyleLabel([MSGPPrefs.shared stringForKey:MSGPKeyTabBarStyle]);
    return row;
}

/// The schedule row, carrying its current choice as the trailing value.
static NSDictionary *MSGPCacheScheduleRow(void) {
    NSMutableDictionary *row =
        [MSGPActionRow(kActionCacheSchedule, MSGPL(@"row.cacheschedule.title"),
                       MSGPL(@"row.cacheschedule.desc"), @"clock.arrow.circlepath",
                       NO) mutableCopy];

    NSString *choice = [MSGPPrefs.shared stringForKey:MSGPKeyCacheSchedule];
    if ([choice isEqualToString:@"12"]) {
        row[kRowValue] = MSGPL(@"row.cacheschedule.12h");
    } else if ([choice isEqualToString:@"24"]) {
        row[kRowValue] = MSGPL(@"row.cacheschedule.24h");
    } else {
        row[kRowValue] = MSGPL(@"row.cacheschedule.off");
    }
    // With the launch switch on, every launch already sweeps and the schedule
    // never gets a turn. Offering it there invites a change that does nothing,
    // so it is frozen instead: muted, and not tappable.
    if (MSGPEnabled(MSGPKeyAutoClearCache)) row[kRowDisabled] = @YES;
    return row;
}

static NSDictionary *MSGPSection(NSString *footer, NSArray *rows) {
    NSMutableDictionary *s = [@{ kSecRows : rows } mutableCopy];
    if (footer.length) s[kSecFooter] = footer;
    return s;
}

#pragma mark - Category definitions

/// The categories as written: each has a title, summary, menu glyph, and the
/// grouped sections shown on its own page. Read through MSGPCategories(), which
/// decides the order they are shown in.
static NSArray<NSDictionary *> *MSGPCategoryCatalog(void) {
    return @[
        @{ kRowTitle : MSGPL(@"cat.appearance.title"), kRowDesc : MSGPL(@"cat.appearance.summary"),
           kRowIcon : @"magic", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPActionRow(kActionAppIcon, MSGPL(@"row.appicon.title"),
                              MSGPL(@"row.appicon.desc"), @"app.badge", NO),
                MSGPTabBarStyleRow(),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.subscriber.title"), kRowDesc : MSGPL(@"cat.subscriber.summary"),
           kRowIcon : @"crown.fill", kRowCategory : @[
            MSGPSection(MSGPL(@"footer.metaplus"), @[
                MSGPSwitchRowConfirm(MSGPKeyMetaPlus, MSGPL(@"row.metaplus.title"),
                                     MSGPL(@"row.metaplus.desc"), @"crown.fill",
                                     MSGPL(@"alert.metaplus.title"),
                                     MSGPL(@"alert.metaplus.message"),
                                     MSGPL(@"alert.metaplus.confirm")),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.stories.title"), kRowDesc : MSGPL(@"cat.stories.summary"),
           kRowIcon : @"eye", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyWatchStoriesAnonymously, MSGPL(@"row.watchstories.title"),
                              MSGPL(@"row.watchstories.desc"), @"eyeglasses"),
            ]),
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyHideReplyBar, MSGPL(@"row.hidereplybar.title"),
                              MSGPL(@"row.hidereplybar.desc"), @"text.bubble"),
                MSGPSwitchRow(MSGPKeyNoAutoAdvance, MSGPL(@"row.noautoadvance.title"),
                              MSGPL(@"row.noautoadvance.desc"), @"forward.end"),
                MSGPSwitchRow(MSGPKeyLoopStories, MSGPL(@"row.loopstories.title"),
                              MSGPL(@"row.loopstories.desc"), @"repeat.circle"),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.chrome.title"), kRowDesc : MSGPL(@"cat.chrome.summary"),
           kRowIcon : @"square.grid.2x2", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyHideMetaAI, MSGPL(@"row.hidemetaai.title"),
                              MSGPL(@"row.hidemetaai.desc"), @"sparkles"),
                MSGPSwitchRow(MSGPKeyHideAlsoFromMeta, MSGPL(@"row.hidealsofrommeta.title"),
                              MSGPL(@"row.hidealsofrommeta.desc"), @"rectangle.stack"),
            ]),
            MSGPSection(MSGPL(@"footer.hidetabs"), @[
                MSGPSwitchRow(MSGPKeyHidePeopleTab, MSGPL(@"row.hidepeopletab.title"),
                              MSGPL(@"row.hidepeopletab.desc"), @"person.2"),
                MSGPSwitchRow(MSGPKeyHideNotificationsTab, MSGPL(@"row.hidenotificationstab.title"),
                              MSGPL(@"row.hidenotificationstab.desc"), @"bell"),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.media.title"), kRowDesc : MSGPL(@"cat.media.summary"),
           kRowIcon : @"photo.on.rectangle", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyUploadHDPhotos, MSGPL(@"row.uploadhd.title"),
                              MSGPL(@"row.uploadhd.desc"), @"photo.badge.checkmark"),
                MSGPSwitchRow(MSGPKeyUnlimitedViewOnce, MSGPL(@"row.unlimitedviewonce.title"),
                              MSGPL(@"row.unlimitedviewonce.desc"), @"eye.circle"),
                MSGPSwitchRow(MSGPKeySaveOnLongPress, MSGPL(@"row.savelongpress.title"),
                              MSGPL(@"row.savelongpress.desc"), @"square.and.arrow.down"),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.privacy.title"), kRowDesc : MSGPL(@"cat.privacy.summary"),
           kRowIcon : @"incognito", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyNoScreenshotDetection, MSGPL(@"row.noscreenshot.title"),
                              MSGPL(@"row.noscreenshot.desc"), @"camera.viewfinder"),
                MSGPSwitchRow(MSGPKeyAllowScreenCapture, MSGPL(@"row.allowcapture.title"),
                              MSGPL(@"row.allowcapture.desc"), @"camera.on.rectangle"),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.general.title"), kRowDesc : MSGPL(@"cat.general.summary"),
           kRowIcon : @"setting", kRowCategory : @[
            // One card per concern: how the app behaves, the cache, then the
            // two that act on the tweak itself.
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyLinksInSafari, MSGPL(@"row.linksinsafari.title"),
                              MSGPL(@"row.linksinsafari.desc"), @"safari.fill"),
                MSGPActionRow(kActionLanguage, MSGPL(@"row.language.title"), nil, @"globe", NO),
                MSGPActionRow(kActionNotificationSounds, MSGPL(@"sounds.title"), MSGPL(@"sounds.summary"), @"bell.fill", NO),
            ]),
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyAutoClearCache, MSGPL(@"row.autoclear.title"), nil,
                              @"arrow.triangle.2.circlepath"),
                MSGPCacheScheduleRow(),
                MSGPActionRow(kActionClearCache, MSGPL(@"row.clearcache.title"), nil,
                              @"trash.fill", NO),
            ]),
            MSGPSection(nil, @[
                MSGPSwitchRow(MSGPKeyNotifyUpdates, MSGPL(@"row.notifyupdates.title"),
                              MSGPL(@"row.notifyupdates.desc"), @"bell.badge"),
                MSGPActionRow(kActionCheckUpdate, MSGPL(@"row.checkupdate.title"),
                              MSGPL(@"row.checkupdate.desc"), @"arrow.down.circle", NO),
            ]),
            MSGPSection(nil, @[
                MSGPActionRow(kActionWelcome, MSGPL(@"row.welcome.title"), nil,
                              @"hand.wave.fill", NO),
                MSGPActionRow(kActionReset, MSGPL(@"row.reset.title"), nil,
                              @"arrow.counterclockwise", YES),
            ]),
        ]},
        @{ kRowTitle : MSGPL(@"cat.logs.title"), kRowDesc : MSGPL(@"cat.logs.summary"),
           kRowIcon : @"ladybug.fill", kRowCategory : @[
            MSGPSection(nil, @[
                MSGPInfoRow(MSGPL(@"logs.recordedlines"),
                            [NSString stringWithFormat:@"%lu", (unsigned long)MSGPLogLineCount()],
                            @"doc.text", nil),
            ]),
            MSGPSection(nil, @[
                MSGPActionRow(kActionLogExport, MSGPL(@"row.logexport.title"),
                              MSGPL(@"row.logexport.desc"), @"square.and.arrow.up", NO),
                MSGPActionRow(kActionLogClear, MSGPL(@"row.logclear.title"),
                              MSGPL(@"row.logclear.desc"), @"trash.fill", NO),
            ]),
        ]},
    ];
}

/// The categories in the order the menu shows them: alphabetical by the title
/// the user is actually reading. -localizedStandardCompare: treats case, accents
/// and digits the way the current language expects, so the order is decided after
/// the strings are resolved. Nothing depends on the position: a pushed page is
/// matched back to its category by glyph, never by index.
static NSArray<NSDictionary *> *MSGPCategories(void) {
    return [MSGPCategoryCatalog() sortedArrayUsingComparator:
        ^NSComparisonResult(NSDictionary *first, NSDictionary *second) {
        return [(NSString *)first[kRowTitle] localizedStandardCompare:second[kRowTitle]];
    }];
}

#pragma mark - Category detail page

@interface MSGPSettingsDetailController : MSGPTableController
- (instancetype)initWithCategory:(NSDictionary *)category;
@end

@implementation MSGPSettingsDetailController {
    NSDictionary *_category;
    NSArray<NSDictionary *> *_sections;
}

- (instancetype)initWithCategory:(NSDictionary *)category {
    if ((self = [super init])) {
        _category = category;
        _sections = category[kRowCategory];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _category[kRowTitle];
}

- (NSArray<NSDictionary *> *)rowsInSection:(NSInteger)section {
    return _sections[section][kSecRows];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)_sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[self rowsInSection:section].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return _sections[section][kSecFooter];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MSGPSettingsCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellIdentifier forIndexPath:indexPath];
    [self configureCell:cell withRow:[self rowsInSection:indexPath.section][indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = [self rowsInSection:indexPath.section][indexPath.row];
    if (![row[kRowType] isEqualToString:kTypeAction]) return;
    // userInteractionEnabled already stops a tap; this is the guard for anything
    // that reaches the delegate another way, such as an accessibility action.
    if ([row[kRowDisabled] boolValue]) return;
    NSString *action = row[kRowKey];

    if ([action isEqualToString:kActionReset]) {
        [self confirmReset];
        return;
    }
    if ([action isEqualToString:kActionAppIcon]) {
        [self.navigationController pushViewController:[[MSGPAppIconController alloc] init]
                                             animated:YES];
    } else if ([action isEqualToString:kActionLanguage]) {
        [self.navigationController pushViewController:[[MSGPLanguageController alloc] init]
                                             animated:YES];
    } else if ([action isEqualToString:kActionNotificationSounds]) {
        [self.navigationController pushViewController:[[MSGPNotificationSoundController alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    } else if ([action isEqualToString:kActionClearCache]) {
        [self clearCache];
    } else if ([action isEqualToString:kActionCacheSchedule]) {
        [self presentCacheSchedulePicker];
    } else if ([action isEqualToString:kActionTabBarStyle]) {
        [self presentTabBarStylePicker];
    } else if ([action isEqualToString:kActionWelcome]) {
        // Settings is in the way of a full-screen sheet, so it goes first.
        [self dismissViewControllerAnimated:YES
                                 completion:^{ [MSGPWelcomeController present]; }];
    } else if ([action isEqualToString:kActionCheckUpdate]) {
        [MSGPUpdateChecker checkManually];
    } else if ([action isEqualToString:kActionLogExport]) {
        [self exportLogs];
    } else if ([action isEqualToString:kActionLogClear]) {
        MSGPLogClear();
        // Rebuild the page so the recorded-line count drops to 0 at once, rather
        // than showing the pre-clear count until the user leaves and comes back.
        [self reloadCurrentCategory];
        [MSGPToastManager.shared showMessage:MSGPL(@"toast.logCleared") success:YES];
    }
}

- (void)reloadCurrentCategory {
    NSString *icon = _category[kRowIcon];
    for (NSDictionary *category in MSGPCategories()) {
        if ([category[kRowIcon] isEqualToString:icon]) {
            _category = category;
            _sections = category[kRowCategory];
            break;
        }
    }
    self.title = _category[kRowTitle];
    [self.tableView reloadData];
}

// Re-localize when returning from a pushed page (e.g. the language picker).
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadCurrentCategory];
}

/// What the floating tab bar is made of.
- (void)presentTabBarStylePicker {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:MSGPL(@"row.tabbarstyle.title")
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];

    __weak __typeof(self) weakSelf = self;
    for (NSString *value in @[ @"glass", @"black", @"grey" ]) {
        [sheet addAction:[UIAlertAction actionWithTitle:MSGPTabBarStyleLabel(value)
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *a) {
            [MSGPPrefs.shared setString:value forKey:MSGPKeyTabBarStyle];
            [MSGPPrefs.shared commit];
            [weakSelf reloadCurrentCategory];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:MSGPL(@"common.cancel")
                                             style:UIAlertActionStyleCancel handler:nil]];
    sheet.view.tintColor = UIColor.systemBlueColor;
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
    [self presentViewController:sheet animated:YES completion:nil];
}

/// How often the automatic sweep runs.
- (void)presentCacheSchedulePicker {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:MSGPL(@"row.cacheschedule.title")
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];

    __weak __typeof(self) weakSelf = self;
    void (^choose)(NSString *) = ^(NSString *value) {
        [MSGPPrefs.shared setString:value forKey:MSGPKeyCacheSchedule];
        [MSGPPrefs.shared commit];
        [weakSelf reloadCurrentCategory];
    };
    NSArray<NSArray<NSString *> *> *choices = @[
        @[ @"24",  MSGPL(@"row.cacheschedule.24h") ],
        @[ @"12",  MSGPL(@"row.cacheschedule.12h") ],
        @[ @"off", MSGPL(@"row.cacheschedule.off") ],
    ];
    for (NSArray<NSString *> *choice in choices) {
        NSString *value = choice.firstObject;
        [sheet addAction:[UIAlertAction actionWithTitle:choice.lastObject
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *a) { choose(value); }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:MSGPL(@"common.cancel")
                                             style:UIAlertActionStyleCancel handler:nil]];
    sheet.view.tintColor = UIColor.systemBlueColor;

    // iPad: anchor the popover to the centre of the screen, or it crashes for
    // want of a source view.
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

#pragma mark - Top-level menu

@interface MSGPSettingsMenuController : MSGPTableController
@end

@implementation MSGPSettingsMenuController {
    NSArray<NSArray<NSDictionary *> *> *_sections;  // menu sections of rows
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MSGPL(@"nav.settings");
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                      target:self action:@selector(dismissSettings)];
    self.navigationItem.leftBarButtonItem.tintColor = MSGPTintColor();
    [self rebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
    [self.tableView reloadData];
}

- (void)rebuild {
    NSMutableArray *categoryRows = [NSMutableArray array];
    for (NSDictionary *category in MSGPCategories()) {
        [categoryRows addObject:@{
            kRowType : kTypeCategory,
            kRowTitle : category[kRowTitle],
            kRowDesc : category[kRowDesc],
            kRowIcon : category[kRowIcon],
            kRowCategory : category[kRowCategory],
        }];
    }

    // Versions are auto-detected, never hardcoded: Messenger's from the host
    // app's Info.plist, ours from the control file (via the MSGP_VERSION macro).
    NSString *msgrVersion =
        [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"-";
    NSString *osVersion = [NSString stringWithFormat:@"%@ %@",
                           UIDevice.currentDevice.systemName,
                           UIDevice.currentDevice.systemVersion];

    NSMutableArray *sections = [NSMutableArray array];

    // Omitted entirely while the catalog is empty, so the skeleton does not
    // show an empty card above the info card.
    if (categoryRows.count) [sections addObject:categoryRows];

    [sections addObject:@[
        MSGPInfoRow(MSGPL(@"info.developer"), @"S. SHAJON", @"people", nil),
        MSGPInfoRow(MSGPL(@"info.telegram"), @"@ReFacebookPlus", @"telegram", kTelegramURL),
        MSGPInfoRow(MSGPL(@"info.github"), kGitHubOwner, @"github", kGitHubURL),
        MSGPInfoRow(MSGPL(@"info.plusVersion"), MSGP_VERSION, @"logo", nil),
        MSGPInfoRow(MSGPL(@"info.appVersion"), msgrVersion, @"message.fill", nil),
        MSGPInfoRow(MSGPL(@"info.iosVersion"), osVersion, @"gear", nil),
        MSGPInfoRow(MSGPL(@"info.deviceName"), MSGPDeviceDisplayName(), @"iphone", nil),
    ]];

    // Reset sits here rather than inside a category, so it stays reachable
    // whatever the catalog holds. Suspend is below it because several options
    // only take effect on a fresh launch, and this is the one-tap way to
    // force-close the app.
    [sections addObject:@[
        MSGPActionRow(kActionReset, MSGPL(@"row.reset.title"), nil,
                      @"arrow.counterclockwise", YES),
        MSGPActionRow(kActionSuspend, MSGPL(@"row.suspend.title"), MSGPL(@"row.suspend.desc"),
                      @"power", NO),
    ]];

    _sections = sections;
}

- (void)dismissSettings {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)_sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_sections[section].count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MSGPSettingsCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellIdentifier forIndexPath:indexPath];
    [self configureCell:cell withRow:_sections[indexPath.section][indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = _sections[indexPath.section][indexPath.row];

    if ([row[kRowType] isEqualToString:kTypeCategory]) {
        [self.navigationController pushViewController:
            [[MSGPSettingsDetailController alloc] initWithCategory:row] animated:YES];
        return;
    }
    if ([row[kRowKey] isEqualToString:kActionReset]) {
        [self confirmReset];
        return;
    }
    if ([row[kRowKey] isEqualToString:kActionSuspend]) {
        [self suspendApp];
        return;
    }
    NSString *link = row[kRowLink];
    if (link.length) {
        NSURL *url = [NSURL URLWithString:link];
        if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }
}

/// Force-closes Messenger: suspends it to the background (so it animates away
/// like a normal home-button exit), then terminates the process. Reopening gives
/// a clean, fresh launch that applies any options which only take effect at start.
- (void)suspendApp {
    UIApplication *app = UIApplication.sharedApplication;
    if ([app respondsToSelector:@selector(suspend)]) {
        [app performSelector:@selector(suspend)];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ exit(0); });
}

@end

#pragma mark - Public entry

@implementation MSGPSettingsController

+ (void)presentFromViewController:(UIViewController *)viewController {
    UIViewController *host = viewController ?: [MSGPSheetPresenter topViewController];
    while (host.presentedViewController) host = host.presentedViewController;
    if (!host) return;

    MSGPSettingsMenuController *menu = [[MSGPSettingsMenuController alloc] init];
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:menu];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    // Paint the container black up front so the panel slides in already-dark.
    navigation.view.backgroundColor = MSGPPanelColor();
    [host presentViewController:navigation animated:YES completion:nil];
}

@end
