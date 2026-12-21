// IOKit 提供 GPU 统计和 AppleSMC 连接，处理器型号只用于选择已知的温度测点。
#import "HardwareMetrics.h"
#import <IOKit/IOKitLib.h>
#include <math.h>
#include <string.h>
#include <sys/sysctl.h>

NS_ASSUME_NONNULL_BEGIN

@interface SMHardwareSample ()
@property(nonatomic, readwrite, nullable, strong) NSNumber *gpuPercent;
@property(nonatomic, readwrite, nullable, strong) NSNumber *cpuTemperatureCelsius;
@property(nonatomic, readwrite, nullable, strong) NSNumber *gpuTemperatureCelsius;
@property(nonatomic, readwrite, nullable, copy) NSArray *fanRPMs;
@end

@implementation SMHardwareSample
@end

// 只接受驱动明确报告的设备利用率。布尔值也是 NSNumber，不能当作 0% 或 1%。
static NSNumber * _Nullable SMGPUPercent(id _Nullable statistics) {
    if (![statistics isKindOfClass:NSDictionary.class]) return nil;
    NSNumber *value = statistics[@"Device Utilization %"];
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) {
        return nil;
    }
    double percent = value.doubleValue;
    return isfinite(percent) && percent >= 0 && percent <= 100 ? value : nil;
}

// 每轮重取加速器列表以跟随显卡切换和外接设备变化，多卡取最高有效占用率。
static NSNumber * _Nullable SMReadGPU(void) {
    io_iterator_t iterator = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
            != KERN_SUCCESS) return nil;
    NSNumber *highest = nil;
    io_service_t accelerator;
    while ((accelerator = IOIteratorNext(iterator))) {
        id stats = CFBridgingRelease(IORegistryEntryCreateCFProperty(accelerator, CFSTR("PerformanceStatistics"),
                                                                    kCFAllocatorDefault, 0));
        IOObjectRelease(accelerator);
        NSNumber *value = SMGPUPercent(stats);
        if (value && (!highest || value.doubleValue > highest.doubleValue)) highest = value;
    }
    IOObjectRelease(iterator);
    return highest;
}

// AppleSMCClient 的结构调用使用固定长度消息。只使用查元数据和读数两个命令。
enum { SMStructMethod = 2, SMReadBytes = 5, SMReadKeyInfo = 9 };
typedef struct {
    uint32_t name;
    uint8_t reserved[24];
    uint32_t size;
    uint32_t type;
    uint8_t attributes[4];
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint8_t padding[5];
    uint8_t bytes[32];
} SMMessage;
_Static_assert(sizeof(SMMessage) == 80 && offsetof(SMMessage, bytes) == 48, "AppleSMCClient message layout");

typedef struct {
    uint32_t name, size, type;
} SMKey;

typedef struct {
    SMKey keys[64];
    NSUInteger count;
} SMTemperatureGroup;

// 将四字符 ASCII 名称转为 SMC 使用的高位在前整数，保留类型末尾空格。
static uint32_t SMCode(const char *name) {
    return ((uint32_t)name[0] << 24) | ((uint32_t)name[1] << 16) | ((uint32_t)name[2] << 8) | name[3];
}

// Apple 芯片使用小端浮点，Intel 常见大端定点。长度或编码不符一律返回无效值。
static double SMDecode(SMKey key, const uint8_t *bytes) {
    if (key.type == SMCode("ui8 ") && key.size == 1) return bytes[0];
    if (key.type == SMCode("flt ") && key.size == 4) {
        float value;
        memcpy(&value, bytes, sizeof(value));
        return value;
    }
    if (key.size == 2) {
        uint16_t bits = ((uint16_t)bytes[0] << 8) | bytes[1];
        if (key.type == SMCode("sp78")) return (int16_t)bits / 256.0;
        if (key.type == SMCode("fpe2")) return bits / 4.0;
    }
    return NAN;
}

