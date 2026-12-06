// Preview Facebook Plus, Meta's paid subscriber tier, in the UI.
//
// Every perk funnels through one Swift benefit checker whose -isBenefitActive:
// answers each "is this perk active?" question: the custom app icon, chat
// fonts, the accent colour and story preview all ask it. Forcing YES lifts the
// client gate only; the servers still validate on use, which is why the
// settings toggle confirms before switching on.

#import "MSGPPrefs.h"
#import "MSGPTrace.h"
#import "MSGPlus.h"

#import <objc/runtime.h>

%group MSGPPlus

%hook _TtC27MSGSubsBenefitStatusChecker27MSGSubsBenefitStatusChecker

- (BOOL)isBenefitActive:(NSInteger)benefitType {
    if (MSGPEnabled(MSGPKeyMetaPlus)) return YES;
    return %orig;
}

%end

%end // MSGPPlus

void MSGPInitPlusHooks(void) {
    // Installed whatever the toggle says and read when it fires, so the switch
    // takes effect without a relaunch.
    if (objc_getClass("_TtC27MSGSubsBenefitStatusChecker27MSGSubsBenefitStatusChecker")) {
        MSGP_ONCE(gPlus) {
            %init(MSGPPlus);
            MSGPDiag(@"plus", @"subscriber benefit gate installed");
        }
    }
}
