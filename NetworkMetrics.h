// 基础类型保持与其他采样模块一致，调用端可直接记录本次沙盒读数或失败原因。
#import <Foundation/Foundation.h>

// 返回单个物理接口的累计字节；只有连续两个 online 样本属于同一接口时才能换算速率。
FOUNDATION_EXPORT NSDictionary<NSString *, id> *SMNetworkSample(void);
