#import "PopoverViewController.h"

@interface QuotaProgressBar : NSView
@property (nonatomic, assign) double fraction;
@property (nonatomic, strong) NSColor *barColor;
@end

@implementation QuotaProgressBar
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect bounds = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:3 yRadius:3];
    [[NSColor quaternaryLabelColor] setFill];
    [bg fill];

    double clamped = MAX(0.0, MIN(1.0, self.fraction));
    if (clamped > 0) {
        NSRect fillRect = NSMakeRect(0, 0, bounds.size.width * clamped, bounds.size.height);
        NSBezierPath *fg = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:3 yRadius:3];
        [(self.barColor ?: [NSColor systemGreenColor]) setFill];
        [fg fill];
    }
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

static NSTextField *makeLabel(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *tf = [NSTextField labelWithString:text];
    tf.font = font;
    tf.textColor = color;
    tf.lineBreakMode = NSLineBreakByTruncatingMiddle;
    return tf;
}

static NSView *makeCardBox(NSView *inner) {
    NSView *box = [[NSView alloc] init];
    box.wantsLayer = YES;
    box.layer.cornerRadius = 8;
    box.layer.backgroundColor = [NSColor.quaternaryLabelColor colorWithAlphaComponent:0.12].CGColor;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8],
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:10],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10],
    ]];
    return box;
}

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 380, 260)];
    root.material = NSVisualEffectMaterialPopover;
    root.state = NSVisualEffectStateActive;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    self.view = root;

    NSStackView *outer = [[NSStackView alloc] init];
    outer.orientation = NSUserInterfaceLayoutOrientationVertical;
    outer.alignment = NSLayoutAttributeLeading;
    outer.spacing = 10;
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:outer];

    [NSLayoutConstraint activateConstraints:@[
        [outer.topAnchor constraintEqualToAnchor:root.topAnchor constant:14],
        [outer.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-14],
        [outer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
        [outer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],
        [root.widthAnchor constraintEqualToConstant:380],
    ]];

    // Header
    NSStackView *header = [[NSStackView alloc] init];
    header.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    header.alignment = NSLayoutAttributeCenterY;
    header.spacing = 6;
    NSTextField *title = makeLabel(@"TokenBar", [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSColor.labelColor);
    self.updatedLabel = makeLabel(@"", [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
    self.refreshButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"]
                                            target:self
                                            action:@selector(handleRefresh:)];
    self.refreshButton.bezelStyle = NSBezelStyleInline;
    self.refreshButton.bordered = NO;

    NSView *spacer = [[NSView alloc] init];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [header addArrangedSubview:title];
    [header addArrangedSubview:spacer];
    [header addArrangedSubview:self.updatedLabel];
    [header addArrangedSubview:self.refreshButton];
    [outer addArrangedSubview:header];
    [header.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    NSBox *topDiv = [[NSBox alloc] init];
    topDiv.boxType = NSBoxSeparator;
    [outer addArrangedSubview:topDiv];
    [topDiv.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    // Scrollable content
    FlippedClipDocumentView *docView = [[FlippedClipDocumentView alloc] init];
    docView.translatesAutoresizingMaskIntoConstraints = NO;

    self.contentStack = [[NSStackView alloc] init];
    self.contentStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.contentStack.alignment = NSLayoutAttributeLeading;
    self.contentStack.spacing = 10;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    [docView addSubview:self.contentStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.topAnchor constraintEqualToAnchor:docView.topAnchor],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:docView.leadingAnchor],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:docView.trailingAnchor],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:docView.bottomAnchor],
    ]];

    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = docView;
    self.scrollView = scroll;
    [outer addArrangedSubview:scroll];

    self.scrollHeightConstraint = [scroll.heightAnchor constraintEqualToConstant:200];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToAnchor:outer.widthAnchor],
        self.scrollHeightConstraint,
        [docView.widthAnchor constraintEqualToConstant:352.0],
    ]];

    NSBox *botDiv = [[NSBox alloc] init];
    botDiv.boxType = NSBoxSeparator;
    [outer addArrangedSubview:botDiv];
    [botDiv.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    // Combined total row
    NSStackView *totalRow = [[NSStackView alloc] init];
    totalRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    NSTextField *combTitle = makeLabel(@"Combined Today", [NSFont systemFontOfSize:11 weight:NSFontWeightMedium], NSColor.secondaryLabelColor);
    self.combinedLabel = makeLabel(@"0 tokens", [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold], NSColor.labelColor);
    NSView *totSpacer = [[NSView alloc] init];
    [totSpacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [totalRow addArrangedSubview:combTitle];
    [totalRow addArrangedSubview:totSpacer];
    [totalRow addArrangedSubview:self.combinedLabel];
    [outer addArrangedSubview:totalRow];
    [totalRow.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;

    // Footer controls
    NSStackView *footer = [[NSStackView alloc] init];
    footer.orientation = NSUserInterfaceLayoutOrientationHorizontal;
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
    [footer addArrangedSubview:self.stylePopup];
    [footer addArrangedSubview:footSpacer];
    [footer addArrangedSubview:quitBtn];
    [outer addArrangedSubview:footer];
    [footer.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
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

    [self.contentStack layoutSubtreeIfNeeded];
    CGFloat contentHeight = self.contentStack.fittingSize.height;
    self.scrollHeightConstraint.constant = MAX(60.0, MIN(contentHeight, 440.0));
    [self.scrollView.documentView scrollPoint:NSZeroPoint];
    [self.view layoutSubtreeIfNeeded];
    self.preferredContentSize = NSMakeSize(380.0, self.view.fittingSize.height);
}

- (void)addAntigravitySection:(UsageSnapshot *)snapshot {
    [self addSectionHeader:@"Antigravity"
                rightTitle:[NSString stringWithFormat:@"Today: %@", [TokenFormatting compactCount:snapshot.totalAntigravityTokensToday]]];

    if (snapshot.antigravityError.length > 0) {
        NSTextField *err = makeLabel([NSString stringWithFormat:@"Quota error: %@", snapshot.antigravityError],
                                     [NSFont systemFontOfSize:11],
                                     NSColor.systemRedColor);
        [self.contentStack addArrangedSubview:err];
    } else if (snapshot.antigravityQuotas.count == 0) {
        NSTextField *loading = makeLabel(@"Fetching limits…", [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
        [self.contentStack addArrangedSubview:loading];
    } else {
        NSDate *now = [NSDate date];
        for (QuotaGroup *group in snapshot.antigravityQuotas) {
            NSStackView *groupStack = [[NSStackView alloc] init];
            groupStack.orientation = NSUserInterfaceLayoutOrientationVertical;
            groupStack.alignment = NSLayoutAttributeLeading;
            groupStack.spacing = 8;

            for (QuotaBucket *b in group.buckets) {
                NSStackView *row = [[NSStackView alloc] init];
                row.orientation = NSUserInterfaceLayoutOrientationVertical;
                row.alignment = NSLayoutAttributeLeading;
                row.spacing = 4;

                NSStackView *top = [[NSStackView alloc] init];
                top.orientation = NSUserInterfaceLayoutOrientationHorizontal;
                NSString *title = [b.window isEqualToString:@"5h"] ? @"5-Hour Limit" : @"Weekly Limit";
                NSTextField *nameLbl = makeLabel(title, [NSFont systemFontOfSize:11 weight:NSFontWeightMedium], NSColor.labelColor);

                NSColor *tint = NSColor.systemGreenColor;
                if (b.remainingFraction <= 0.2) tint = NSColor.systemRedColor;
                else if (b.remainingFraction <= 0.5) tint = NSColor.systemOrangeColor;

                NSTextField *pctLbl = makeLabel([NSString stringWithFormat:@"%ld%% left", (long)b.remainingPercent],
                                                [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold],
                                                tint);
                NSTextField *resetLbl = makeLabel([NSString stringWithFormat:@"· resets %@", [TokenFormatting countdownUntil:b.resetTime from:now]],
                                                  [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular],
                                                  NSColor.secondaryLabelColor);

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
                [bar.heightAnchor constraintEqualToConstant:6].active = YES;

                [row addArrangedSubview:top];
                [row addArrangedSubview:bar];
                [top.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;
                [bar.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;

                [groupStack addArrangedSubview:row];
                [row.widthAnchor constraintEqualToAnchor:groupStack.widthAnchor].active = YES;
            }

            NSView *card = makeCardBox(groupStack);
            [self.contentStack addArrangedSubview:card];
            [card.widthAnchor constraintEqualToAnchor:self.contentStack.widthAnchor].active = YES;
        }
    }

    NSString *agyEmpty = snapshot.lastLocalRefresh ? @"No Antigravity usage recorded today" : @"Scanning local conversations…";
    [self addModelRows:snapshot.antigravityModels
             emptyText:agyEmpty
              showCost:NO];
}

- (void)addOpenCodeSection:(UsageSnapshot *)snapshot {
    [self addSectionHeader:@"OpenCode"
                rightTitle:[NSString stringWithFormat:@"Today: %@", [TokenFormatting compactCount:snapshot.totalOpenCodeTokensToday]]];

    if (snapshot.opencodeError.length > 0) {
        NSTextField *err = makeLabel([NSString stringWithFormat:@"DB error: %@", snapshot.opencodeError],
                                     [NSFont systemFontOfSize:11],
                                     NSColor.systemRedColor);
        [self.contentStack addArrangedSubview:err];
    }

    NSString *ocEmpty = snapshot.lastLocalRefresh ? @"No OpenCode usage recorded today" : @"Scanning OpenCode DB…";
    [self addModelRows:snapshot.opencodeModels
             emptyText:ocEmpty
              showCost:YES];
}

- (void)addSectionHeader:(NSString *)title rightTitle:(NSString *)rightTitle {
    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    NSTextField *left = makeLabel(title, [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSColor.labelColor);
    NSTextField *right = makeLabel(rightTitle, [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
    NSView *sp = [[NSView alloc] init];
    [sp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [row addArrangedSubview:left];
    [row addArrangedSubview:sp];
    [row addArrangedSubview:right];
    [self.contentStack addArrangedSubview:row];
    [row.widthAnchor constraintEqualToAnchor:self.contentStack.widthAnchor].active = YES;
}

- (void)addModelRows:(NSArray<ModelTokenUsage *> *)models emptyText:(NSString *)emptyText showCost:(BOOL)showCost {
    if (models.count == 0) {
        NSTextField *empty = makeLabel(emptyText, [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
        [self.contentStack addArrangedSubview:empty];
        return;
    }

    for (ModelTokenUsage *m in models) {
        NSStackView *vstack = [[NSStackView alloc] init];
        vstack.orientation = NSUserInterfaceLayoutOrientationVertical;
        vstack.alignment = NSLayoutAttributeLeading;
        vstack.spacing = 3;

        NSStackView *top = [[NSStackView alloc] init];
        top.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        NSTextField *modelLbl = makeLabel(m.modelId, [NSFont systemFontOfSize:11 weight:NSFontWeightMedium], NSColor.labelColor);
        NSView *sp = [[NSView alloc] init];
        [sp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [top addArrangedSubview:modelLbl];
        [top addArrangedSubview:sp];
        if (showCost) {
            NSTextField *costLbl = makeLabel([NSString stringWithFormat:@"$%.2f", m.costUSD],
                                             [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular],
                                             NSColor.secondaryLabelColor);
            [top addArrangedSubview:costLbl];
        }
        NSTextField *totLbl = makeLabel([TokenFormatting compactCount:m.totalTokens],
                                        [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold],
                                        NSColor.labelColor);
        [top addArrangedSubview:totLbl];

        NSStackView *sub = [[NSStackView alloc] init];
        sub.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        sub.spacing = 6;
        NSInteger hitPct = (NSInteger)llround(m.cacheHitRatio * 100.0);
        NSString *inStr = m.cacheReadTokens > 0
            ? [NSString stringWithFormat:@"In: %@ · Cache: %@ (%ld%% hit)",
               [TokenFormatting compactCount:m.inputTokens],
               [TokenFormatting compactCount:m.cacheReadTokens],
               (long)hitPct]
            : [NSString stringWithFormat:@"In: %@ (0%% hit)", [TokenFormatting compactCount:m.inputTokens]];
        NSString *outStr = m.thinkingTokens > 0
            ? [NSString stringWithFormat:@"Out: %@ (think %@)", [TokenFormatting compactCount:m.outputTokens], [TokenFormatting compactCount:m.thinkingTokens]]
            : [NSString stringWithFormat:@"Out: %@", [TokenFormatting compactCount:m.outputTokens]];

        NSTextField *inLbl = makeLabel(inStr, [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
        NSTextField *outLbl = makeLabel(outStr, [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
        NSView *subSp = [[NSView alloc] init];
        [subSp setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [sub addArrangedSubview:inLbl];
        [sub addArrangedSubview:subSp];
        [sub addArrangedSubview:outLbl];

        [vstack addArrangedSubview:top];
        [vstack addArrangedSubview:sub];
        [top.widthAnchor constraintEqualToAnchor:vstack.widthAnchor].active = YES;
        [sub.widthAnchor constraintEqualToAnchor:vstack.widthAnchor].active = YES;

        NSView *card = makeCardBox(vstack);
        [self.contentStack addArrangedSubview:card];
        [card.widthAnchor constraintEqualToAnchor:self.contentStack.widthAnchor].active = YES;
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