// 测点名称因芯片而异，只按完整代号匹配。未知型号不猜测传感器用途。
static void SMTemperatureNames(NSString * _Nullable brand, NSString * _Nullable * _Nonnull cpu,
                               NSString * _Nullable * _Nonnull gpu) {
    *cpu = nil;
    *gpu = nil;
    if ([brand hasPrefix:@"Intel"]) {
        *cpu = @"TC0D TC0C TC0E TC0F TC1C TC2C TC3C TC4C TC5C TC6C TC7C TC8C";
        *gpu = @"TG0D TG1D";
        return;
    }
    if (![brand hasPrefix:@"Apple "]) return;
    NSString *chip = [brand componentsSeparatedByString:@" "][1];
    if ([chip isEqualToString:@"M1"]) {
        *cpu = @"Tp01 Tp05 Tp09 Tp0D Tp0H Tp0L Tp0P Tp0T Tp0X Tp0b";
        *gpu = @"Tg04 Tg05 Tg0C Tg0D Tg0K Tg0L Tg0S Tg0T Tg0a Tg0b Tg0i Tg0j Tg0q Tg0r Tg0y Tg0z";
    } else if ([chip isEqualToString:@"M2"]) {
        *cpu = @"Tp01 Tp05 Tp09 Tp0D Tp0X Tp0b Tp0f Tp0j Tp1h Tp1l Tp1p Tp1t";
        *gpu = @"Tg0f Tg0j";
    } else if ([chip isEqualToString:@"M3"]) {
        *cpu = @"Tp04 Tp05 Tp06 Tp0C Tp0D Tp0E Tp0K Tp0L Tp0M Tp0a Tp0b Tp0c Tp0g Tp0h Tp0i "
                "Tp0m Tp0n Tp0o Tp0y Tp0z Tp10 Tp1E Tp1F Tp1G Tp1Q Tp1R Tp1S "
                "Te04 Te05 Te06 Te0G Te0H Te0I Te0K Te0L Te0M Te0P Te0Q Te0R Te0S Te0T Te0U";
        *gpu = @"Tg04 Tg05 Tg0C Tg0D Tg0K Tg0L";
        if ([brand hasSuffix:@" Pro"] || [brand hasSuffix:@" Max"]) {
            *gpu = [*gpu stringByAppendingString:@" Tg00 Tg01 Tg0U Tg0V Tg0u Tg0v Tg12 Tg13 Tg1A Tg1B Tg1k Tg1l"];
        }
        if ([brand hasSuffix:@" Max"]) {
            *cpu = [*cpu stringByAppendingString:@" Tp0R Tp0S Tp0T Tp0U Tp0V Tp0W Tp0u Tp0v Tp0w Tp16 Tp17 Tp18 Tp1I Tp1J Tp1K"];
            *gpu = [*gpu stringByAppendingString:@" Tg0y Tg0z Tg16 Tg17 Tg1E Tg1F Tg1s Tg1t Tg1x Tg1y Tg21 Tg22 "
                                                  "Tg29 Tg2A Tg2H Tg2I Tg33 Tg34 Tg3B Tg3C Tg3J Tg3K Tg3x Tg3y"];
        }
    } else if ([chip isEqualToString:@"M4"]) {
        *cpu = @"Tp01 Tp05 Tp09 Tp0D Tp0V Tp0Y Tp0b Tp0e Te05 Te09 Te0H Te0S";
        *gpu = @"Tg0G Tg0H Tg0K Tg0L Tg0d Tg0e Tg0j Tg0k Tg1U Tg1k";
    } else if ([chip isEqualToString:@"M5"]) {
        *cpu = @"Tp00 Tp04 Tp08 Tp0C Tp0G Tp0K Tp0O Tp0R Tp0U Tp0X Tp0a Tp0d Tp0g Tp0j Tp0m Tp0p Tp0u Tp0y "
                "Tp1E Tp1I Tp1Q Tp1U Tp1g";
        if ([brand isEqualToString:@"Apple M5"]) *cpu = [*cpu stringByAppendingString:@" Te04 Te08 Te0C Te0R Tp12 Tp16"];
        *gpu = @"Tg08 Tg0C Tg0O Tg0R Tg0U Tg0X Tg0a Tg0d Tg0g Tg0j Tg12 Tg16 Tg1I Tg1M Tg1Q Tg1U Tg1Y Tg1c";
    }
}

@implementation SMHardwareSampler {
    io_connect_t _connection;
    NSTimeInterval _retryAfter;
    SMTemperatureGroup _cpu, _gpu;
    SMKey _fanCountKey, _fans[16];
    NSUInteger _fanCount;
}

// 连接由采样实例独占，退出时释放发送权。
- (void)dealloc {
    if (_connection) IOServiceClose(_connection);
}

// 单个键返回错误时跳过该测点。连接断开时本轮停止读取，下次采样重新发现传感器。
- (BOOL)query:(SMMessage)request reply:(SMMessage *)reply {
    if (!_connection) return NO;
    size_t size = sizeof(*reply);
    kern_return_t result = IOConnectCallStructMethod(_connection, SMStructMethod, &request, sizeof(request),
                                                     reply, &size);
    if (result != KERN_SUCCESS) {
        if (result != kIOReturnNotFound && result != kIOReturnUnsupported && result != kIOReturnBadArgument) {
            IOServiceClose(_connection);
            _connection = IO_OBJECT_NULL;
        }
        return NO;
    }
    return size == sizeof(*reply) && reply->result == 0;
}

