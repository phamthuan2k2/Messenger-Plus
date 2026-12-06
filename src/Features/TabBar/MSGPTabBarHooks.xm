// The floating tab bar's material.
//
// Messenger draws it in two layers: MDSFloatingContainerView carries a 1pt
// border and a 25.5pt radius, and a plain UIView inside it carries the fill,
// #333334 with a soft shadow. Both are left exactly as they are on the default
// setting; the other two replace only the fill and the border colour.
//
// Liquid glass is the real UIGlassEffect, reached through the runtime because
// this builds against an older SDK, and it is iOS 26 and later only. Below that
// there is no approximation worth drawing, so it falls back to the black
// treatment rather than to something that merely looks like frosted plastic.

#import "MSGPHeaders.h"
#import "MSGPPrefs.h"
#import "MSGPResources.h"
#import "MSGPTrace.h"
#import "MSGPlus.h"

#import <objc/message.h>
#import <objc/runtime.h>

static const CGFloat kMSGPTabBarRadius = 25.5;

/// A real glass effect, or nil where the OS has none.
static UIVisualEffect *MSGPGlassEffect(void) {
    Class glass = NSClassFromString(@"UIGlassEffect");
    if (!glass) return nil;

    // +effectWithStyle: takes an enum, so it cannot go through
    // -performSelector:; 0 is UIGlassEffectStyleRegular.
    SEL withStyle = @selector(effectWithStyle:);
    UIVisualEffect *effect = nil;
    if ([glass respondsToSelector:withStyle]) {
        effect = ((id (*)(Class, SEL, NSInteger))objc_msgSend)(glass, withStyle, 0);
    } else {
        effect = [[glass alloc] init];
    }
    return [effect isKindOfClass:UIVisualEffect.class] ? effect : nil;
}

/// Capsule corners. A glass view ignores layer.cornerRadius, so iOS 26 answers
/// for the shape with a corner configuration instead.
static void MSGPRoundAsCapsule(UIView *view) {
    Class corners = NSClassFromString(@"UICornerConfiguration");
    SEL capsule = @selector(capsuleConfiguration);
    SEL setConfig = @selector(setCornerConfiguration:);

    // Sent through objc_msgSend, not -performSelector:, which ARC refuses here
    // because it cannot see the ownership of an unknown selector's result.
    if (corners && [corners respondsToSelector:capsule] &&
        [view respondsToSelector:setConfig]) {
        id configuration = ((id (*)(Class, SEL))objc_msgSend)(corners, capsule);
        if (configuration) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, setConfig, configuration);
            return;
        }
    }
    view.layer.cornerRadius = kMSGPTabBarRadius;
}

/// The container that carries the border, the host that takes our glass, and
/// the view inside it that carries the fill. Found by shape rather than by
/// class name: the container is the bar-sized subview, and the fill is the
/// plain UIView inside it. On iOS 26 the container can be a UIVisualEffectView,
/// which keeps its children in contentView and asserts on a direct addSubview:.
static void MSGPTabBarLayers(UIView *bar, UIView **container, UIView **host, UIView **fill) {
    *container = nil;
    *host = nil;
    *fill = nil;

    for (UIView *view in bar.subviews) {
        if (!CGSizeEqualToSize(view.bounds.size, bar.bounds.size)) continue;
        if (view.tag == MSGPTabBarGlassTag) continue;

        *container = view;
        *host = [view isKindOfClass:UIVisualEffectView.class]
                    ? ((UIVisualEffectView *)view).contentView : view;
        for (UIView *child in (*host).subviews) {
            if (child.tag != MSGPTabBarGlassTag &&
                CGSizeEqualToSize(child.bounds.size, view.bounds.size)) {
                *fill = child;
                break;
            }
        }
        return;
    }
}

