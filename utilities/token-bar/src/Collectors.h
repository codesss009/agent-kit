#import <Foundation/Foundation.h>
#import "Models.h"

NS_ASSUME_NONNULL_BEGIN

@interface ParsedGenMetadata : NSObject
@property (nonatomic, copy) NSString *model;
@property (nonatomic, assign) NSInteger inputTokens;
@property (nonatomic, assign) NSInteger cacheReadTokens;
@property (nonatomic, assign) NSInteger outputTokens;
@property (nonatomic, assign) NSInteger thinkingTokens;
@property (nonatomic, copy, nullable) NSString *responseID;
@end

@interface AntigravityCollector : NSObject
+ (nullable NSString *)resolveAgyExecutable;
+ (void)fetchQuotaWithCompletion:(void (^)(NSArray<QuotaGroup *> * _Nullable groups, NSError * _Nullable error))completion;
+ (nullable NSArray<QuotaGroup *> *)parseQuotaJSON:(NSData *)data error:(NSError **)error;
+ (NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay;
+ (NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay directories:(NSArray<NSURL *> *)directories;
+ (nullable ParsedGenMetadata *)parseGenMetadataBlob:(NSData *)data;
@end

@interface OpenCodeCollector : NSObject
+ (NSString *)defaultDatabasePath;
+ (nullable NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay error:(NSError **)error;
+ (nullable NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay
                                                         databasePath:(NSString *)databasePath
                                                                error:(NSError **)error;
+ (NSArray<ModelTokenUsage *> *)aggregateMessages:(NSArray<NSData *> *)payloads;
@end

NS_ASSUME_NONNULL_END