// 枚举时只查询候选键的元数据。大小为零代表查无此键或当前无权读取。
- (SMKey)lookup:(const char *)name {
    SMMessage request = {.name = SMCode(name), .command = SMReadKeyInfo};
    SMMessage info = {0};
    if (![self query:request reply:&info] || info.size == 0 || info.size > sizeof(info.bytes)) return (SMKey){0};
    return (SMKey){request.name, info.size, info.type};
}

// 使用已验证的键长度读取一项瞬时值，失败时与合法的 0 区分。
- (double)readValue:(SMKey)key {
    if (key.size == 0) return NAN;
    SMMessage request = {.name = key.name, .size = key.size, .command = SMReadBytes};
    SMMessage reply = {0};
    return [self query:request reply:&reply] ? SMDecode(key, reply.bytes) : NAN;
}

// 同一连接只查一次测点类型，常驻采样跳过缺键和单位不符的键。
- (SMTemperatureGroup)temperatureGroup:(nullable NSString *)names {
    SMTemperatureGroup group = {0};
    for (NSString *name in [names componentsSeparatedByString:@" "]) {
        if (group.count >= sizeof(group.keys) / sizeof(group.keys[0])) break;
        if (name.length != 4) continue;
        SMKey key = [self lookup:name.UTF8String];
        if ((key.type == SMCode("flt ") && key.size == 4) || (key.type == SMCode("sp78") && key.size == 2)) {
            group.keys[group.count++] = key;
        }
    }
    return group;
}

// 同组测点取最高有效温度。未启用测点可能返回零、负数或个位数，超出合理范围时丢弃。
- (nullable NSNumber *)highestTemperature:(const SMTemperatureGroup *)group {
    double highest = NAN;
    for (NSUInteger i = 0; i < group->count; i++) {
        double value = [self readValue:group->keys[i]];
        if (!isfinite(value) || value < 10 || value > 130) continue;
        highest = fmax(highest, value);
    }
    return isfinite(highest) ? @(highest) : nil;
}

// 仅在新连接建立时绑定测点，重连后旧连接的类型和风扇数量不再适用。
- (void)configureSensorsForBrand:(nullable NSString *)brand {
    NSString *cpuNames, *gpuNames;
    SMTemperatureNames(brand, &cpuNames, &gpuNames);
    _cpu = [self temperatureGroup:cpuNames];
    _gpu = [self temperatureGroup:gpuNames];
    _fanCountKey = [self lookup:"FNum"];
    _fanCount = NSNotFound;
}

// 风扇物理数量只需成功读取一次。每个序号都保留位置，避免缺读导致后续风扇被重新编号。
- (nullable NSArray *)fanRPMs {
    if (_fanCount == NSNotFound) {
        if (_fanCountKey.type != SMCode("ui8 ") || _fanCountKey.size != 1) return nil;
        double count = [self readValue:_fanCountKey];
        if (!isfinite(count) || count < 0 || count > sizeof(_fans) / sizeof(_fans[0])) return nil;
        _fanCount = (NSUInteger)count;
        for (NSUInteger i = 0; i < _fanCount; i++) {
            char name[] = "F0Ac";
            name[1] = "0123456789ABCDEF"[i];
            _fans[i] = [self lookup:name];
        }
    }
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:_fanCount];
    for (NSUInteger i = 0; i < _fanCount; i++) {
        SMKey key = _fans[i];
        double rpm = key.type == SMCode("flt ") || key.type == SMCode("fpe2") ? [self readValue:key] : NAN;
        [values addObject:isfinite(rpm) && rpm >= 0 && rpm <= 20000 ? @(rpm) : NSNull.null];
    }
    return values;
}

// GPU 统计与 SMC 相互独立。连接被拒或不可用时退避，防止持续唤醒服务或重复触发沙盒拒绝。
- (SMHardwareSample *)sample {
    SMHardwareSample *sample = [SMHardwareSample new];
    sample.gpuPercent = SMReadGPU();
    if (!_connection) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (now < _retryAfter) return sample;
        _retryAfter = now + 30;
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (!service) return sample;
        kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &_connection);
        IOObjectRelease(service);
        if (result != KERN_SUCCESS) {
            _connection = IO_OBJECT_NULL;
            return sample;
        }
        char brand[128] = {0};
        size_t size = sizeof(brand) - 1;
        NSString *model = sysctlbyname("machdep.cpu.brand_string", brand, &size, NULL, 0) == 0
                            ? [NSString stringWithUTF8String:brand] : nil;
        [self configureSensorsForBrand:model];
    }
    sample.cpuTemperatureCelsius = [self highestTemperature:&_cpu];
    sample.gpuTemperatureCelsius = [self highestTemperature:&_gpu];
    sample.fanRPMs = [self fanRPMs];
    return sample;
}
@end

NS_ASSUME_NONNULL_END
