#import "Models.h"
#import <math.h>

@implementation QuotaBucket
- (NSInteger)remainingPercent {
    return (NSInteger)llround(self.remainingFraction * 100.0);
}
@end

@implementation QuotaGroup
@end

@implementation ModelTokenUsage
- (NSInteger)totalInputTokens {
    return self.inputTokens + self.cacheReadTokens;
}

- (NSInteger)totalTokens {
    return self.totalInputTokens + self.outputTokens;
}

- (double)cacheHitRatio {
    NSInteger totalIn = self.totalInputTokens;
    if (totalIn <= 0) return 0.0;
    return (double)self.cacheReadTokens / (double)totalIn;
}
@end

@implementation UsageSnapshot
- (instancetype)init {
    self = [super init];
    if (self) {
        _antigravityQuotas = @[];
        _antigravityModels = @[];
        _opencodeModels = @[];
    }
    return self;
}

- (NSInteger)totalAntigravityTokensToday {
    NSInteger sum = 0;
    for (ModelTokenUsage *m in self.antigravityModels) {
        sum += m.totalTokens;
    }
    return sum;
}

- (NSInteger)totalOpenCodeTokensToday {
    NSInteger sum = 0;
    for (ModelTokenUsage *m in self.opencodeModels) {
        sum += m.totalTokens;
    }
    return sum;
}

- (NSInteger)totalTokensToday {
    return self.totalAntigravityTokensToday + self.totalOpenCodeTokensToday;
}

- (nullable QuotaBucket *)primaryFiveHourBucket {
    for (QuotaGroup *group in self.antigravityQuotas) {
        for (QuotaBucket *bucket in group.buckets) {
            if ([bucket.window isEqualToString:@"5h"]) {
                return bucket;
            }
        }
    }
    return nil;
}
@end

@implementation TokenFormatting
+ (NSString *)compactCount:(NSInteger)count {
    if (count >= 1000000) {
        return [NSString stringWithFormat:@"%.1fM", (double)count / 1000000.0];
    } else if (count >= 1000) {
        return [NSString stringWithFormat:@"%.1fK", (double)count / 1000.0];
    }
    return [NSString stringWithFormat:@"%ld", (long)count];
}

+ (NSString *)countdownUntil:(nullable NSDate *)date from:(NSDate *)now {
    if (!date) return @"—";
    NSInteger seconds = MAX(0, (NSInteger)[date timeIntervalSinceDate:now]);
    if (seconds == 0) return @"now";
    NSInteger days = seconds / 86400;
    NSInteger hours = (seconds % 86400) / 3600;
    NSInteger minutes = (seconds % 3600) / 60;
    if (days > 0) {
        return [NSString stringWithFormat:@"%ldd %ldh", (long)days, (long)hours];
    } else if (hours > 0) {
        return [NSString stringWithFormat:@"%ldh %ldm", (long)hours, (long)minutes];
    }
    return [NSString stringWithFormat:@"%ldm", (long)minutes];
}

+ (NSDate *)startOfToday {
    return [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];
}
@end
