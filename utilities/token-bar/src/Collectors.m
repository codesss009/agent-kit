#import "Collectors.h"
#import "ProtobufWire.h"
#import <sqlite3.h>

@implementation ParsedGenMetadata
@end

@interface CachedDBUsage : NSObject
@property (nonatomic, strong) NSDate *startOfDay;
@property (nonatomic, strong, nullable) NSDate *dbMtime;
@property (nonatomic, assign) unsigned long long dbSize;
@property (nonatomic, strong, nullable) NSDate *walMtime;
@property (nonatomic, assign) unsigned long long walSize;
@property (nonatomic, copy) NSDictionary<NSString *, ModelTokenUsage *> *models;
@end

@implementation CachedDBUsage
@end

static NSArray<ModelTokenUsage *> *sortModelsByTotalTokens(NSArray<ModelTokenUsage *> *models) {
    return [models sortedArrayUsingComparator:^NSComparisonResult(ModelTokenUsage *a, ModelTokenUsage *b) {
        if (a.totalTokens > b.totalTokens) return NSOrderedAscending;
        if (a.totalTokens < b.totalTokens) return NSOrderedDescending;
        return NSOrderedSame;
    }];
}

static NSString *immutableSQLiteURI(NSString *path) {
    NSURL *fileURL = [NSURL fileURLWithPath:path];
    NSURLComponents *comps = [NSURLComponents componentsWithURL:fileURL resolvingAgainstBaseURL:NO];
    comps.queryItems = @[[NSURLQueryItem queryItemWithName:@"immutable" value:@"1"]];
    return comps.string ?: path;
}