static void MSGPApplyTabBarStyle(UIView *bar) {
    NSString *style = [MSGPPrefs.shared stringForKey:MSGPKeyTabBarStyle];
    UIView *container = nil;
    UIView *host = nil;
    UIView *fill = nil;
    MSGPTabBarLayers(bar, &container, &host, &fill);
    if (!container) return;

    UIVisualEffectView *glass = (UIVisualEffectView *)[host viewWithTag:MSGPTabBarGlassTag];

    if ([style isEqualToString:@"grey"]) {
        // Messenger's own look: put back anything we took away.
        [glass removeFromSuperview];
        fill.hidden = NO;
        return;
    }

    UIVisualEffect *effect = [style isEqualToString:@"glass"] ? MSGPGlassEffect() : nil;
    if (effect) {
        fill.hidden = YES;
        container.layer.borderWidth = 0.0;
        if (!glass) {
            glass = [[UIVisualEffectView alloc] initWithEffect:effect];
            glass.tag = MSGPTabBarGlassTag;
            glass.userInteractionEnabled = NO;
            MSGPRoundAsCapsule(glass);
            [host insertSubview:glass atIndex:0];
        }
        glass.frame = host.bounds;
        glass.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        return;
    }

    // Black fill, with the bar's default grey as its border.
    [glass removeFromSuperview];
    fill.hidden = NO;
    fill.backgroundColor = UIColor.blackColor;
    container.layer.borderWidth = 1.0;
    container.layer.borderColor =
        [UIColor colorWithRed:0.2 green:0.2 blue:0.204 alpha:1.0].CGColor;
}

#pragma mark - Hiding tabs

// The bar is a custom Swift view that lays its buttons out by frame, not a
// UITabBar, so there is no -setItems: to filter and no ObjC seam on the bar or
// its controller. Each button is a direct subview tagged by accessibilityIdentifier
// ("tabbar-people", "tabbar-jewel-notification-menu", …). So a hidden tab is its
// button hidden in layout, the rest spread back across the bar with the bar's own
// even-slot spacing, and the selection pill moved under the selected tab.
static void MSGPApplyTabHiding(UIView *bar) {
    BOOL hidePeople = MSGPEnabled(MSGPKeyHidePeopleTab);
    BOOL hideNotifs = MSGPEnabled(MSGPKeyHideNotificationsTab);

    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    UIView *selected = nil;
    UIView *pill = nil;
    NSUInteger hiddenCount = 0;

    for (UIView *sub in bar.subviews) {
        NSString *ident = sub.accessibilityIdentifier;
        if ([ident hasPrefix:@"tabbar-"]) {
            BOOL hide = (hidePeople && [ident isEqualToString:@"tabbar-people"]) ||
                        (hideNotifs && [ident isEqualToString:@"tabbar-jewel-notification-menu"]);
            sub.hidden = hide;
            if (hide) {
                hiddenCount++;
            } else {
                [visible addObject:sub];
                if ([sub isKindOfClass:UIControl.class] && [(UIControl *)sub isSelected]) {
                    selected = sub;
                }
            }
        } else if (sub.bounds.size.width > 0 &&
                   sub.bounds.size.width < bar.bounds.size.width * 0.6 &&
                   !CGSizeEqualToSize(sub.bounds.size, bar.bounds.size)) {
            pill = sub;   // the selection highlight: one tab wide, not the bar fill
        }
    }

    // Nothing hidden: leave the bar's own layout (and any un-hide) untouched.
    if (hiddenCount == 0 || visible.count == 0) return;

    [visible sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    CGFloat barWidth = bar.bounds.size.width;
    for (NSUInteger i = 0; i < visible.count; i++) {
        UIView *button = visible[i];
        CGFloat center = barWidth * (i + 0.5) / visible.count;   // the bar's own formula
        CGRect frame = button.frame;
        frame.origin.x = center - frame.size.width / 2.0;
        button.frame = frame;
    }

    // Grow the selection pill to the wider slot, in step with the button count:
    // its width is scaled from the (bar-reset) button width, so it never compounds.
    if (pill && selected) {
        CGFloat scale = (CGFloat)(visible.count + hiddenCount) / (CGFloat)visible.count;
        CGRect frame = pill.frame;
        frame.size.width = selected.bounds.size.width * scale;
        pill.frame = frame;
        CGPoint center = pill.center;
        center.x = selected.center.x;
        pill.center = center;
    }
}

%group MSGPTabBar

%hook _TtC15MDSModernTabBar15MDSModernTabBar

- (void)layoutSubviews {
    %orig;
    MSGP_GUARD(@"tabbar", MSGPApplyTabBarStyle(self); MSGPApplyTabHiding(self));
}

%end

%end // MSGPTabBar

void MSGPInitTabBarHooks(void) {
    if (objc_getClass("_TtC15MDSModernTabBar15MDSModernTabBar")) {
        MSGP_ONCE(gTabBar) {
            %init(MSGPTabBar);
            MSGPDiag(@"tabbar", @"style hook installed, glass %@",
                     MSGPGlassEffect() ? @"available" : @"unavailable on this iOS");
        }
    }
}
