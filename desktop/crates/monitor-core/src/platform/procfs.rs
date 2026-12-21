//! Linux procfs 与 sysfs 文本的解析。纯函数，不读文件，可在任何平台上单元测试。

use crate::{CpuTicks, ThermalLevel};

/// 解析 `/proc/stat` 的汇总行：user nice system idle iowait irq softirq steal。
/// guest 已计入 user，不再重复相加；idle 与 iowait 记为空闲。
pub fn parse_cpu(stat: &str) -> Option<CpuTicks> {
    let line = stat.lines().find(|line| line.starts_with("cpu "))?;
    let values: Vec<u64> = line
        .split_whitespace()
        .skip(1)
        .map(str::parse)
        .collect::<Result<_, _>>()
        .ok()?;
    if values.len() < 4 {
        return None;
    }
    let field = |index: usize| values.get(index).copied().unwrap_or(0);
    Some(CpuTicks {
        busy: vec![field(0), field(1), field(2), field(5), field(6), field(7)],
        idle: vec![field(3), field(4)],
    })
}

/// 从 `/proc/meminfo` 取总量与可用量（单位 kB），返回 (已用, 总量) 字节。
pub fn parse_memory(meminfo: &str) -> Option<(u64, u64)> {
    let read = |key: &str| -> Option<u64> {
        let line = meminfo.lines().find(|line| line.starts_with(key))?;
        line[key.len()..].split_whitespace().next()?.parse::<u64>().ok()
    };
    let total = read("MemTotal:")?.checked_mul(1024)?;
    let available = read("MemAvailable:")?.checked_mul(1024)?;
    (total > 0 && available <= total).then_some((total - available, total))
}

/// 从 `/proc/net/route` 选出 IPv4 默认路由网卡，多条时取跃点数最小的一条。
pub fn default_route_interface(route: &str) -> Option<String> {
    route
        .lines()
        .skip(1)
        .filter_map(|line| {
            let fields: Vec<&str> = line.split_whitespace().collect();
            let (interface, destination, flags, metric, mask) = (
                fields.first()?,
                fields.get(1)?,
                fields.get(3)?,
                fields.get(6)?,
                fields.get(7)?,
            );
            let flags = u32::from_str_radix(flags, 16).ok()?;
            let up = flags & 0x1 != 0;
            (up && *destination == "00000000" && *mask == "00000000")
                .then(|| (metric.parse::<u64>().unwrap_or(u64::MAX), interface.to_string()))
        })
        .min()
        .map(|(_, interface)| interface)
}

/// 从 `/proc/net/ipv6_route` 选出 IPv6 默认路由网卡，用于仅有 IPv6 的网络。
pub fn default_route6_interface(route: &str) -> Option<String> {
    route
        .lines()
        .filter_map(|line| {
            let fields: Vec<&str> = line.split_whitespace().collect();
            let (destination, prefix, metric, interface) =
                (fields.first()?, fields.get(1)?, fields.get(5)?, fields.get(9)?);
            let default = destination.bytes().all(|b| b == b'0') && *prefix == "00";
            (default && *interface != "lo").then(|| {
                (
                    u64::from_str_radix(metric, 16).unwrap_or(u64::MAX),
                    interface.to_string(),
                )
            })
        })
        .min()
        .map(|(_, interface)| interface)
}

/// 从 `/proc/net/dev` 读取指定网卡的 (接收, 发送) 累计字节。
pub fn interface_bytes(dev: &str, interface: &str) -> Option<(u64, u64)> {
    dev.lines().skip(2).find_map(|line| {
        let (name, rest) = line.split_once(':')?;
        if name.trim() != interface {
            return None;
        }
        let fields: Vec<u64> = rest.split_whitespace().map(|v| v.parse().ok()).collect::<Option<_>>()?;
        Some((*fields.first()?, *fields.get(8)?))
    })
}

/// 一个 thermal zone 的当前温度与 trip 点，单位毫摄氏度。
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ThermalZone {
    pub temperature: i64,
    pub passive: Option<i64>,
    pub hot: Option<i64>,
    pub critical: Option<i64>,
}

