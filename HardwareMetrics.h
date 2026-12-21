// 应用与探针共用相同的只读硬件采集器，单项不可用不影响其他读数。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SMHardwareSample : NSObject
@property(nonatomic, readonly, nullable) NSNumber *gpuPercent;
@property(nonatomic, readonly, nullable) NSNumber *cpuTemperatureCelsius;
@property(nonatomic, readonly, nullable) NSNumber *gpuTemperatureCelsius;
// 数量未知返回 nil，明确无风扇返回空数组。每个物理序号对应一个 NSNumber 或 NSNull，0 表示停转。
@property(nonatomic, readonly, nullable, copy) NSArray *fanRPMs;
@end

// 每个实例持有自己的 SMC 连接和测点元数据，须在同一串行采样任务内复用。
@interface SMHardwareSampler : NSObject
// 返回当前各项读数，读取失败时保留空值，绝不沿用旧值。
- (SMHardwareSample *)sample;
@end

NS_ASSUME_NONNULL_END
