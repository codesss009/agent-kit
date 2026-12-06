#import "PopoverViewController.h"

static NSColor *tokenBarGreen(void) {
    return [NSColor colorWithName:@"TokenBarGreen" dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSAppearanceName best = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]];
        if ([best isEqualToString:NSAppearanceNameDarkAqua]) {
            return [NSColor colorWithSRGBRed:0.11 green:0.62 blue:0.32 alpha:1.0];
        }
        return [NSColor colorWithSRGBRed:0.05 green:0.48 blue:0.22 alpha:1.0];
    }];
}

@interface QuotaProgressBar : NSView
@property (nonatomic, assign) double fraction;
@property (nonatomic, strong) NSColor *barColor;
@end

@implementation QuotaProgressBar
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect bounds = self.bounds;
    CGFloat radius = bounds.size.height / 2.0;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];
    [[NSColor.labelColor colorWithAlphaComponent:0.08] setFill];
    [bg fill];

    double clamped = MAX(0.0, MIN(1.0, self.fraction));
    if (clamped > 0) {
        CGFloat fillWidth = MAX(bounds.size.height, bounds.size.width * clamped);
        NSRect fillRect = NSMakeRect(0, 0, MIN(bounds.size.width, fillWidth), bounds.size.height);
        NSBezierPath *fg = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:radius yRadius:radius];
        [(self.barColor ?: tokenBarGreen()) setFill];
        [fg fill];
    }
}
@end

@interface CardContainerView : NSView
@end

@implementation CardContainerView
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect inset = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:inset xRadius:8.0 yRadius:8.0];
    [[NSColor.labelColor colorWithAlphaComponent:0.045] setFill];
    [path fill];
    [[NSColor.labelColor colorWithAlphaComponent:0.13] setStroke];
    path.lineWidth = 1.0;
    [path stroke];
}
@end

@interface HairlineSeparatorView : NSView
@end

@implementation HairlineSeparatorView
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    [[NSColor.labelColor colorWithAlphaComponent:0.09] setFill];
    NSRectFill(self.bounds);
}
@end

@interface FlippedClipDocumentView : NSView
@end

@implementation FlippedClipDocumentView
- (BOOL)isFlipped { return YES; }
@end

@interface PopoverViewController ()
@property (nonatomic, strong) NSStackView *contentStack;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSLayoutConstraint *scrollHeightConstraint;
@property (nonatomic, strong) NSTextField *updatedLabel;
@property (nonatomic, strong) NSButton *refreshButton;
@property (nonatomic, strong) NSPopUpButton *stylePopup;
@property (nonatomic, strong) NSTextField *combinedLabel;
@property (nonatomic, strong) UsageSnapshot *latestSnapshot;
@property (nonatomic, assign) MenuBarLabelStyle currentStyle;
@property (nonatomic, assign) BOOL isRefreshingState;
@property (nonatomic, assign) BOOL needsRender;
@end

@implementation PopoverViewController

static const CGFloat kPopoverWidth = 356.0;
static const CGFloat kOuterPadding = 12.0;
static const CGFloat kContentWidth = kPopoverWidth - (kOuterPadding * 2.0);

static NSFont *monoFont(CGFloat size, NSFontWeight weight) {
    return [NSFont monospacedSystemFontOfSize:size weight:weight];
}

static NSTextField *makeLabel(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *tf = [NSTextField labelWithString:text];
    tf.font = font;
    tf.textColor = color;
    tf.lineBreakMode = NSLineBreakByTruncatingMiddle;
    return tf;
}

static NSTextField *makeTrackedLabel(NSString *text, NSFont *font, NSColor *color, CGFloat kern) {
    NSTextField *tf = [NSTextField labelWithString:@""];
    tf.lineBreakMode = NSLineBreakByTruncatingMiddle;
    tf.attributedStringValue = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
        NSKernAttributeName: @(kern),
    }];
    return tf;
}

static NSView *makeCardBox(NSView *inner) {
    CardContainerView *box = [[CardContainerView alloc] init];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:8.0],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8.0],
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:10.0],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10.0],
    ]];
    return box;
}

