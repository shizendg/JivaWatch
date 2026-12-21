// 接口身份和链路状态由系统配置提供，避免按名称前缀误收 VPN 或桥接流量。
#import "NetworkMetrics.h"
#import <SystemConfiguration/SystemConfiguration.h>
// 路由消息的版本、长度及计数字段使用本机 SDK 的定义，以兼容不同架构。
#import <sys/socket.h>
#import <sys/sysctl.h>
#import <net/if.h>
#import <net/route.h>
#import <errno.h>
#import <limits.h>
#import <string.h>
#import <os/lock.h>

// 读不到计数时保留具体原因，调用方应显示缺样并重建基线，不能把失败换成零速。
static NSDictionary *SMNetworkUnavailable(NSString *reason) {
    return @{@"state": @"unavailable", @"reason": reason};
}

// 按索引只查询目标接口的链路层记录，避免解析地址或累计多个接口上的同一份流量。
static NSDictionary *SMReadNetworkCounters(NSString *name) {
    unsigned int index = if_nametoindex(name.UTF8String);
    if (!index || index > INT_MAX) {
        return SMNetworkUnavailable(@"接口已变动，无法按名称定位计数器");
    }
    int mib[] = { CTL_NET, PF_ROUTE, 0, AF_LINK, NET_RT_IFLIST2, (int)index };
    // 查询长度和读取之间可能出现接口地址变更，仅在缓冲区不足时重新测量一次。
    for (int attempt = 0; ; attempt++) {
        size_t length = 0;
        if (sysctl(mib, 6, NULL, &length, NULL, 0) != 0) {
            return SMNetworkUnavailable([NSString stringWithFormat:@"查询接口计数长度失败（errno %d）", errno]);
        }
        if (length < sizeof(struct if_msghdr2)) {
            return SMNetworkUnavailable(@"接口已变动，未取得完整的计数记录");
        }
        NSMutableData *buffer = [NSMutableData dataWithLength:length];
        if (sysctl(mib, 6, buffer.mutableBytes, &length, NULL, 0) != 0) {
            int error = errno;
            if (attempt == 0 && (error == ENOMEM || error == ENOBUFS)) continue;
            return SMNetworkUnavailable([NSString stringWithFormat:@"读取接口计数失败（errno %d）", error]);
        }
        // 指定单个索引时，接口信息位于地址记录之前。只复制固定头，忽略其后的地址内容。
        struct if_msghdr2 message;
        if (length < sizeof(message) || length > buffer.length) {
            return SMNetworkUnavailable(@"接口计数记录长度发生变化");
        }
        memcpy(&message, buffer.bytes, sizeof(message));
        if (message.ifm_version != RTM_VERSION || message.ifm_type != RTM_IFINFO2 ||
            message.ifm_msglen < sizeof(message) || message.ifm_msglen > length ||
            message.ifm_index != index || !(message.ifm_flags & IFF_UP)) {
            return SMNetworkUnavailable(@"接口已切换或返回的计数记录无效");
        }
        // 字段宽 64 位，部分内核会对普通应用的数值取整并截断高位。调用方需在计数回退时重新取样。
        return @{@"state": @"online", @"interface": name,
                 @"receivedBytes": @(message.ifm_data.ifi_ibytes), @"sentBytes": @(message.ifm_data.ifi_obytes)};
    }
}

// 枚举物理接口要走 IOKit 匹配，代价远高于读取计数。结果按系统登记的接口清单缓存，清单变化时才重新枚举。
static NSDictionary<NSString *, NSString *> *SMCachedLinkKeys;
static NSArray *SMCachedInterfaceList;
static os_unfair_lock SMLinkKeysLock = OS_UNFAIR_LOCK_INIT;

// 只收 Wi-Fi 与以太网，返回接口名到链路状态键的映射；枚举失败时返回 nil。
static NSDictionary<NSString *, NSString *> *SMEnumerateLinkKeys(void) {
    NSArray *interfaces = CFBridgingRelease(SCNetworkInterfaceCopyAll());
    if (!interfaces) return nil;
    NSMutableDictionary<NSString *, NSString *> *linkKeys = [NSMutableDictionary dictionary];
    for (id entry in interfaces) {
        SCNetworkInterfaceRef interface = (__bridge SCNetworkInterfaceRef)entry;
        NSString *type = (__bridge NSString *)SCNetworkInterfaceGetInterfaceType(interface);
        if (![type isEqualToString:(__bridge NSString *)kSCNetworkInterfaceTypeEthernet] &&
            ![type isEqualToString:(__bridge NSString *)kSCNetworkInterfaceTypeIEEE80211]) continue;
        NSString *name = (__bridge NSString *)SCNetworkInterfaceGetBSDName(interface);
        if (!name.length) continue;
        linkKeys[name] = CFBridgingRelease(SCDynamicStoreKeyCreateNetworkInterfaceEntity(
            NULL, kSCDynamicStoreDomainState, (__bridge CFStringRef)name, kSCEntNetLink));
    }
    return linkKeys;
}

