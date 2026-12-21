//! macOS 计数来源，仅供在 Mac 上开发和预览 Tauri 界面。
//!
//! 正式的 Mac 版仍是 Swift 应用（`App/`）。这里的网卡选择做了简化：取唯一有 IP 地址的
//! 活动 en 网卡，多张时取累计接收最多的一张；if_data 是 32 位计数，回绕时由差分规则丢弃该次样本。

use crate::{CounterSource, CpuTicks, DiskReading, MemoryReading, NetworkReading, ThermalReading};
use std::collections::{BTreeMap, BTreeSet};
use std::ffi::{CStr, CString};

#[derive(Default)]
pub struct SystemSource;

impl SystemSource {
    pub fn new() -> Self {
        Self
    }
}

unsafe extern "C" {
    fn mach_host_self() -> libc::mach_port_t;
    fn mach_port_deallocate(task: libc::mach_port_t, name: libc::mach_port_t) -> libc::kern_return_t;
    static mach_task_self_: libc::mach_port_t;
}

/// 每次查询取得的 host 发送权用后立即释放，常驻进程不会积累端口引用。
fn release(host: libc::mach_port_t) {
    unsafe { mach_port_deallocate(mach_task_self_, host) };
}

fn physical_memory() -> Option<u64> {
    let mut value: u64 = 0;
    let mut size = std::mem::size_of::<u64>();
    let name = CString::new("hw.memsize").ok()?;
    let result = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            (&mut value as *mut u64).cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    (result == 0 && value > 0).then_some(value)
}

impl CounterSource for SystemSource {
    fn cpu(&mut self) -> Option<CpuTicks> {
        let mut info: libc::host_cpu_load_info = unsafe { std::mem::zeroed() };
        let mut count = libc::HOST_CPU_LOAD_INFO_COUNT;
        let host = unsafe { mach_host_self() };
        let result = unsafe {
            libc::host_statistics(
                host,
                libc::HOST_CPU_LOAD_INFO,
                (&mut info as *mut libc::host_cpu_load_info).cast(),
                &mut count,
            )
        };
        release(host);
        if result != libc::KERN_SUCCESS {
            return None;
        }
        let ticks = info.cpu_ticks.map(u64::from);
        Some(CpuTicks {
            busy: vec![
                ticks[libc::CPU_STATE_USER as usize],
                ticks[libc::CPU_STATE_SYSTEM as usize],
                ticks[libc::CPU_STATE_NICE as usize],
            ],
            idle: vec![ticks[libc::CPU_STATE_IDLE as usize]],
        })
    }

    fn memory(&mut self) -> Option<MemoryReading> {
        let mut vm: libc::vm_statistics64 = unsafe { std::mem::zeroed() };
        let mut count = libc::HOST_VM_INFO64_COUNT;
        let host = unsafe { mach_host_self() };
        let result = unsafe {
            libc::host_statistics64(
                host,
                libc::HOST_VM_INFO64,
                (&mut vm as *mut libc::vm_statistics64).cast(),
                &mut count,
            )
        };
        release(host);
        if result != libc::KERN_SUCCESS {
            return None;
        }
        let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) } as u64;
        let total = physical_memory()?;
        // 与 Mac 版同口径：匿名页扣除可清除页，加上锁定页和压缩器占用页。
        let pages = (vm.internal_page_count as u64).checked_sub(vm.purgeable_count as u64)?
            + vm.wire_count as u64
            + vm.compressor_page_count as u64;
        let used = pages.checked_mul(page)?;
        (used <= total).then_some(MemoryReading { used, total })
    }

    fn disk(&mut self) -> Option<DiskReading> {
        let path = CString::new("/System/Volumes/Data").ok()?;
        let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(path.as_ptr(), &mut stat) } != 0 {
            return None;
        }
        let block = stat.f_frsize as u64;
        let total = (stat.f_blocks as u64).checked_mul(block)?;
        let available = (stat.f_bavail as u64).checked_mul(block)?;
        (total > 0 && available <= total).then_some(DiskReading { available, total })
    }

    fn network(&mut self) -> NetworkReading {
        let mut list: *mut libc::ifaddrs = std::ptr::null_mut();
        if unsafe { libc::getifaddrs(&mut list) } != 0 {
            return NetworkReading::Unavailable("无法枚举网络接口".into());
        }
        let mut counters = BTreeMap::new();
        let mut addressed = BTreeSet::new();
        let mut cursor = list;
        while !cursor.is_null() {
            let entry = unsafe { &*cursor };
            cursor = entry.ifa_next;
            let name = unsafe { CStr::from_ptr(entry.ifa_name) }.to_string_lossy().into_owned();
            let running = entry.ifa_flags & (libc::IFF_UP | libc::IFF_RUNNING) as u32
                == (libc::IFF_UP | libc::IFF_RUNNING) as u32;
            if !name.starts_with("en") || !running || entry.ifa_addr.is_null() {
                continue;
            }
            match i32::from(unsafe { (*entry.ifa_addr).sa_family }) {
                libc::AF_LINK if !entry.ifa_data.is_null() => {
                    let data = unsafe { &*(entry.ifa_data as *const libc::if_data) };
                    counters.insert(name, (u64::from(data.ifi_ibytes), u64::from(data.ifi_obytes)));
                }
                libc::AF_INET | libc::AF_INET6 => {
                    addressed.insert(name);
                }
                _ => {}
            }
        }
        unsafe { libc::freeifaddrs(list) };

        counters
            .into_iter()
            .filter(|(name, _)| addressed.contains(name))
            .max_by_key(|(_, (received, _))| *received)
            .map_or(NetworkReading::Offline, |(interface, (received, sent))| {
                NetworkReading::Online {
                    interface,
                    received,
                    sent,
                }
            })
    }

    fn thermal(&mut self) -> ThermalReading {
        // 系统热状态需要 Foundation 的 NSProcessInfo；开发预览不接入，显示不可用。
        ThermalReading::Unavailable
    }
}