/// 把一个 zone 映射为四级热状态；没有可用 trip 点时返回空，不猜测阈值。
///
/// - 达到 critical 前 5 °C 或 hot：危急
/// - 达到 passive（缺省为 critical 前 15 °C）：严重
/// - 达到 passive 前 10 °C：升高
/// - 其余：正常
///
/// 映射需在 deepin 真机上校准，见需求目录 04 的 4.3。
pub fn thermal_level(zone: &ThermalZone) -> Option<ThermalLevel> {
    let ceiling = match (zone.critical, zone.hot) {
        (Some(critical), Some(hot)) => hot.min(critical - 5_000),
        (Some(critical), None) => critical - 5_000,
        (None, Some(hot)) => hot,
        (None, None) => zone.passive? + 15_000,
    };
    let passive = zone.passive.unwrap_or(ceiling - 10_000);
    let t = zone.temperature;
    Some(if t >= ceiling {
        ThermalLevel::Critical
    } else if t >= passive {
        ThermalLevel::Serious
    } else if t >= passive - 10_000 {
        ThermalLevel::Fair
    } else {
        ThermalLevel::Nominal
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cpu_line_splits_busy_and_idle() {
        let stat = "cpu  100 5 50 800 20 3 2 1 0 0\ncpu0 50 2 25 400 10 1 1 0 0 0\n";
        let ticks = parse_cpu(stat).unwrap();
        assert_eq!(ticks.busy, vec![100, 5, 50, 3, 2, 1]);
        assert_eq!(ticks.idle, vec![800, 20]);
    }

    #[test]
    fn meminfo_uses_available() {
        let meminfo = "MemTotal:       16000000 kB\nMemFree:         1000000 kB\nMemAvailable:    6000000 kB\n";
        assert_eq!(parse_memory(meminfo), Some((10_000_000 * 1024, 16_000_000 * 1024)));
        assert_eq!(parse_memory("MemTotal: 10 kB\n"), None);
    }

    #[test]
    fn default_route_prefers_lowest_metric() {
        let route = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n\
                     wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0\n\
                     eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n\
                     eth0\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0\n";
        assert_eq!(default_route_interface(route).as_deref(), Some("eth0"));
        assert_eq!(default_route_interface("Iface\tDestination\n"), None);
    }

    #[test]
    fn ipv6_default_route() {
        let route = "00000000000000000000000000000000 00 00000000000000000000000000000000 00 fe800000000000000000000000000001 00000400 00000001 00000000 00000003 wlan0\n\
                     00000000000000000000000000000000 00 00000000000000000000000000000000 00 00000000000000000000000000000000 ffffffff 00000001 00000000 00200200 lo\n";
        assert_eq!(default_route6_interface(route).as_deref(), Some("wlan0"));
    }

    #[test]
    fn net_dev_reads_rx_and_tx_bytes() {
        let dev = "Inter-|   Receive                                                |  Transmit\n \
                   face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n    \
                   lo: 1000 10 0 0 0 0 0 0 1000 10 0 0 0 0 0 0\n  \
                   eth0: 123456 100 0 0 0 0 0 0 654321 90 0 0 0 0 0 0\n";
        assert_eq!(interface_bytes(dev, "eth0"), Some((123_456, 654_321)));
        assert_eq!(interface_bytes(dev, "wlan0"), None);
    }

    #[test]
    fn thermal_levels_follow_trip_points() {
        let zone = |temperature| ThermalZone {
            temperature,
            passive: Some(85_000),
            hot: None,
            critical: Some(105_000),
        };
        assert_eq!(thermal_level(&zone(60_000)), Some(ThermalLevel::Nominal));
        assert_eq!(thermal_level(&zone(76_000)), Some(ThermalLevel::Fair));
        assert_eq!(thermal_level(&zone(90_000)), Some(ThermalLevel::Serious));
        assert_eq!(thermal_level(&zone(101_000)), Some(ThermalLevel::Critical));
        assert_eq!(
            thermal_level(&ThermalZone {
                temperature: 50_000,
                ..Default::default()
            }),
            None
        );
    }
}
