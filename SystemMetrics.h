// Foundation 统一提供可转成 JSON 的值，便于将应用内读数与系统工具离线对照。
#import <Foundation/Foundation.h>

// CPU 返回累计计数，让调用方按实际采样间隔差分。每项错误仅写入自己的子字典。
FOUNDATION_EXPORT NSDictionary<NSString *, NSDictionary *> * _Nonnull SMSystemSample(void);

// 常驻应用按不同周期读取内存和卷容量，跳过的字段不会触发系统调用，调用方可沿用上次结果。
FOUNDATION_EXPORT NSDictionary<NSString *, NSDictionary *> * _Nonnull SMSystemCounters(BOOL includeMemory, BOOL includeDisk);
