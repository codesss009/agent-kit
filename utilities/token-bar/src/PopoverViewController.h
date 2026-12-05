#import <Cocoa/Cocoa.h>
#import "Models.h"

NS_ASSUME_NONNULL_BEGIN

@interface PopoverViewController : NSViewController
@property (nonatomic, copy, nullable) void (^onRefreshRequested)(void);
@property (nonatomic, copy, nullable) void (^onLabelStyleChanged)(MenuBarLabelStyle style);
@property (nonatomic, copy, nullable) void (^onQuitRequested)(void);

- (void)updateWithSnapshot:(UsageSnapshot *)snapshot
                labelStyle:(MenuBarLabelStyle)labelStyle
              isRefreshing:(BOOL)isRefreshing;
@end

NS_ASSUME_NONNULL_END