NSDictionary<NSString *, id> *SMNetworkSample(void) {
    // 系统接口清单与主接口、链路状态在同一次查询取得；清单与缓存不一致（热插拔、新增网卡）时重新枚举再查一次，
    // 因此不会把已经失效的物理接口当作当前接口，也不会漏掉新接入的接口。
    NSString *ipv4Key = CFBridgingRelease(SCDynamicStoreKeyCreateNetworkGlobalEntity(NULL, kSCDynamicStoreDomainState, kSCEntNetIPv4));
    NSString *ipv6Key = CFBridgingRelease(SCDynamicStoreKeyCreateNetworkGlobalEntity(NULL, kSCDynamicStoreDomainState, kSCEntNetIPv6));
    NSString *listKey = CFBridgingRelease(SCDynamicStoreKeyCreateNetworkInterface(NULL, kSCDynamicStoreDomainState));
    os_unfair_lock_lock(&SMLinkKeysLock);
    NSDictionary<NSString *, NSString *> *linkKeys = SMCachedLinkKeys;
    NSArray *knownList = SMCachedInterfaceList;
    os_unfair_lock_unlock(&SMLinkKeysLock);

    NSDictionary *snapshot = nil;
    for (int attempt = 0; attempt < 2; attempt++) {
        NSArray *keys = [(linkKeys.allValues ?: @[]) arrayByAddingObjectsFromArray:@[ipv4Key, ipv6Key, listKey]];
        snapshot = CFBridgingRelease(SCDynamicStoreCopyMultiple(NULL, (__bridge CFArrayRef)keys, NULL));
        if (!snapshot) return SMNetworkUnavailable(@"无法读取主接口和物理链路状态");
        NSArray *list = snapshot[listKey][(__bridge NSString *)kSCDynamicStorePropNetInterfaces];
        if (linkKeys && knownList && [list isEqual:knownList]) break;
        if (attempt == 1) break;
        linkKeys = SMEnumerateLinkKeys();
        if (!linkKeys) return SMNetworkUnavailable(@"无法枚举系统网络接口");
        knownList = list;
        os_unfair_lock_lock(&SMLinkKeysLock);
        SMCachedLinkKeys = linkKeys;
        SMCachedInterfaceList = list;
        os_unfair_lock_unlock(&SMLinkKeysLock);
    }
    if (!linkKeys.count) return SMNetworkUnavailable(@"未枚举到受监控的 Wi-Fi 或以太网接口");

    // 双协议主接口不同时优先 IPv4，IPv6-only 机器仍可选中自己的主接口。主路由属于隧道时继续查物理链路。
    BOOL hasPrimaryRoute = NO;
    for (NSString *key in @[ipv4Key, ipv6Key]) {
        NSString *name = snapshot[key][(__bridge NSString *)kSCDynamicStorePropNetPrimaryInterface];
        if (!name.length) continue;
        hasPrimaryRoute = YES;
        NSString *linkKey = linkKeys[name];
        if (!linkKey) continue;
        NSNumber *active = snapshot[linkKey][(__bridge NSString *)kSCPropNetLinkActive];
        if (!active || active.boolValue) return SMReadNetworkCounters(name);
    }

    // 主路由可能经过 VPN。只有一条已确认活动的物理链路时可使用它，多条链路不猜测或求和。
    NSMutableArray<NSString *> *activeNames = [NSMutableArray array];
    BOOL missingLinkState = NO;
    for (NSString *name in linkKeys) {
        NSNumber *active = snapshot[linkKeys[name]][(__bridge NSString *)kSCPropNetLinkActive];
        if (!active) missingLinkState = YES;
        if (active.boolValue) [activeNames addObject:name];
    }
    if (activeNames.count == 1) return SMReadNetworkCounters(activeNames.firstObject);
    if (activeNames.count > 1) return SMNetworkUnavailable(@"多条物理链路均活动，无法确认当前主接口");
    if (hasPrimaryRoute || missingLinkState) return SMNetworkUnavailable(@"当前网络没有可确认的活动物理接口");
    return @{@"state": @"offline", @"reason": @"受监控的物理接口均已断开"};
}