static BOOL openReadOnlySQLite(NSString *path, BOOL forceImmutable, sqlite3 **outDB, NSError **error) {
    sqlite3 *db = NULL;
    BOOL walExists = [[NSFileManager defaultManager] fileExistsAtPath:[path stringByAppendingString:@"-wal"]];
    BOOL useImmutable = forceImmutable || !walExists;

    int flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX;
    const char *target = path.fileSystemRepresentation;
    NSString *uriString = nil;
    if (useImmutable) {
        flags |= SQLITE_OPEN_URI;
        uriString = immutableSQLiteURI(path);
        target = uriString.UTF8String;
    }

    int rc = sqlite3_open_v2(target, &db, flags, NULL);
    if (rc != SQLITE_OK || !db) {
        NSString *msg = db ? [NSString stringWithUTF8String:sqlite3_errmsg(db)] : [NSString stringWithFormat:@"code %d", rc];
        if (db) sqlite3_close(db);
        if (error) {
            *error = [NSError errorWithDomain:@"TokenBarSQLite"
                                         code:rc
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to open %@: %@", path, msg]}];
        }
        return NO;
    }
    sqlite3_busy_timeout(db, 1000);
    *outDB = db;
    return YES;
}

@implementation AntigravityCollector

+ (NSArray<NSURL *> *)defaultConversationDirectories {
    NSURL *home = [NSURL fileURLWithPath:NSHomeDirectory()];
    return @[
        [home URLByAppendingPathComponent:@".gemini/antigravity-cli/conversations"],
        [home URLByAppendingPathComponent:@".gemini/antigravity/conversations"],
    ];
}

+ (nullable NSString *)resolveAgyExecutable {
    NSString *home = NSHomeDirectory();
    NSArray<NSString *> *candidates = @[
        [home stringByAppendingPathComponent:@".local/bin/agy"],
        @"/opt/homebrew/bin/agy",
        @"/usr/local/bin/agy",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

+ (void)fetchQuotaWithCompletion:(void (^)(NSArray<QuotaGroup *> * _Nullable, NSError * _Nullable))completion {
    NSString *agyPath = [self resolveAgyExecutable];
    if (!agyPath) {
        NSError *err = [NSError errorWithDomain:@"AntigravityCollector"
                                           code:1
                                       userInfo:@{NSLocalizedDescriptionKey: @"agy CLI not found"}];
        completion(nil, err);
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:agyPath];
        task.arguments = @[@"usage", @"--json"];

        NSPipe *stdoutPipe = [NSPipe pipe];
        NSPipe *stderrPipe = [NSPipe pipe];
        task.standardOutput = stdoutPipe;
        task.standardError = stderrPipe;

        NSError *launchErr = nil;
        if (![task launchAndReturnError:&launchErr]) {
            completion(nil, launchErr);
            return;
        }

        NSData *outData = [stdoutPipe.fileHandleForReading readDataToEndOfFile];
        NSData *errData = [stderrPipe.fileHandleForReading readDataToEndOfFile];
        [task waitUntilExit];

        if (task.terminationStatus != 0) {
            NSString *msg = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"agy usage failed";
            NSError *err = [NSError errorWithDomain:@"AntigravityCollector"
                                               code:task.terminationStatus
                                           userInfo:@{NSLocalizedDescriptionKey: [msg stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]}];
            completion(nil, err);
            return;
        }

        NSError *parseErr = nil;
        NSArray<QuotaGroup *> *groups = [self parseQuotaJSON:outData error:&parseErr];
        completion(groups, parseErr);
    });
}

+ (nullable NSArray<QuotaGroup *> *)parseQuotaJSON:(NSData *)data error:(NSError **)error {
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![root isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *command = root[@"command"];
    NSDictionary *cmdData = [command isKindOfClass:[NSDictionary class]] ? command[@"data"] : nil;
    NSArray *rawGroups = [cmdData isKindOfClass:[NSDictionary class]] ? cmdData[@"groups"] : nil;
    if (![rawGroups isKindOfClass:[NSArray class]]) {
        return @[];
    }

    static NSISO8601DateFormatter *isoFrac = nil;
    static NSISO8601DateFormatter *isoPlain = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        isoFrac = [[NSISO8601DateFormatter alloc] init];
        isoFrac.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
        isoPlain = [[NSISO8601DateFormatter alloc] init];
        isoPlain.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });

    NSMutableArray<QuotaGroup *> *groups = [NSMutableArray array];
    for (NSDictionary *g in rawGroups) {
        if (![g isKindOfClass:[NSDictionary class]]) continue;
        QuotaGroup *group = [[QuotaGroup alloc] init];
        group.name = [g[@"name"] isKindOfClass:[NSString class]] ? g[@"name"] : @"Quota";
        group.groupDescription = [g[@"description"] isKindOfClass:[NSString class]] ? g[@"description"] : @"";

        NSMutableArray<QuotaBucket *> *buckets = [NSMutableArray array];
        NSArray *rawBuckets = [g[@"buckets"] isKindOfClass:[NSArray class]] ? g[@"buckets"] : @[];
        for (NSDictionary *b in rawBuckets) {
            if (![b isKindOfClass:[NSDictionary class]]) continue;
            QuotaBucket *bucket = [[QuotaBucket alloc] init];
            bucket.bucketId = [b[@"id"] isKindOfClass:[NSString class]] ? b[@"id"] : @"";
            bucket.name = [b[@"name"] isKindOfClass:[NSString class]] ? b[@"name"] : @"";
            bucket.window = [b[@"window"] isKindOfClass:[NSString class]] ? b[@"window"] : @"";
            bucket.remainingFraction = [b[@"remaining_fraction"] respondsToSelector:@selector(doubleValue)]
                ? [b[@"remaining_fraction"] doubleValue]
                : 0.0;
            NSString *resetStr = [b[@"reset_time"] isKindOfClass:[NSString class]] ? b[@"reset_time"] : nil;
            if (resetStr) {
                bucket.resetTime = [isoFrac dateFromString:resetStr] ?: [isoPlain dateFromString:resetStr];
            }
            [buckets addObject:bucket];
        }
        group.buckets = buckets;
        [groups addObject:group];
    }
    return groups;
}

