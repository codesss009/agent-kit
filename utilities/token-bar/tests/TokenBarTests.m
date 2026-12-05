#import <Foundation/Foundation.h>
#import <assert.h>
#import <sqlite3.h>
#import "../src/Models.h"
#import "../src/ProtobufWire.h"
#import "../src/Collectors.h"

static NSData *encodeVarint(uint64_t value) {
    NSMutableData *out = [NSMutableData data];
    while (1) {
        uint8_t byte = (uint8_t)(value & 0x7F);
        value >>= 7;
        if (value != 0) {
            byte |= 0x80;
            [out appendBytes:&byte length:1];
        } else {
            [out appendBytes:&byte length:1];
            break;
        }
    }
    return out;
}

static NSData *encodeVarintField(int fieldNumber, uint64_t value) {
    NSMutableData *out = [NSMutableData dataWithData:encodeVarint((uint64_t)(fieldNumber << 3))];
    [out appendData:encodeVarint(value)];
    return out;
}

static NSData *encodeBytesField(int fieldNumber, NSData *payload) {
    NSMutableData *out = [NSMutableData dataWithData:encodeVarint((uint64_t)((fieldNumber << 3) | 2))];
    [out appendData:encodeVarint((uint64_t)payload.length)];
    [out appendData:payload];
    return out;
}

static void testParseAgyUsageJSON(void) {
    NSString *jsonStr = @"{\"status\":\"SUCCESS\",\"command\":{\"name\":\"usage\",\"data\":{\"groups\":[{\"name\":\"Gemini Models\",\"description\":\"Models within this group: Gemini 4 Hydrogen\",\"buckets\":[{\"id\":\"gemini-weekly\",\"name\":\"Weekly Limit Remaining\",\"window\":\"weekly\",\"remaining_fraction\":0.84,\"reset_time\":\"2026-12-08T06:28:19Z\"},{\"id\":\"gemini-5h\",\"name\":\"Five Hour Limit Remaining\",\"window\":\"5h\",\"remaining_fraction\":0.92,\"reset_time\":\"2026-12-05T16:45:44Z\"}]}]}}}";
    NSData *data = [jsonStr dataUsingEncoding:NSUTF8StringEncoding];
    NSError *err = nil;
    NSArray<QuotaGroup *> *groups = [AntigravityCollector parseQuotaJSON:data error:&err];
    assert(err == nil);
    assert(groups.count == 1);
    assert([groups[0].name isEqualToString:@"Gemini Models"]);
    assert(groups[0].buckets.count == 2);
    assert(groups[0].buckets[0].remainingPercent == 84);
    assert([groups[0].buckets[1].window isEqualToString:@"5h"]);
    assert(groups[0].buckets[1].remainingPercent == 92);
    assert(groups[0].buckets[1].resetTime != nil);
}

static void testParseGenMetadataBlob(void) {
    NSMutableData *f4 = [NSMutableData data];
    [f4 appendData:encodeVarintField(2, 3911)];
    [f4 appendData:encodeVarintField(3, 274)];
    [f4 appendData:encodeVarintField(5, 9542)];
    [f4 appendData:encodeBytesField(7, [@"resp_abc123" dataUsingEncoding:NSUTF8StringEncoding])];
    [f4 appendData:encodeVarintField(9, 158)];

    NSMutableData *f1 = [NSMutableData data];
    [f1 appendData:encodeBytesField(4, f4)];
    [f1 appendData:encodeBytesField(19, [@"gemini-4-hydrogen" dataUsingEncoding:NSUTF8StringEncoding])];

    NSData *top = encodeBytesField(1, f1);
    ParsedGenMetadata *parsed = [AntigravityCollector parseGenMetadataBlob:top];
    assert(parsed != nil);
    assert([parsed.model isEqualToString:@"gemini-4-hydrogen"]);
    assert(parsed.inputTokens == 3911);
    assert(parsed.cacheReadTokens == 9542);
    assert(parsed.outputTokens == 274);
    assert(parsed.thinkingTokens == 158);
    assert([parsed.responseID isEqualToString:@"resp_abc123"]);
}