static NSView *makeHairline(void) {
    HairlineSeparatorView *line = [[HairlineSeparatorView alloc] init];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [line.heightAnchor constraintEqualToConstant:1.0].active = YES;
    return line;
}

static NSView *makeStatCell(NSString *labelText, NSString *valueText) {
    NSStackView *cell = [[NSStackView alloc] init];
    cell.orientation = NSUserInterfaceLayoutOrientationVertical;
    cell.alignment = NSLayoutAttributeLeading;
    cell.spacing = 1.5;

    NSTextField *lbl = makeTrackedLabel(labelText, monoFont(8.0, NSFontWeightMedium), NSColor.tertiaryLabelColor, 0.5);
    NSTextField *val = makeLabel(valueText, monoFont(10.0, NSFontWeightSemibold), NSColor.labelColor);
    [cell addArrangedSubview:lbl];
    [cell addArrangedSubview:val];
    return cell;
}

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, kPopoverWidth, 220)];
    root.material = NSVisualEffectMaterialPopover;
    root.state = NSVisualEffectStateActive;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    self.view = root;

    NSStackView *outer = [[NSStackView alloc] init];
    outer.orientation = NSUserInterfaceLayoutOrientationVertical;
    outer.alignment = NSLayoutAttributeLeading;
    outer.spacing = 7.0;
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:outer];

    [NSLayoutConstraint activateConstraints:@[
        [outer.topAnchor constraintEqualToAnchor:root.topAnchor constant:10.0],
        [outer.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-10.0],
        [outer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kOuterPadding],
        [outer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-kOuterPadding],
        [root.widthAnchor constraintEqualToConstant:kPopoverWidth],
    ]];

    // Header
    NSStackView *header = [[NSStackView alloc] init];
    header.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    header.alignment = NSLayoutAttributeCenterY;
    header.spacing = 5.0;

    NSImage *meterIcon = [NSImage imageWithSystemSymbolName:@"gauge.with.dots.needle.67percent" accessibilityDescription:@"TokenBar"];
    NSImageSymbolConfiguration *meterCfg = [NSImageSymbolConfiguration configurationWithPointSize:11.5 weight:NSFontWeightMedium];
    NSImageView *iconView = [NSImageView imageViewWithImage:[meterIcon imageWithSymbolConfiguration:meterCfg]];
    iconView.contentTintColor = NSColor.secondaryLabelColor;

    NSTextField *title = makeTrackedLabel(@"TOKENBAR", monoFont(11.5, NSFontWeightSemibold), NSColor.labelColor, 0.8);
    self.updatedLabel = makeLabel(@"", monoFont(9.5, NSFontWeightRegular), NSColor.tertiaryLabelColor);

    NSImage *refreshIcon = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"];
    NSImageSymbolConfiguration *refreshCfg = [NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightMedium];
    self.refreshButton = [NSButton buttonWithImage:[refreshIcon imageWithSymbolConfiguration:refreshCfg]
                                            target:self
                                            action:@selector(handleRefresh:)];
    self.refreshButton.bezelStyle = NSBezelStyleInline;
    self.refreshButton.bordered = NO;

    NSView *spacer = [[NSView alloc] init];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [header addArrangedSubview:iconView];
    [header addArrangedSubview:title];
    [header addArrangedSubview:spacer];
    [header addArrangedSubview:self.updatedLabel];
    [header addArrangedSubview:self.refreshButton];
    [outer addArrangedSubview:header];
    [header.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    NSView *topDiv = makeHairline();
    [outer addArrangedSubview:topDiv];
    [topDiv.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    // Scrollable content
    FlippedClipDocumentView *docView = [[FlippedClipDocumentView alloc] init];
    docView.translatesAutoresizingMaskIntoConstraints = NO;

    self.contentStack = [[NSStackView alloc] init];
    self.contentStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.contentStack.alignment = NSLayoutAttributeLeading;
    self.contentStack.spacing = 10.0;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    [docView addSubview:self.contentStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.topAnchor constraintEqualToAnchor:docView.topAnchor constant:1.0],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:docView.leadingAnchor],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:docView.trailingAnchor],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:docView.bottomAnchor constant:-1.0],
    ]];

    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = docView;
    self.scrollView = scroll;
    [outer addArrangedSubview:scroll];

    self.scrollHeightConstraint = [scroll.heightAnchor constraintEqualToConstant:160];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToAnchor:outer.widthAnchor],
        self.scrollHeightConstraint,
        [docView.widthAnchor constraintEqualToConstant:kContentWidth],
    ]];

    NSView *botDiv = makeHairline();
    [outer addArrangedSubview:botDiv];
    [botDiv.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    // Footer block
    NSStackView *footerBlock = [[NSStackView alloc] init];
    footerBlock.orientation = NSUserInterfaceLayoutOrientationVertical;
    footerBlock.alignment = NSLayoutAttributeLeading;
    footerBlock.spacing = 6.0;

    NSStackView *totalRow = [[NSStackView alloc] init];
    totalRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    NSTextField *combTitle = makeTrackedLabel(@"TODAY TOTAL", monoFont(9.5, NSFontWeightSemibold), NSColor.secondaryLabelColor, 0.6);
    self.combinedLabel = makeLabel(@"0 tokens", monoFont(10.5, NSFontWeightSemibold), NSColor.labelColor);
    NSView *totSpacer = [[NSView alloc] init];
    [totSpacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [totalRow addArrangedSubview:combTitle];
    [totalRow addArrangedSubview:totSpacer];
    [totalRow addArrangedSubview:self.combinedLabel];

    NSStackView *controlsRow = [[NSStackView alloc] init];
    controlsRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.stylePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.stylePopup.controlSize = NSControlSizeSmall;
    [self.stylePopup addItemsWithTitles:@[@"5h % + Tokens", @"Tokens Only", @"5h % Only"]];
    self.stylePopup.target = self;
    self.stylePopup.action = @selector(handleStyleChange:);

    NSButton *quitBtn = [NSButton buttonWithTitle:@"Quit" target:self action:@selector(handleQuit:)];
    quitBtn.controlSize = NSControlSizeSmall;
    quitBtn.bezelStyle = NSBezelStyleRounded;

    NSView *footSpacer = [[NSView alloc] init];
    [footSpacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [controlsRow addArrangedSubview:self.stylePopup];
    [controlsRow addArrangedSubview:footSpacer];
    [controlsRow addArrangedSubview:quitBtn];

    [footerBlock addArrangedSubview:totalRow];
    [footerBlock addArrangedSubview:controlsRow];
    [totalRow.widthAnchor constraintEqualToAnchor:footerBlock.widthAnchor].active = YES;
    [controlsRow.widthAnchor constraintEqualToAnchor:footerBlock.widthAnchor].active = YES;

    [outer addArrangedSubview:footerBlock];
    [footerBlock.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.needsRender = YES;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    if (self.needsRender && self.latestSnapshot) {
        [self updateWithSnapshot:self.latestSnapshot
                      labelStyle:self.currentStyle
                    isRefreshing:self.isRefreshingState];
    }
}

- (void)updateWithSnapshot:(UsageSnapshot *)snapshot
                labelStyle:(MenuBarLabelStyle)labelStyle
              isRefreshing:(BOOL)isRefreshing {
    self.latestSnapshot = snapshot;
    self.currentStyle = labelStyle;
    self.isRefreshingState = isRefreshing;
    if (!self.isViewLoaded || self.view.window == nil) {
        self.needsRender = YES;
        return;
    }
    self.needsRender = NO;

    [self.stylePopup selectItemAtIndex:labelStyle];
    self.refreshButton.enabled = !isRefreshing;

    if (snapshot.lastLocalRefresh) {
        static NSDateFormatter *timeFmt = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            timeFmt = [[NSDateFormatter alloc] init];
            timeFmt.timeStyle = NSDateFormatterShortStyle;
            timeFmt.dateStyle = NSDateFormatterNoStyle;
        });
        self.updatedLabel.stringValue = [timeFmt stringFromDate:snapshot.lastLocalRefresh];
    }

    self.combinedLabel.stringValue = [NSString stringWithFormat:@"%@ tokens", [TokenFormatting compactCount:snapshot.totalTokensToday]];

    for (NSView *v in [self.contentStack.arrangedSubviews copy]) {
        [self.contentStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }

    [self addAntigravitySection:snapshot];
    [self addOpenCodeSection:snapshot];

    [self.scrollView.documentView layoutSubtreeIfNeeded];
    CGFloat contentHeight = ceil(self.scrollView.documentView.fittingSize.height);
    self.scrollHeightConstraint.constant = MAX(1.0, MIN(contentHeight, 400.0));
    [self.scrollView.documentView scrollPoint:NSZeroPoint];
    [self.view layoutSubtreeIfNeeded];
    self.preferredContentSize = NSMakeSize(kPopoverWidth, ceil(self.view.fittingSize.height));
}

- (NSStackView *)makeSectionContainer {
    NSStackView *sec = [[NSStackView alloc] init];
    sec.orientation = NSUserInterfaceLayoutOrientationVertical;
    sec.alignment = NSLayoutAttributeLeading;
    sec.spacing = 5.0;
    return sec;
}

- (void)addAntigravitySection:(UsageSnapshot *)snapshot {
    NSStackView *section = [self makeSectionContainer];
    [section addArrangedSubview:[self makeSectionHeader:@"ANTIGRAVITY"
                                             rightTitle:[NSString stringWithFormat:@"Today %@", [TokenFormatting compactCount:snapshot.totalAntigravityTokensToday]]]];

    if (snapshot.antigravityError.length > 0) {
        NSTextField *err = makeLabel([NSString stringWithFormat:@"Quota error: %@", snapshot.antigravityError],
                                     monoFont(10.0, NSFontWeightRegular),
                                     NSColor.systemRedColor);
        [section addArrangedSubview:err];
    } else if (snapshot.antigravityQuotas.count == 0) {
        NSTextField *loading = makeLabel(@"Fetching limits…", monoFont(10.0, NSFontWeightRegular), NSColor.secondaryLabelColor);
        [section addArrangedSubview:loading];
    } else {
        NSDate *now = [NSDate date];
        for (QuotaGroup *group in snapshot.antigravityQuotas) {
            NSStackView *groupStack = [[NSStackView alloc] init];
            groupStack.orientation = NSUserInterfaceLayoutOrientationVertical;
            groupStack.alignment = NSLayoutAttributeLeading;
            groupStack.spacing = 7.0;

            for (NSUInteger idx = 0; idx < group.buckets.count; idx++) {
                QuotaBucket *b = group.buckets[idx];
                if (idx > 0) {
                    NSView *sep = makeHairline();
                    [groupStack addArrangedSubview:sep];
                    [sep.widthAnchor constraintEqualToAnchor:groupStack.widthAnchor].active = YES;
                }

                NSStackView *row = [[NSStackView alloc] init];
                row.orientation = NSUserInterfaceLayoutOrientationVertical;
                row.alignment = NSLayoutAttributeLeading;
                row.spacing = 4.0;

                NSStackView *top = [[NSStackView alloc] init];
                top.orientation = NSUserInterfaceLayoutOrientationHorizontal;
                top.alignment = NSLayoutAttributeCenterY;
                top.spacing = 5.0;
                NSString *title = [b.window isEqualToString:@"5h"] ? @"5H WINDOW" : @"WEEKLY";
                NSTextField *nameLbl = makeTrackedLabel(title, monoFont(9.5, NSFontWeightSemibold), NSColor.secondaryLabelColor, 0.6);

                NSColor *tint = tokenBarGreen();
                if (b.remainingFraction <= 0.2) tint = NSColor.systemRedColor;
                else if (b.remainingFraction <= 0.5) tint = NSColor.systemOrangeColor;

                NSTextField *pctLbl = makeLabel([NSString stringWithFormat:@"%ld%%", (long)b.remainingPercent],
                                                monoFont(11.0, NSFontWeightSemibold),
                                                tint);
                NSTextField *resetLbl = makeLabel([NSString stringWithFormat:@"↺ %@", [TokenFormatting countdownUntil:b.resetTime from:now]],
                                                  monoFont(9.5, NSFontWeightRegular),
                                                  NSColor.tertiaryLabelColor);

                NSView *sp = [[NSView alloc] init];
                [sp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
                [top addArrangedSubview:nameLbl];
                [top addArrangedSubview:sp];
                [top addArrangedSubview:pctLbl];
                [top addArrangedSubview:resetLbl];

                QuotaProgressBar *bar = [[QuotaProgressBar alloc] init];
                bar.fraction = b.remainingFraction;
                bar.barColor = tint;
                bar.translatesAutoresizingMaskIntoConstraints = NO;
                [bar.heightAnchor constraintEqualToConstant:5.5].active = YES;

                [row addArrangedSubview:top];
                [row addArrangedSubview:bar];
                [top.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;
                [bar.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;

                [groupStack addArrangedSubview:row];
                [row.widthAnchor constraintEqualToAnchor:groupStack.widthAnchor].active = YES;
            }

            NSView *card = makeCardBox(groupStack);
            [section addArrangedSubview:card];
            [card.widthAnchor constraintEqualToAnchor:section.widthAnchor].active = YES;
        }
    }

    NSString *agyEmpty = snapshot.lastLocalRefresh ? @"No Antigravity usage recorded today" : @"Scanning local conversations…";
    [self addModelRows:snapshot.antigravityModels
             emptyText:agyEmpty
              showCost:NO
              dotColor:NSColor.systemIndigoColor
               toStack:section];

    [self.contentStack addArrangedSubview:section];
    [section.widthAnchor constraintEqualToAnchor:self.contentStack.widthAnchor].active = YES;
    for (NSView *sub in section.arrangedSubviews) {
        if ([sub isKindOfClass:[NSStackView class]]) {
            [sub.widthAnchor constraintEqualToAnchor:section.widthAnchor].active = YES;
        }
    }
}

- (void)addOpenCodeSection:(UsageSnapshot *)snapshot {
    NSStackView *section = [self makeSectionContainer];
    if (snapshot.opencodeModels.count == 0 && snapshot.opencodeError.length == 0) {
        NSString *rightText = snapshot.lastLocalRefresh ? @"No usage today" : @"Scanning…";
        [section addArrangedSubview:[self makeSectionHeader:@"OPENCODE" rightTitle:rightText]];
    } else {
        [section addArrangedSubview:[self makeSectionHeader:@"OPENCODE"
                                                 rightTitle:[NSString stringWithFormat:@"Today %@", [TokenFormatting compactCount:snapshot.totalOpenCodeTokensToday]]]];

        if (snapshot.opencodeError.length > 0) {
            NSTextField *err = makeLabel([NSString stringWithFormat:@"DB error: %@", snapshot.opencodeError],
                                         monoFont(10.0, NSFontWeightRegular),
                                         NSColor.systemRedColor);
            [section addArrangedSubview:err];
        }

        if (snapshot.opencodeModels.count > 0) {
            [self addModelRows:snapshot.opencodeModels
                     emptyText:@""
                      showCost:YES
                      dotColor:NSColor.systemTealColor
                       toStack:section];
        }
    }

    [self.contentStack addArrangedSubview:section];
    [section.widthAnchor constraintEqualToAnchor:self.contentStack.widthAnchor].active = YES;
    for (NSView *sub in section.arrangedSubviews) {
        if ([sub isKindOfClass:[NSStackView class]]) {
            [sub.widthAnchor constraintEqualToAnchor:section.widthAnchor].active = YES;
        }
    }
}

- (NSView *)makeSectionHeader:(NSString *)title rightTitle:(NSString *)rightTitle {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    NSTextField *left = makeTrackedLabel(title, monoFont(9.5, NSFontWeightSemibold), NSColor.secondaryLabelColor, 0.8);
    NSTextField *right = makeLabel(rightTitle, monoFont(9.5, NSFontWeightMedium), NSColor.tertiaryLabelColor);
    NSView *sp = [[NSView alloc] init];
    [sp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [row addArrangedSubview:left];
    [row addArrangedSubview:sp];
    [row addArrangedSubview:right];
    return row;
}

- (void)addModelRows:(NSArray<ModelTokenUsage *> *)models
           emptyText:(NSString *)emptyText
            showCost:(BOOL)showCost
            dotColor:(NSColor *)dotColor
             toStack:(NSStackView *)targetStack {
    if (models.count == 0) {
        NSTextField *empty = makeLabel(emptyText, monoFont(10.0, NSFontWeightRegular), NSColor.secondaryLabelColor);
        [targetStack addArrangedSubview:empty];
        return;
    }

    for (ModelTokenUsage *m in models) {
        NSStackView *vstack = [[NSStackView alloc] init];
        vstack.orientation = NSUserInterfaceLayoutOrientationVertical;
        vstack.alignment = NSLayoutAttributeLeading;
        vstack.spacing = 6.0;

        // Top row: provider dot + model ID + optional cost + total
        NSStackView *top = [[NSStackView alloc] init];
        top.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        top.alignment = NSLayoutAttributeCenterY;
        top.spacing = 5.0;

        NSTextField *dot = makeLabel(@"●", [NSFont systemFontOfSize:7.0], dotColor);
        NSTextField *modelLbl = makeLabel(m.modelId, monoFont(10.5, NSFontWeightSemibold), NSColor.labelColor);
        NSView *sp = [[NSView alloc] init];
        [sp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

        [top addArrangedSubview:dot];
        [top addArrangedSubview:modelLbl];
        [top addArrangedSubview:sp];
        if (showCost) {
            NSTextField *costLbl = makeLabel([NSString stringWithFormat:@"$%.2f", m.costUSD],
                                             monoFont(9.5, NSFontWeightRegular),
                                             NSColor.tertiaryLabelColor);
            [top addArrangedSubview:costLbl];
        }
        NSTextField *totLbl = makeLabel([TokenFormatting compactCount:m.totalTokens],
                                        monoFont(11.0, NSFontWeightSemibold),
                                        NSColor.labelColor);
        [top addArrangedSubview:totLbl];

        // Bottom row: aligned micro-stat grid (IN | OUT | THINK | CACHE)
        NSStackView *grid = [[NSStackView alloc] init];
        grid.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        grid.distribution = NSStackViewDistributionFillEqually;
        grid.alignment = NSLayoutAttributeTop;
        grid.spacing = 6.0;

        NSInteger hitPct = (NSInteger)llround(m.cacheHitRatio * 100.0);
        NSString *cacheVal = m.cacheReadTokens > 0
            ? [NSString stringWithFormat:@"%@ %ld%%", [TokenFormatting compactCount:m.cacheReadTokens], (long)hitPct]
            : @"0 (0%)";

        [grid addArrangedSubview:makeStatCell(@"IN", [TokenFormatting compactCount:m.inputTokens])];
        [grid addArrangedSubview:makeStatCell(@"OUT", [TokenFormatting compactCount:m.outputTokens])];
        if (m.thinkingTokens > 0) {
            [grid addArrangedSubview:makeStatCell(@"THINK", [TokenFormatting compactCount:m.thinkingTokens])];
        }
        [grid addArrangedSubview:makeStatCell(@"CACHE", cacheVal)];

        NSView *sep = makeHairline();
        [vstack addArrangedSubview:top];
        [vstack addArrangedSubview:sep];
        [vstack addArrangedSubview:grid];
        [top.widthAnchor constraintEqualToAnchor:vstack.widthAnchor].active = YES;
        [sep.widthAnchor constraintEqualToAnchor:vstack.widthAnchor].active = YES;
        [grid.widthAnchor constraintEqualToAnchor:vstack.widthAnchor].active = YES;

        NSView *card = makeCardBox(vstack);
        [targetStack addArrangedSubview:card];
        [card.widthAnchor constraintEqualToAnchor:targetStack.widthAnchor].active = YES;
    }
}

- (void)handleRefresh:(id)sender {
    if (self.onRefreshRequested) self.onRefreshRequested();
}

- (void)handleStyleChange:(id)sender {
    MenuBarLabelStyle style = (MenuBarLabelStyle)self.stylePopup.indexOfSelectedItem;
    if (self.onLabelStyleChanged) self.onLabelStyleChanged(style);
}

- (void)handleQuit:(id)sender {
    if (self.onQuitRequested) self.onQuitRequested();
}

@end