+ (NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay {
    return [self fetchDailyUsageForStartOfDay:startOfDay directories:[self defaultConversationDirectories]];
}

+ (NSMutableDictionary<NSString *, CachedDBUsage *> *)dbCache {
    static NSMutableDictionary<NSString *, CachedDBUsage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    return cache;
}

static void mergeModelUsage(NSMutableDictionary<NSString *, ModelTokenUsage *> *dest,
                            NSDictionary<NSString *, ModelTokenUsage *> *src) {
    for (NSString *model in src) {
        ModelTokenUsage *s = src[model];
        ModelTokenUsage *d = dest[model];
        if (!d) {
            d = [[ModelTokenUsage alloc] init];
            d.source = s.source;
            d.modelId = s.modelId;
            dest[model] = d;
        }
        d.inputTokens += s.inputTokens;
        d.cacheReadTokens += s.cacheReadTokens;
        d.outputTokens += s.outputTokens;
        d.thinkingTokens += s.thinkingTokens;
        d.costUSD += s.costUSD;
        d.steps += s.steps;
    }
}

static BOOL datesEqualOrBothNil(NSDate * _Nullable a, NSDate * _Nullable b) {
    if (!a && !b) return YES;
    if (!a || !b) return NO;
    return fabs([a timeIntervalSinceDate:b]) < 0.001;
}

+ (NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay directories:(NSArray<NSURL *> *)directories {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableDictionary<NSString *, ModelTokenUsage *> *aggregated = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, CachedDBUsage *> *cache = [self dbCache];

    for (NSURL *dir in directories) {
        NSArray<NSURL *> *files = [fm contentsOfDirectoryAtURL:dir
                                    includingPropertiesForKeys:@[NSURLContentModificationDateKey, NSURLFileSizeKey]
                                                       options:NSDirectoryEnumerationSkipsHiddenFiles
                                                         error:nil];
        for (NSURL *file in files) {
            if (![file.pathExtension isEqualToString:@"db"]) continue;
            NSDate *mtime = nil;
            NSNumber *sizeNum = nil;
            [file getResourceValue:&mtime forKey:NSURLContentModificationDateKey error:nil];
            [file getResourceValue:&sizeNum forKey:NSURLFileSizeKey error:nil];
            unsigned long long dbSize = sizeNum.unsignedLongLongValue;

            NSURL *walURL = [NSURL fileURLWithPath:[file.path stringByAppendingString:@"-wal"]];
            NSDate *walMtime = nil;
            NSNumber *walSizeNum = nil;
            [walURL getResourceValue:&walMtime forKey:NSURLContentModificationDateKey error:nil];
            [walURL getResourceValue:&walSizeNum forKey:NSURLFileSizeKey error:nil];
            unsigned long long walSize = walSizeNum.unsignedLongLongValue;

            NSDate *latestMtime = mtime;
            if (walMtime && (!latestMtime || [walMtime compare:latestMtime] == NSOrderedDescending)) {
                latestMtime = walMtime;
            }
            if (latestMtime && [latestMtime compare:startOfDay] == NSOrderedAscending) {
                continue;
            }

            CachedDBUsage *cached = nil;
            @synchronized(cache) {
                cached = cache[file.path];
            }
            if (cached &&
                datesEqualOrBothNil(cached.startOfDay, startOfDay) &&
                datesEqualOrBothNil(cached.dbMtime, mtime) &&
                cached.dbSize == dbSize &&
                datesEqualOrBothNil(cached.walMtime, walMtime) &&
                cached.walSize == walSize) {
                mergeModelUsage(aggregated, cached.models);
                continue;
            }

            NSMutableDictionary<NSString *, ModelTokenUsage *> *perDB = [NSMutableDictionary dictionary];
            [self parseConversationDBAtPath:file.path startOfDay:startOfDay into:perDB];
            mergeModelUsage(aggregated, perDB);

            CachedDBUsage *entry = [[CachedDBUsage alloc] init];
            entry.startOfDay = startOfDay;
            entry.dbMtime = mtime;
            entry.dbSize = dbSize;
            entry.walMtime = walMtime;
            entry.walSize = walSize;
            entry.models = perDB;
            @synchronized(cache) {
                cache[file.path] = entry;
            }
        }
    }

    return sortModelsByTotalTokens(aggregated.allValues);
}

+ (void)parseConversationDBAtPath:(NSString *)path
                       startOfDay:(NSDate *)startOfDay
                             into:(NSMutableDictionary<NSString *, ModelTokenUsage *> *)aggregated {
    if (![self parseConversationDBAtPath:path forceImmutable:NO startOfDay:startOfDay into:aggregated]) {
        [self parseConversationDBAtPath:path forceImmutable:YES startOfDay:startOfDay into:aggregated];
    }
}

+ (BOOL)parseConversationDBAtPath:(NSString *)path
                   forceImmutable:(BOOL)forceImmutable
                       startOfDay:(NSDate *)startOfDay
                             into:(NSMutableDictionary<NSString *, ModelTokenUsage *> *)aggregated {
    sqlite3 *db = NULL;
    NSError *openErr = nil;
    if (!openReadOnlySQLite(path, forceImmutable, &db, &openErr)) {
        NSLog(@"[TokenBar] failed to open %@: %@", path, openErr);
        return NO;
    }

    uint64_t startSeconds = (uint64_t)MAX(0, [startOfDay timeIntervalSince1970]);
    NSMutableDictionary<NSString *, NSNumber *> *responseTimestamps = [NSMutableDictionary dictionary];
    uint64_t minStepTimestamp = UINT64_MAX;

    static NSCharacterSet *invertedAllowedIDChars = nil;
    static dispatch_once_t idCharOnce;
    dispatch_once(&idCharOnce, ^{
        invertedAllowedIDChars = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"].invertedSet;
    });

    sqlite3_stmt *stepStmt = NULL;
    if (sqlite3_prepare_v2(db, "SELECT metadata FROM steps WHERE metadata IS NOT NULL", -1, &stepStmt, NULL) != SQLITE_OK) {
        sqlite3_close(db);
        return NO;
    }
    while (sqlite3_step(stepStmt) == SQLITE_ROW) {
        @autoreleasepool {
            const void *ptr = sqlite3_column_blob(stepStmt, 0);
            int len = sqlite3_column_bytes(stepStmt, 0);
            if (!ptr || len <= 0) continue;

            NSData *blob = [NSData dataWithBytesNoCopy:(void *)ptr length:(NSUInteger)len freeWhenDone:NO];
            NSArray<PBField *> *fields = [ProtobufWire parseData:blob];
            NSData *tsBytes = [ProtobufWire firstBytes:1 inFields:fields];
            if (!tsBytes) continue;
            NSNumber *tsSecNum = [ProtobufWire firstVarint:1 inFields:[ProtobufWire parseData:tsBytes]];
            if (!tsSecNum) continue;

            uint64_t tsSec = tsSecNum.unsignedLongLongValue;
            if (tsSec < minStepTimestamp) minStepTimestamp = tsSec;

            for (PBField *f in fields) {
                if (f.wireType == PBWireTypeBytes && f.bytesValue.length >= 16 && f.bytesValue.length <= 40) {
                    NSString *candidate = [[NSString alloc] initWithData:f.bytesValue encoding:NSASCIIStringEncoding];
                    if (!candidate || [candidate hasPrefix:@"call_"]) continue;
                    if ([candidate rangeOfCharacterFromSet:invertedAllowedIDChars].location == NSNotFound) {
                        NSNumber *existing = responseTimestamps[candidate];
                        if (!existing || tsSec < existing.unsignedLongLongValue) {
                            responseTimestamps[candidate] = @(tsSec);
                        }
                    }
                }
            }
        }
    }
    sqlite3_finalize(stepStmt);

    BOOL wholeConversationIsToday = (minStepTimestamp != UINT64_MAX && minStepTimestamp >= startSeconds);

    sqlite3_stmt *genStmt = NULL;
    if (sqlite3_prepare_v2(db, "SELECT data FROM gen_metadata WHERE data IS NOT NULL", -1, &genStmt, NULL) != SQLITE_OK) {
        sqlite3_close(db);
        return NO;
    }
    while (sqlite3_step(genStmt) == SQLITE_ROW) {
        @autoreleasepool {
            const void *ptr = sqlite3_column_blob(genStmt, 0);
            int len = sqlite3_column_bytes(genStmt, 0);
            if (!ptr || len <= 0) continue;

            NSData *blob = [NSData dataWithBytesNoCopy:(void *)ptr length:(NSUInteger)len freeWhenDone:NO];
            ParsedGenMetadata *parsed = [self parseGenMetadataBlob:blob];
            if (!parsed) continue;

            NSNumber *stepTS = parsed.responseID ? responseTimestamps[parsed.responseID] : nil;
            BOOL isToday = stepTS ? (stepTS.unsignedLongLongValue >= startSeconds) : wholeConversationIsToday;
            if (!isToday) continue;

            ModelTokenUsage *entry = aggregated[parsed.model];
            if (!entry) {
                entry = [[ModelTokenUsage alloc] init];
                entry.source = UsageSourceAntigravity;
                entry.modelId = parsed.model;
                aggregated[parsed.model] = entry;
            }
            entry.inputTokens += parsed.inputTokens;
            entry.cacheReadTokens += parsed.cacheReadTokens;
            entry.outputTokens += parsed.outputTokens;
            entry.thinkingTokens += parsed.thinkingTokens;
            entry.steps += 1;
        }
    }
    sqlite3_finalize(genStmt);
    sqlite3_close(db);
    return YES;
}

+ (nullable ParsedGenMetadata *)parseGenMetadataBlob:(NSData *)data {
    NSArray<PBField *> *top = [ProtobufWire parseData:data];
    NSData *f1Bytes = [ProtobufWire firstBytes:1 inFields:top];
    if (!f1Bytes) return nil;
    NSArray<PBField *> *f1 = [ProtobufWire parseData:f1Bytes];

    NSString *model = [ProtobufWire firstString:19 inFields:f1] ?: @"unknown";
    NSData *f4Bytes = [ProtobufWire firstBytes:4 inFields:f1];
    if (!f4Bytes) return nil;
    NSArray<PBField *> *f4 = [ProtobufWire parseData:f4Bytes];

    ParsedGenMetadata *meta = [[ParsedGenMetadata alloc] init];
    meta.model = model;
    meta.inputTokens = (NSInteger)([ProtobufWire firstVarint:2 inFields:f4].unsignedLongLongValue);
    meta.cacheReadTokens = (NSInteger)([ProtobufWire firstVarint:5 inFields:f4].unsignedLongLongValue);
    meta.outputTokens = (NSInteger)([ProtobufWire firstVarint:3 inFields:f4].unsignedLongLongValue);
    meta.thinkingTokens = (NSInteger)([ProtobufWire firstVarint:9 inFields:f4].unsignedLongLongValue);
    meta.responseID = [ProtobufWire firstString:7 inFields:f4];
    return meta;
}

@end

@implementation OpenCodeCollector

+ (NSString *)defaultDatabasePath {
    return [NSHomeDirectory() stringByAppendingPathComponent:@".local/share/opencode/opencode.db"];
}

+ (nullable NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay error:(NSError **)error {
    return [self fetchDailyUsageForStartOfDay:startOfDay databasePath:[self defaultDatabasePath] error:error];
}

+ (nullable NSArray<ModelTokenUsage *> *)fetchDailyUsageForStartOfDay:(NSDate *)startOfDay
                                                         databasePath:(NSString *)databasePath
                                                                error:(NSError **)error {
    if (![[NSFileManager defaultManager] fileExistsAtPath:databasePath]) {
        return @[];
    }

    sqlite3 *db = NULL;
    if (!openReadOnlySQLite(databasePath, NO, &db, error)) {
        return nil;
    }

    int64_t startMs = (int64_t)([startOfDay timeIntervalSince1970] * 1000.0);
    NSMutableArray<NSData *> *payloads = [NSMutableArray array];

    const char *sql = "SELECT data FROM session_message WHERE type = 'assistant' AND time_created >= ?";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(db);
        // Retry immutable if WAL file is absent/unlinked mid-read
        if (!openReadOnlySQLite(databasePath, YES, &db, error)) {
            return nil;
        }
        if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) != SQLITE_OK) {
            if (error) {
                NSString *msg = [NSString stringWithUTF8String:sqlite3_errmsg(db)];
                *error = [NSError errorWithDomain:@"OpenCodeCollector" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}];
            }
            sqlite3_close(db);
            return nil;
        }
    }

    sqlite3_bind_int64(stmt, 1, startMs);
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *text = sqlite3_column_text(stmt, 0);
        int len = sqlite3_column_bytes(stmt, 0);
        if (text && len > 0) {
            [payloads addObject:[NSData dataWithBytes:text length:(NSUInteger)len]];
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);

    return [self aggregateMessages:payloads];
}

