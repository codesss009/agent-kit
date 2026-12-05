#import "ProtobufWire.h"

@implementation PBField
@end

@implementation ProtobufWire

static BOOL readVarint(const uint8_t *bytes, NSUInteger length, NSUInteger *offset, uint64_t *outVal) {
    uint64_t result = 0;
    uint64_t shift = 0;
    NSUInteger idx = *offset;
    while (idx < length) {
        uint8_t b = bytes[idx++];
        result |= ((uint64_t)(b & 0x7F)) << shift;
        if ((b & 0x80) == 0) {
            *offset = idx;
            *outVal = result;
            return YES;
        }
        shift += 7;
        if (shift >= 64) return NO;
    }
    return NO;
}

+ (NSArray<PBField *> *)parseData:(NSData *)data {
    NSMutableArray<PBField *> *fields = [NSMutableArray array];
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;
    NSUInteger offset = 0;

    while (offset < length) {
        uint64_t tag = 0;
        if (!readVarint(bytes, length, &offset, &tag)) break;

        NSInteger fieldNumber = (NSInteger)(tag >> 3);
        NSInteger wireType = (NSInteger)(tag & 0x07);

        PBField *field = [[PBField alloc] init];
        field.number = fieldNumber;

        if (wireType == PBWireTypeVarint) {
            uint64_t val = 0;
            if (!readVarint(bytes, length, &offset, &val)) break;
            field.wireType = PBWireTypeVarint;
            field.uint64Value = val;
            [fields addObject:field];
        } else if (wireType == PBWireTypeFixed64) {
            if (offset + 8 > length) break;
            uint64_t val = 0;
            memcpy(&val, bytes + offset, 8);
            offset += 8;
            field.wireType = PBWireTypeFixed64;
            field.uint64Value = CFSwapInt64LittleToHost(val);
            [fields addObject:field];
        } else if (wireType == PBWireTypeBytes) {
            uint64_t len = 0;
            if (!readVarint(bytes, length, &offset, &len)) break;
            if (len > length - offset) break;
            field.wireType = PBWireTypeBytes;
            field.bytesValue = [NSData dataWithBytes:bytes + offset length:(NSUInteger)len];
            offset += (NSUInteger)len;
            [fields addObject:field];
        } else if (wireType == PBWireTypeFixed32) {
            if (offset + 4 > length) break;
            uint32_t val = 0;
            memcpy(&val, bytes + offset, 4);
            offset += 4;
            field.wireType = PBWireTypeFixed32;
            field.uint64Value = CFSwapInt32LittleToHost(val);
            [fields addObject:field];
        } else {
            break;
        }
    }

    return fields;
}

+ (nullable NSNumber *)firstVarint:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields {
    for (PBField *f in fields) {
        if (f.number == fieldNumber && f.wireType == PBWireTypeVarint) {
            return @(f.uint64Value);
        }
    }
    return nil;
}

+ (nullable NSData *)firstBytes:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields {
    for (PBField *f in fields) {
        if (f.number == fieldNumber && f.wireType == PBWireTypeBytes) {
            return f.bytesValue;
        }
    }
    return nil;
}

+ (nullable NSString *)firstString:(NSInteger)fieldNumber inFields:(NSArray<PBField *> *)fields {
    NSData *d = [self firstBytes:fieldNumber inFields:fields];
    if (!d) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

@end
