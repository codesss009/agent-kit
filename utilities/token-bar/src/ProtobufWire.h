#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PBWireType) {
    PBWireTypeVarint = 0,
    PBWireTypeFixed64 = 1,
    PBWireTypeBytes = 2,
    PBWireTypeFixed32 = 5,
};

@interface PBField : NSObject
@property (nonatomic, assign) NSInteger number;
@property (nonatomic, assign) PBWireType wireType;
@property (nonatomic, assign) uint64_t uint64Value;
@property (nonatomic, strong, nullable) NSData *bytesValue;
@end

@interface ProtobufWire : NSObject
+ (NSArray<PBField *> *)parseData:(NSData *)data;
+ (nullable NSNumber *)firstVarint:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields;
+ (nullable NSData *)firstBytes:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields;
+ (nullable NSString *)firstString:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields;
@end

NS_ASSUME_NONNULL_END
