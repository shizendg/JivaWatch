// 独立测试，无需打开真实 SMC 连接。仓库根目录执行下列命令。
// mkdir -p .build
// xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework IOKit Tests/HardwareMetricsTests.m -o .build/hardware-tests
// .build/hardware-tests
#import "../HardwareMetrics.m"
#include <assert.h>
#include <stdio.h>

// 模拟查键及读数，测试真实的解码、缓存和取最大值逻辑，不把测试接口暴露给 Swift。
@interface SMTestSampler : SMHardwareSampler
@property(nonatomic, copy) NSDictionary<NSString *, NSNumber *> *values;
@property(nonatomic) NSUInteger lookups;
@property(nonatomic) NSUInteger reads;
@end

@implementation SMTestSampler
// 忽略不存在的键，并记录每次元数据查询与实际读数。
- (BOOL)query:(SMMessage)request reply:(SMMessage *)reply {
    uint32_t code = htonl(request.name);
    NSString *name = [[NSString alloc] initWithBytes:&code length:4 encoding:NSASCIIStringEncoding];
    NSNumber *value = self.values[name];
    BOOL isCount = [name isEqualToString:@"FNum"];
    if (request.command == SMReadKeyInfo) {
        _lookups++;
        reply->type = SMCode(isCount ? "ui8 " : "flt ");
        reply->size = isCount ? 1 : 4;
    } else {
        assert(request.command == SMReadBytes);
        _reads++;
        if (isCount) {
            reply->bytes[0] = value.unsignedCharValue;
        } else {
            float raw = value.floatValue;
            memcpy(reply->bytes, &raw, sizeof(raw));
        }
    }
    return value != nil;
}
@end

// 阻止无效数据被当作 0，验证 Intel 定点数、浮点数和完整的设备利用率边界。
static void SMTestDecoding(void) {
    assert(SMCode("FNum") == 0x464E756D);
    assert(SMDecode((SMKey){0, 2, SMCode("sp78")}, (uint8_t[]){0x28, 0x80}) == 40.5);
    assert(SMDecode((SMKey){0, 2, SMCode("sp78")}, (uint8_t[]){0xFF, 0x80}) == -0.5);
    assert(SMDecode((SMKey){0, 2, SMCode("fpe2")}, (uint8_t[]){0x1F, 0x42}) == 2000.5);
    assert(SMDecode((SMKey){0, 4, SMCode("flt ")}, (uint8_t[]){0x00, 0x00, 0x20, 0x42}) == 40);
    assert(isnan(SMDecode((SMKey){0, 2, SMCode("flt ")}, (uint8_t[]){0, 0})));
    assert(isnan(SMDecode((SMKey){0, 2, SMCode("ui16")}, (uint8_t[]){0, 0})));
    assert(!SMGPUPercent(nil) && !SMGPUPercent(@{}) && !SMGPUPercent(NSNull.null));
    for (id invalid in @[@YES, @"7", @(-1), @101, @(NAN), @(INFINITY), NSNull.null]) {
        assert(!SMGPUPercent(@{@"Device Utilization %": invalid}));
    }
    for (NSNumber *valid in @[@0, @25.5, @100]) {
        assert([SMGPUPercent(@{@"Device Utilization %": valid}) isEqual:valid]);
    }
}

// 只匹配完整处理器代号，不扫描其他芯片。无效、续读失败和过期温度不能污染本轮读数。
static void SMTestTemperatures(void) {
    NSString *cpu, *gpu;
    SMTemperatureNames(@"Apple M10", &cpu, &gpu);
    assert(!cpu && !gpu);
    SMTemperatureNames(@"Apple M3 Max", &cpu, &gpu);
    assert([cpu containsString:@"Tp0W"] && [gpu containsString:@"Tg3y"]);
    SMTestSampler *sampler = [SMTestSampler new];
    sampler.values = @{@"Tp04": @40, @"Tp05": @50.5, @"Tp06": @(-5), @"Tp0C": @150, @"Tp0D": @(NAN)};
    SMTemperatureGroup group = [sampler temperatureGroup:cpu];
    NSUInteger lookups = sampler.lookups;
    assert(group.count == 5 && lookups > group.count);
    assert([[sampler highestTemperature:&group] isEqual:@50.5]);
    sampler.values = @{@"Tp04": @40, @"Tp06": @0};
    assert([[sampler highestTemperature:&group] isEqual:@40]);
    sampler.values = @{};
    assert(![sampler highestTemperature:&group]);
    assert(sampler.lookups == lookups && sampler.reads == group.count * 3);
}

// 数量未知、无风扇、已停转、局部缺失各有独立的表示。重建测点后不得沿用原来的风扇数量。
static void SMTestFans(void) {
    SMTestSampler *sampler = [SMTestSampler new];
    sampler.values = @{};
    [sampler configureSensorsForBrand:nil];
    assert(!sampler.fanRPMs);
    sampler.values = @{@"FNum": @17};
    [sampler configureSensorsForBrand:nil];
    assert(!sampler.fanRPMs);
    sampler.values = @{@"FNum": @0};
    [sampler configureSensorsForBrand:nil];
    assert([sampler.fanRPMs isEqual:@[]]);
    sampler.values = @{@"FNum": @3, @"F0Ac": @0, @"F2Ac": @2750};
    [sampler configureSensorsForBrand:nil];
    assert(([sampler.fanRPMs isEqual:@[@0, NSNull.null, @2750]]));
    NSUInteger lookups = sampler.lookups;
    sampler.values = @{@"F0Ac": @(-1), @"F2Ac": @20500};
    assert(([sampler.fanRPMs isEqual:@[NSNull.null, NSNull.null, NSNull.null]]));
    assert(sampler.lookups == lookups);
}

// 同一命令即可在有无风扇的机型上验证所有边界。
int main(void) {
    @autoreleasepool {
        SMTestDecoding();
        SMTestTemperatures();
        SMTestFans();
        puts("硬件采样测试通过");
    }
    return 0;
}
