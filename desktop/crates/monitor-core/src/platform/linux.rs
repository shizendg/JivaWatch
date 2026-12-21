//! Linux 计数来源：只读 procfs、sysfs 与 statvfs，不需要额外权限。

use super::procfs::{self, ThermalZone};
use crate::{CounterSource, CpuTicks, DiskReading, MemoryReading, NetworkReading, ThermalReading};
use std::ffi::CString;
use std::fs;
use std::path::Path;

#[derive(Default)]
pub struct SystemSource;

impl SystemSource {
    pub fn new() -> Self {
        Self
    }
}

fn read(path: impl AsRef<Path>) -> Option<String> {
    fs::read_to_string(path).ok()
}

/// 有 `device` 链接的网卡才是物理网卡；VPN、网桥和虚拟网卡没有。
fn is_physical(interface: &str) -> bool {
    Path::new("/sys/class/net").join(interface).join("device").exists()
}

fn is_up(interface: &str) -> bool {
    read(Path::new("/sys/class/net").join(interface).join("operstate")).is_some_and(|state| state.trim() == "up")
}

impl CounterSource for SystemSource {
    fn cpu(&mut self) -> Option<CpuTicks> {
        procfs::parse_cpu(&read("/proc/stat")?)
    }

    fn memory(&mut self) -> Option<MemoryReading> {
        let (used, total) = procfs::parse_memory(&read("/proc/meminfo")?)?;
        Some(MemoryReading { used, total })
    }

    fn disk(&mut self) -> Option<DiskReading> {
        let root = CString::new("/").ok()?;
        let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(root.as_ptr(), &mut stat) } != 0 {
            return None;
        }
        let block = stat.f_frsize as u64;
        let total = (stat.f_blocks as u64).checked_mul(block)?;
        let available = (stat.f_bavail as u64).checked_mul(block)?;
        (total > 0 && available <= total).then_some(DiskReading { available, total })
    }

    fn network(&mut self) -> NetworkReading {
        let primary = read("/proc/net/route")
            .and_then(|route| procfs::default_route_interface(&route))
            .or_else(|| read("/proc/net/ipv6_route").and_then(|route| procfs::default_route6_interface(&route)));

        // 默认路由经过 VPN 等虚拟网卡时，只有一条活动物理网卡才使用它；多条不猜测、不求和。
        let interface = match primary {
            Some(name) if is_physical(&name) => name,
            other => {
                let active: Vec<String> = fs::read_dir("/sys/class/net")
                    .into_iter()
                    .flatten()
                    .flatten()
                    .filter_map(|entry| entry.file_name().into_string().ok())
                    .filter(|name| is_physical(name) && is_up(name))
                    .collect();
                match active.as_slice() {
                    [only] => only.clone(),
                    [] if other.is_none() => return NetworkReading::Offline,
                    [] => return NetworkReading::Unavailable("当前路由没有可确认的物理网卡".into()),
                    _ => return NetworkReading::Unavailable("多条物理网卡均活动，无法确认当前网卡".into()),
                }
            }
        };
        match read("/proc/net/dev").and_then(|dev| procfs::interface_bytes(&dev, &interface)) {
            Some((received, sent)) => NetworkReading::Online {
                interface,
                received,
                sent,
            },
            None => NetworkReading::Unavailable("读不到网卡计数".into()),
        }
    }

    fn thermal(&mut self) -> ThermalReading {
        let Ok(entries) = fs::read_dir("/sys/class/thermal") else {
            return ThermalReading::Unavailable;
        };
        let level = entries
            .flatten()
            .filter(|entry| entry.file_name().to_string_lossy().starts_with("thermal_zone"))
            .filter_map(|entry| read_zone(&entry.path()))
            .filter_map(|zone| procfs::thermal_level(&zone))
            .max();
        level.map_or(ThermalReading::Unavailable, ThermalReading::Level)
    }
}

fn read_zone(path: &Path) -> Option<ThermalZone> {
    let number = |file: String| read(path.join(file)).and_then(|v| v.trim().parse::<i64>().ok());
    let mut zone = ThermalZone {
        temperature: number("temp".into())?,
        ..Default::default()
    };
    for index in 0..16 {
        let Some(kind) = read(path.join(format!("trip_point_{index}_type"))) else {
            break;
        };
        let Some(temp) = number(format!("trip_point_{index}_temp")).filter(|t| *t > 0) else {
            continue;
        };
        let slot = match kind.trim() {
            "passive" => &mut zone.passive,
            "hot" => &mut zone.hot,
            "critical" => &mut zone.critical,
            _ => continue,
        };
        *slot = Some(slot.map_or(temp, |existing: i64| existing.min(temp)));
    }
    Some(zone)
}
