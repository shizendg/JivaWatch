// 三类采集器独立返回原始结果，一项受限时仍能保留其他指标的证据。
#import "SystemMetrics.h"
#import "NetworkMetrics.h"
#import "HardwareMetrics.h"
// 读取当前进程签名中的沙盒声明，避免将普通命令行的读数当成沙盒验证。
#import <Security/SecTask.h>
// 用有限性检查保护 JSON 数字，并直接写标准输出，便于逐条与系统工具对照。
#include <math.h>
#include <stdio.h>

// 六次采样提供五个独立差分，验证进程有界运行，不会成为常驻后台任务。
static const NSUInteger SMSampleCount = 6;
static const NSTimeInterval SMSampleInterval = 1.0;

// 无法读取签名时保留未知状态，只有系统明确返回布尔值才据此判断沙盒声明。
static id SMSandboxEntitlement(void) {
    SecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
    if (!task) return NSNull.null;
    CFErrorRef error = NULL;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.app-sandbox"), &error);
    CFRelease(task);
    id result = NSNull.null;
    if (value) {
        if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
            result = CFBooleanGetValue((CFBooleanRef)value) ? @YES : @NO;
        }
        CFRelease(value);
    } else if (!error) {
        result = @NO;
    }
    if (error) CFRelease(error);
    return result;
}

// 缺字段、首次采样和计数回绕都无法计算增量；仅有效的相等计数才表示真实零值。
static BOOL SMCounterDelta(NSDictionary *before, NSDictionary *after, NSString *key, uint64_t *delta) {
    NSNumber *first = before[key];
    NSNumber *second = after[key];
    if (![first isKindOfClass:NSNumber.class] || ![second isKindOfClass:NSNumber.class]) return NO;
    if (second.unsignedLongLongValue < first.unsignedLongLongValue) return NO;
    *delta = second.unsignedLongLongValue - first.unsignedLongLongValue;
    return YES;
}

// Mach 提供四组 32 位累计计数，先用 64 位加总，避免丢失短间隔内的状态差异。
static NSNumber *SMCPUPercent(NSDictionary *before, NSDictionary *after) {
    uint64_t total = 0;
    uint64_t idle = 0;
    for (NSString *state in @[@"user", @"system", @"nice", @"idle"]) {
        uint64_t delta;
        if (!SMCounterDelta(before, after, state, &delta)) return nil;
        total += delta;
        if ([state isEqualToString:@"idle"]) idle = delta;
    }
    if (total == 0) return nil;
    return @(100.0 * (double)(total - idle) / (double)total);
}

// 每轮都保留原始计数与采样时间。切换网卡或计时中断后从当前样本重新建基线。
static NSDictionary *SMProbeRecord(NSUInteger index, NSDictionary *previous, id sandboxEntitlement,
                                   SMHardwareSampler *sampler) {
    NSDictionary *system = SMSystemCounters(YES, YES);
    NSDictionary *network = SMNetworkSample();
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *previousTime = previous[@"uptimeSeconds"];
    NSTimeInterval elapsed = [previousTime isKindOfClass:NSNumber.class] ? now - previousTime.doubleValue : NAN;
    // 长时间暂停后的平均值不代表此刻的速率；保留原始时间供离线复核。
    BOOL usableInterval = isfinite(elapsed) && elapsed > 0 && elapsed <= 5 * SMSampleInterval;
    NSNumber *cpu = nil;
    NSNumber *upload = nil;
    NSNumber *download = nil;
    if (usableInterval) {
        cpu = SMCPUPercent(previous[@"cpuTicks"], system[@"cpuTicks"]);
        NSDictionary *priorNetwork = previous[@"network"];
        BOOL sameInterface = [network[@"state"] isEqual:@"online"] && [priorNetwork[@"state"] isEqual:@"online"]
                             && [network[@"interface"] isEqual:priorNetwork[@"interface"]];
        uint64_t received, sent;
        if (sameInterface && SMCounterDelta(priorNetwork, network, @"receivedBytes", &received)
                && SMCounterDelta(priorNetwork, network, @"sentBytes", &sent)) {
            download = @((double)received / elapsed);
            upload = @((double)sent / elapsed);
        }
    }
    SMHardwareSample *hardware = [sampler sample];
    NSMutableDictionary *record = [system mutableCopy];
    [record addEntriesFromDictionary:@{
        @"sample": @(index), @"uptimeSeconds": isfinite(now) ? @(now) : NSNull.null,
        @"intervalSeconds": isfinite(elapsed) ? @(elapsed) : NSNull.null,
        @"sandboxEntitlement": sandboxEntitlement, @"cpuPercent": cpu ?: NSNull.null,
        @"gpuPercent": hardware.gpuPercent ?: NSNull.null,
        @"cpuTemperatureCelsius": hardware.cpuTemperatureCelsius ?: NSNull.null,
        @"gpuTemperatureCelsius": hardware.gpuTemperatureCelsius ?: NSNull.null,
        @"fanRPMs": hardware.fanRPMs ?: NSNull.null,
        @"network": network, @"uploadBytesPerSecond": upload ?: NSNull.null,
        @"downloadBytesPerSecond": download ?: NSNull.null
    }];
    return record;
}