+ (NSArray<ModelTokenUsage *> *)aggregateMessages:(NSArray<NSData *> *)payloads {
    NSMutableDictionary<NSString *, ModelTokenUsage *> *aggregated = [NSMutableDictionary dictionary];

    for (NSData *data in payloads) {
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:[NSDictionary class]]) continue;

        NSDictionary *modelDict = [json[@"model"] isKindOfClass:[NSDictionary class]] ? json[@"model"] : nil;
        NSString *modelId = [modelDict[@"id"] isKindOfClass:[NSString class]] ? modelDict[@"id"] : @"unknown";
        NSString *providerId = [modelDict[@"providerID"] isKindOfClass:[NSString class]] ? modelDict[@"providerID"] : nil;
        NSString *fullModel = (providerId.length > 0 && ![providerId isEqualToString:@"opencode"])
            ? [NSString stringWithFormat:@"%@/%@", providerId, modelId]
            : modelId;

        NSDictionary *tokens = [json[@"tokens"] isKindOfClass:[NSDictionary class]] ? json[@"tokens"] : nil;
        NSDictionary *cache = [tokens[@"cache"] isKindOfClass:[NSDictionary class]] ? tokens[@"cache"] : nil;

        NSInteger input = [tokens[@"input"] respondsToSelector:@selector(integerValue)] ? [tokens[@"input"] integerValue] : 0;
        NSInteger cacheRead = [cache[@"read"] respondsToSelector:@selector(integerValue)] ? [cache[@"read"] integerValue] : 0;
        NSInteger output = [tokens[@"output"] respondsToSelector:@selector(integerValue)] ? [tokens[@"output"] integerValue] : 0;
        NSInteger reasoning = [tokens[@"reasoning"] respondsToSelector:@selector(integerValue)] ? [tokens[@"reasoning"] integerValue] : 0;
        double cost = [json[@"cost"] respondsToSelector:@selector(doubleValue)] ? [json[@"cost"] doubleValue] : 0.0;

        ModelTokenUsage *entry = aggregated[fullModel];
        if (!entry) {
            entry = [[ModelTokenUsage alloc] init];
            entry.source = UsageSourceOpenCode;
            entry.modelId = fullModel;
            aggregated[fullModel] = entry;
        }
        entry.inputTokens += input;
        entry.cacheReadTokens += cacheRead;
        entry.outputTokens += output;
        entry.thinkingTokens += reasoning;
        entry.costUSD += cost;
        entry.steps += 1;
    }

    return sortModelsByTotalTokens(aggregated.allValues);
}

@end
