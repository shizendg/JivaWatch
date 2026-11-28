// 只使用 SDK 提供的 Mach 与 Foundation 接口，确保采样与商店沙盒的约束一致。
#import "SystemMetrics.h"
#import <mach/mach.h>

// Mach 的返回码和有效字数都保留，便于区分调用失败和系统只返回部分字段。
static NSDictionary *SMReadCPU(host_t host) {
    host_cpu_load_info_data_t load = {0};
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    kern_return_t result = host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&load, &count);
    if (result != KERN_SUCCESS || count < HOST_CPU_LOAD_INFO_COUNT) {
        return @{@"error": @"无法读取完整的 CPU 计数", @"machResult": @(result), @"count": @(count)};
    }
    // 保留四个原始无符号计数，避免首个样本或计数回绕时误报使用率。
    return @{@"user": @(load.cpu_ticks[CPU_STATE_USER]), @"system": @(load.cpu_ticks[CPU_STATE_SYSTEM]),
             @"nice": @(load.cpu_ticks[CPU_STATE_NICE]), @"idle": @(load.cpu_ticks[CPU_STATE_IDLE])};
}

// 物理内存和虚拟内存页来自同一台 Mac，用内核报告的页大小兼容不同架构。
static NSDictionary *SMReadMemory(host_t host) {
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    kern_return_t result = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count);
    if (result != KERN_SUCCESS || count < HOST_VM_INFO64_COUNT) {
        return @{@"error": @"无法读取完整的内存页统计", @"machResult": @(result), @"count": @(count)};
    }
    vm_size_t pageSize = 0;
    result = host_page_size(host, &pageSize);
    if (result != KERN_SUCCESS || pageSize == 0) {
        return @{@"error": @"无法读取内存页大小", @"machResult": @(result)};
    }
    // 匿名页扣除可清除页后，加上锁定页和压缩器实际占用的物理页。压缩前的页数会重复计算。
    const uint64_t totalBytes = NSProcessInfo.processInfo.physicalMemory;
    if (vm.purgeable_count > vm.internal_page_count || totalBytes == 0) {
        return @{@"error": @"内存统计无法换算为有效的物理占用"};
    }
    const uint64_t usedPages = (uint64_t)vm.internal_page_count - vm.purgeable_count
                               + vm.wire_count + vm.compressor_page_count;
    if (usedPages > totalBytes / pageSize) {
        return @{@"error": @"内存已用页数超过物理内存容量"};
    }
    return @{@"usedBytes": @(usedPages * pageSize), @"totalBytes": @(totalBytes),
             @"pageSize": @(pageSize), @"anonymousPages": @(vm.internal_page_count),
             @"purgeablePages": @(vm.purgeable_count), @"wiredPages": @(vm.wire_count),
             @"compressorPages": @(vm.compressor_page_count)};
}

// macOS 13 及以上的启动数据卷挂载在固定位置，避免用户主目录在外接盘时选错卷。
static NSDictionary *SMReadDisk(void) {
    NSURL *volume = [NSURL fileURLWithPath:@"/System/Volumes/Data" isDirectory:YES];
    NSError *error = nil;
    NSDictionary *values = [volume resourceValuesForKeys:@[NSURLVolumeAvailableCapacityKey, NSURLVolumeTotalCapacityKey]
                                                  error:&error];
    NSNumber *available = values[NSURLVolumeAvailableCapacityKey];
    NSNumber *total = values[NSURLVolumeTotalCapacityKey];
    // 空间耗尽时零是有效值；缺失、负数或大于总容量的值需要单独报告。
    if (!available || !total || total.longLongValue <= 0 || available.longLongValue < 0
            || available.unsignedLongLongValue > total.unsignedLongLongValue) {
        return @{@"error": error.localizedDescription ?: @"未取得有效的卷容量", @"volumePath": volume.path};
    }
    return @{@"totalBytes": total, @"availableBytes": available, @"volumePath": volume.path};
}

// 保留枚举数值以便复核；未来系统增加等级时不能按正常状态展示。
static NSDictionary *SMReadThermal(void) {
    NSProcessInfoThermalState value = NSProcessInfo.processInfo.thermalState;
    NSString *state = @"unknown";
    switch (value) {
        case NSProcessInfoThermalStateNominal:  state = @"nominal"; break;
        case NSProcessInfoThermalStateFair:     state = @"fair"; break;
        case NSProcessInfoThermalStateSerious:  state = @"serious"; break;
        case NSProcessInfoThermalStateCritical: state = @"critical"; break;
        default: break;
    }
    return @{@"state": state, @"raw": @(value)};
}

NSDictionary<NSString *, NSDictionary *> *SMSystemCounters(BOOL includeMemory, BOOL includeDisk) {
    // 同一轮 Mach 查询共用一份发送权，每轮释放，长期驻留不会积累端口引用。
    host_t host = mach_host_self();
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithObject:SMReadCPU(host) forKey:@"cpuTicks"];
    if (includeMemory) result[@"memory"] = SMReadMemory(host);
    mach_port_deallocate(mach_task_self(), host);
    if (includeDisk) result[@"disk"] = SMReadDisk();
    return result;
}

NSDictionary<NSString *, NSDictionary *> *SMSystemSample(void) {
    // 验证程序的每条记录需要所有原始字段，调用此入口始终取得完整的当次采样。
    NSMutableDictionary *record = [SMSystemCounters(YES, YES) mutableCopy];
    record[@"thermal"] = SMReadThermal();
    return record;
}