// stdout 各行均可直接解析为 JSON，错误另发 stderr，避免管道或文件截断被误判为成功。
static BOOL SMEmitRecord(NSDictionary *record) {
    NSError *error = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:&error];
    if (!json) {
        fprintf(stderr, "无法编码本地样本：%s\n", error.localizedDescription.UTF8String);
        return NO;
    }
    if (fwrite(json.bytes, 1, json.length, stdout) != json.length
            || fputc('\n', stdout) == EOF || fflush(stdout) == EOF) {
        perror("无法写入本地样本");
        return NO;
    }
    return YES;
}

// 每项只需在该次短测中取得过有效值。离线或任一接口受限时先输出全部样本，再报告缺项。
int main(void) {
    @autoreleasepool {
        id sandbox = SMSandboxEntitlement();
        SMHardwareSampler *sampler = [SMHardwareSampler new];
        NSMutableSet<NSString *> *missing = [NSMutableSet setWithArray:@[
            @"CPU", @"内存", @"磁盘", @"网速", @"GPU", @"CPU 温度", @"GPU 温度", @"风扇转速"
        ]];
        NSDictionary *previous = nil;
        for (NSUInteger i = 1; i <= SMSampleCount; i++) {
            if (i > 1) [NSThread sleepForTimeInterval:SMSampleInterval];
            NSDictionary *sample = SMProbeRecord(i, previous, sandbox, sampler);
            if (!SMEmitRecord(sample)) return 1;
            if ([sample[@"cpuPercent"] isKindOfClass:NSNumber.class]) [missing removeObject:@"CPU"];
            if ([sample[@"memory"][@"usedBytes"] isKindOfClass:NSNumber.class]) [missing removeObject:@"内存"];
            if ([sample[@"disk"][@"availableBytes"] isKindOfClass:NSNumber.class]) [missing removeObject:@"磁盘"];
            if ([sample[@"gpuPercent"] isKindOfClass:NSNumber.class]) [missing removeObject:@"GPU"];
            if ([sample[@"cpuTemperatureCelsius"] isKindOfClass:NSNumber.class]) [missing removeObject:@"CPU 温度"];
            if ([sample[@"gpuTemperatureCelsius"] isKindOfClass:NSNumber.class]) [missing removeObject:@"GPU 温度"];
            // 明确无风扇也属于可判定的结果，未知数量或某个序号读取失败则保留缺项。
            NSArray *fans = sample[@"fanRPMs"];
            if ([fans isKindOfClass:NSArray.class] && ![fans containsObject:NSNull.null]) [missing removeObject:@"风扇转速"];
            if ([sample[@"downloadBytesPerSecond"] isKindOfClass:NSNumber.class]
                    && [sample[@"uploadBytesPerSecond"] isKindOfClass:NSNumber.class]) [missing removeObject:@"网速"];
            previous = sample;
        }
        if (![sandbox isEqual:@YES]) [missing addObject:@"沙盒签名声明"];
        if (missing.count > 0) {
            NSArray *names = [missing.allObjects sortedArrayUsingSelector:@selector(compare:)];
            fprintf(stderr, "本次未验证：%s\n", [names componentsJoinedByString:@"、"].UTF8String);
            return 2;
        }
        return 0;
    }
}
