#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, UsageSource) {
    UsageSourceAntigravity = 0,
    UsageSourceOpenCode = 1,
};

typedef NS_ENUM(NSInteger, MenuBarLabelStyle) {
    MenuBarLabelStyleQuotaAndTokens = 0,
    MenuBarLabelStyleTokensOnly = 1,
    MenuBarLabelStyleQuotaOnly = 2,
};

@interface QuotaBucket : NSObject
@property (nonatomic, copy) NSString *bucketId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *window;
@property (nonatomic, assign) double remainingFraction;
@property (nonatomic, strong, nullable) NSDate *resetTime;
@property (nonatomic, readonly) NSInteger remainingPercent;
@end

@interface QuotaGroup : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *groupDescription;
@property (nonatomic, copy) NSArray<QuotaBucket *> *buckets;
@end

@interface ModelTokenUsage : NSObject
@property (nonatomic, assign) UsageSource source;
@property (nonatomic, copy) NSString *modelId;
@property (nonatomic, assign) NSInteger inputTokens;
@property (nonatomic, assign) NSInteger cacheReadTokens;
@property (nonatomic, assign) NSInteger outputTokens;
@property (nonatomic, assign) NSInteger thinkingTokens;
@property (nonatomic, assign) double costUSD;
@property (nonatomic, assign) NSInteger steps;
@property (nonatomic, readonly) NSInteger totalInputTokens;
@property (nonatomic, readonly) NSInteger totalTokens;
@property (nonatomic, readonly) double cacheHitRatio;
@end

@interface UsageSnapshot : NSObject
@property (nonatomic, copy) NSArray<QuotaGroup *> *antigravityQuotas;
@property (nonatomic, copy) NSArray<ModelTokenUsage *> *antigravityModels;
@property (nonatomic, copy) NSArray<ModelTokenUsage *> *opencodeModels;
@property (nonatomic, strong, nullable) NSDate *lastLocalRefresh;
@property (nonatomic, strong, nullable) NSDate *lastQuotaRefresh;
@property (nonatomic, copy, nullable) NSString *antigravityError;
@property (nonatomic, copy, nullable) NSString *opencodeError;

@property (nonatomic, readonly) NSInteger totalAntigravityTokensToday;
@property (nonatomic, readonly) NSInteger totalOpenCodeTokensToday;
@property (nonatomic, readonly) NSInteger totalTokensToday;
@property (nonatomic, readonly, nullable) QuotaBucket *primaryFiveHourBucket;
@end

@interface TokenFormatting : NSObject
+ (NSString *)compactCount:(NSInteger)count;
+ (NSString *)countdownUntil:(nullable NSDate *)date from:(NSDate *)now;
+ (NSDate *)startOfToday;
@end

NS_ASSUME_NONNULL_END