static void testAggregateOpenCodeMessages(void) {
    NSData *m1 = [@"{\"model\":{\"id\":\"deepseek-v4.1-flash-free\",\"providerID\":\"opencode\"},\"cost\":0.0,\"tokens\":{\"input\":7305,\"output\":94,\"reasoning\":76,\"cache\":{\"read\":1920,\"write\":0}}}" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *m2 = [@"{\"model\":{\"id\":\"deepseek-v4.1-flash-free\",\"providerID\":\"opencode\"},\"cost\":0.02,\"tokens\":{\"input\":1000,\"output\":200,\"reasoning\":50,\"cache\":{\"read\":500,\"write\":0}}}" dataUsingEncoding:NSUTF8StringEncoding];

    NSData *m3 = [@"{\"model\":{\"id\":\"claude-sonnet-4\",\"providerID\":\"anthropic\"},\"cost\":0.05,\"tokens\":{\"input\":500,\"output\":100,\"reasoning\":0,\"cache\":{\"read\":0,\"write\":0}}}" dataUsingEncoding:NSUTF8StringEncoding];

    NSArray<ModelTokenUsage *> *res = [OpenCodeCollector aggregateMessages:@[m1, m2, m3]];
    assert(res.count == 2);
    assert([res[0].modelId isEqualToString:@"deepseek-v4.1-flash-free"]);
    assert([res[1].modelId isEqualToString:@"anthropic/claude-sonnet-4"]);
    assert(res[0].inputTokens == 8305);
    assert(res[0].cacheReadTokens == 2420);
    assert(res[0].outputTokens == 294);
    assert(res[0].thinkingTokens == 126);
    assert(res[0].steps == 2);
    assert(res[0].costUSD > 0.019 && res[0].costUSD < 0.021);
    // cacheHitRatio = 2420 / (8305 + 2420) = 2420 / 10725 ~= 0.2256
    assert(res[0].cacheHitRatio > 0.225 && res[0].cacheHitRatio < 0.226);
}

static void testFormatting(void) {
    assert([[TokenFormatting compactCount:850] isEqualToString:@"850"]);
    assert([[TokenFormatting compactCount:9400] isEqualToString:@"9.4K"]);
    assert([[TokenFormatting compactCount:1250000] isEqualToString:@"1.2M"]);
}

static void testAntigravityDBCacheAndInvalidation(void) {
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dbPath = [tmpDir stringByAppendingPathComponent:@"conv.db"];

    sqlite3 *db = NULL;
    assert(sqlite3_open(dbPath.fileSystemRepresentation, &db) == SQLITE_OK);
    assert(sqlite3_exec(db, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB); CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);", NULL, NULL, NULL) == SQLITE_OK);

    // Step 0 with today's timestamp and response ID "resp_cache_test_001"
    uint64_t nowSec = (uint64_t)[[NSDate date] timeIntervalSince1970];
    NSData *tsBlob = encodeVarintField(1, nowSec);
    NSMutableData *stepMeta = [NSMutableData data];
    [stepMeta appendData:encodeBytesField(1, tsBlob)];
    [stepMeta appendData:encodeBytesField(2, [@"resp_cache_test_001" dataUsingEncoding:NSUTF8StringEncoding])];

    NSMutableData *f4 = [NSMutableData data];
    [f4 appendData:encodeVarintField(2, 100)];
    [f4 appendData:encodeVarintField(3, 50)];
    [f4 appendData:encodeVarintField(5, 200)];
    [f4 appendData:encodeBytesField(7, [@"resp_cache_test_001" dataUsingEncoding:NSUTF8StringEncoding])];
    NSMutableData *f1 = [NSMutableData data];
    [f1 appendData:encodeBytesField(4, f4)];
    [f1 appendData:encodeBytesField(19, [@"gemini-4-hydrogen" dataUsingEncoding:NSUTF8StringEncoding])];
    NSData *genBlob = encodeBytesField(1, f1);

    sqlite3_stmt *s1 = NULL;
    assert(sqlite3_prepare_v2(db, "INSERT INTO steps (idx, metadata) VALUES (0, ?)", -1, &s1, NULL) == SQLITE_OK);
    sqlite3_bind_blob(s1, 1, stepMeta.bytes, (int)stepMeta.length, SQLITE_STATIC);
    assert(sqlite3_step(s1) == SQLITE_DONE);
    sqlite3_finalize(s1);

    sqlite3_stmt *s2 = NULL;
    assert(sqlite3_prepare_v2(db, "INSERT INTO gen_metadata (idx, data) VALUES (0, ?)", -1, &s2, NULL) == SQLITE_OK);
    sqlite3_bind_blob(s2, 1, genBlob.bytes, (int)genBlob.length, SQLITE_STATIC);
    assert(sqlite3_step(s2) == SQLITE_DONE);
    sqlite3_finalize(s2);
    sqlite3_close(db);

    NSDate *startOfDay = [TokenFormatting startOfToday];
    NSArray<NSURL *> *dirs = @[[NSURL fileURLWithPath:tmpDir]];

    NSArray<ModelTokenUsage *> *r1 = [AntigravityCollector fetchDailyUsageForStartOfDay:startOfDay directories:dirs];
    assert(r1.count == 1);
    assert(r1[0].inputTokens == 100);
    assert(r1[0].cacheReadTokens == 200);
    assert(r1[0].outputTokens == 50);

    // Second call should hit cache and return identical fresh copy
    NSArray<ModelTokenUsage *> *r2 = [AntigravityCollector fetchDailyUsageForStartOfDay:startOfDay directories:dirs];
    assert(r2.count == 1);
    assert(r2[0].totalTokens == 350);

    // Mutate DB (insert another gen_metadata row) -> fileSize/mtime changes -> cache invalidates
    assert(sqlite3_open(dbPath.fileSystemRepresentation, &db) == SQLITE_OK);
    sqlite3_stmt *s3 = NULL;
    assert(sqlite3_prepare_v2(db, "INSERT INTO gen_metadata (idx, data) VALUES (1, ?)", -1, &s3, NULL) == SQLITE_OK);
    sqlite3_bind_blob(s3, 1, genBlob.bytes, (int)genBlob.length, SQLITE_STATIC);
    assert(sqlite3_step(s3) == SQLITE_DONE);
    sqlite3_finalize(s3);
    sqlite3_close(db);

    NSArray<ModelTokenUsage *> *r3 = [AntigravityCollector fetchDailyUsageForStartOfDay:startOfDay directories:dirs];
    assert(r3.count == 1);
    assert(r3[0].inputTokens == 200);
    assert(r3[0].cacheReadTokens == 400);
    assert(r3[0].outputTokens == 100);
    assert(r3[0].steps == 2);

    [[NSFileManager defaultManager] removeItemAtPath:tmpDir error:nil];
}

int main(void) {
    @autoreleasepool {
        testParseAgyUsageJSON();
        testParseGenMetadataBlob();
        testAggregateOpenCodeMessages();
        testFormatting();
        testAntigravityDBCacheAndInvalidation();
        NSLog(@"All 5 TokenBar unit test suites passed.");
    }
    return 0;
}
