#import <Cocoa/Cocoa.h>
#import "Models.h"
#import "Collectors.h"
#import "PopoverViewController.h"

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSPopover *popover;
@property (nonatomic, strong) PopoverViewController *popoverVC;
@property (nonatomic, strong) UsageSnapshot *snapshot;
@property (nonatomic, assign) MenuBarLabelStyle labelStyle;
@property (nonatomic, assign) BOOL isRefreshingLocal;
@property (nonatomic, assign) BOOL isRefreshingQuota;
@property (nonatomic, strong) NSTimer *localTimer;
@property (nonatomic, strong) NSTimer *quotaTimer;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

    self.snapshot = [[UsageSnapshot alloc] init];
    self.labelStyle = (MenuBarLabelStyle)[[NSUserDefaults standardUserDefaults] integerForKey:@"menuBarLabelStyle"];

    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    if (self.statusItem.button) {
        NSImage *icon = [NSImage imageWithSystemSymbolName:@"gauge.with.dots.needle.67percent"
                                  accessibilityDescription:@"TokenBar"];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:11.5
                                                                                          weight:NSFontWeightMedium];
        self.statusItem.button.image = [icon imageWithSymbolConfiguration:cfg];
        self.statusItem.button.imagePosition = NSImageLeading;
        self.statusItem.button.target = self;
        self.statusItem.button.action = @selector(togglePopover:);
    }

    self.popoverVC = [[PopoverViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    self.popoverVC.onRefreshRequested = ^{
        [weakSelf refreshLocal];
        [weakSelf refreshQuota];
    };
    self.popoverVC.onLabelStyleChanged = ^(MenuBarLabelStyle style) {
        weakSelf.labelStyle = style;
        [[NSUserDefaults standardUserDefaults] setInteger:style forKey:@"menuBarLabelStyle"];
        [weakSelf updateUI];
    };
    self.popoverVC.onQuitRequested = ^{
        [NSApp terminate:nil];
    };

    self.popover = [[NSPopover alloc] init];
    self.popover.contentViewController = self.popoverVC;
    self.popover.behavior = NSPopoverBehaviorTransient;

    [self updateUI];
    [self refreshLocal];
    [self refreshQuota];

    self.localTimer = [NSTimer scheduledTimerWithTimeInterval:300.0
                                                       target:self
                                                     selector:@selector(refreshLocal)
                                                     userInfo:nil
                                                      repeats:YES];
    self.localTimer.tolerance = 30.0;
    self.quotaTimer = [NSTimer scheduledTimerWithTimeInterval:300.0
                                                       target:self
                                                     selector:@selector(refreshQuota)
                                                     userInfo:nil
                                                      repeats:YES];
    self.quotaTimer.tolerance = 30.0;
}

- (void)togglePopover:(id)sender {
    if (self.popover.isShown) {
        [self.popover performClose:sender];
    } else if (self.statusItem.button) {
        [self.popover showRelativeToRect:self.statusItem.button.bounds
                                  ofView:self.statusItem.button
                           preferredEdge:NSRectEdgeMinY];
        [self updateUI];
        if (!self.snapshot.lastLocalRefresh || [[NSDate date] timeIntervalSinceDate:self.snapshot.lastLocalRefresh] > 5.0) {
            [self refreshLocal];
        }
        [NSApp activateIgnoringOtherApps:YES];
    }
}

- (void)refreshLocal {
    if (self.isRefreshingLocal) return;
    self.isRefreshingLocal = YES;
    [self updateUI];

    NSDate *startOfDay = [TokenFormatting startOfToday];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<ModelTokenUsage *> *agyModels = [AntigravityCollector fetchDailyUsageForStartOfDay:startOfDay];
        NSError *ocErr = nil;
        NSArray<ModelTokenUsage *> *ocModels = [OpenCodeCollector fetchDailyUsageForStartOfDay:startOfDay error:&ocErr];

        dispatch_async(dispatch_get_main_queue(), ^{
            self.snapshot.antigravityModels = agyModels ?: @[];
            self.snapshot.opencodeModels = ocModels ?: @[];
            self.snapshot.opencodeError = ocErr.localizedDescription;
            self.snapshot.lastLocalRefresh = [NSDate date];
            self.isRefreshingLocal = NO;
            [self updateUI];
        });
    });
}

- (void)refreshQuota {
    if (self.isRefreshingQuota) return;
    self.isRefreshingQuota = YES;
    [self updateUI];

    [AntigravityCollector fetchQuotaWithCompletion:^(NSArray<QuotaGroup *> * _Nullable groups, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (groups) {
                self.snapshot.antigravityQuotas = groups;
                self.snapshot.antigravityError = nil;
                self.snapshot.lastQuotaRefresh = [NSDate date];
            } else {
                self.snapshot.antigravityError = error.localizedDescription ?: @"Unknown error";
            }
            self.isRefreshingQuota = NO;
            [self updateUI];
        });
    }];
}

- (void)updateUI {
    NSString *total = [TokenFormatting compactCount:self.snapshot.totalTokensToday];
    QuotaBucket *fiveH = self.snapshot.primaryFiveHourBucket;
    NSString *fiveHourStr = fiveH ? [NSString stringWithFormat:@"%ld%%", (long)fiveH.remainingPercent] : nil;

    NSString *title = total;
    if (self.labelStyle == MenuBarLabelStyleQuotaAndTokens) {
        title = fiveHourStr ? [NSString stringWithFormat:@"%@ · %@", fiveHourStr, total] : total;
    } else if (self.labelStyle == MenuBarLabelStyleQuotaOnly) {
        title = fiveHourStr ?: @"—";
    }

    if (self.statusItem.button) {
        NSFont *mono = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightMedium];
        NSDictionary *baseAttrs = @{
            NSFontAttributeName: mono,
            NSKernAttributeName: @(-0.3),
            NSBaselineOffsetAttributeName: @(0.5),
        };
        NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:@" " attributes:baseAttrs];
        if (self.labelStyle == MenuBarLabelStyleQuotaAndTokens && fiveHourStr) {
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:fiveHourStr attributes:baseAttrs]];
            NSMutableDictionary *sepAttrs = [baseAttrs mutableCopy];
            sepAttrs[NSForegroundColorAttributeName] = [NSColor.labelColor colorWithAlphaComponent:0.45];
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:sepAttrs]];
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:total attributes:baseAttrs]];
        } else {
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:title attributes:baseAttrs]];
        }
        self.statusItem.button.attributedTitle = attr;
    }

    [self.popoverVC updateWithSnapshot:self.snapshot
                            labelStyle:self.labelStyle
                          isRefreshing:(self.isRefreshingLocal || self.isRefreshingQuota)];
    if (self.popover.isShown && self.popoverVC.preferredContentSize.height > 0) {
        self.popover.contentSize = self.popoverVC.preferredContentSize;
    }
}

@end

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
