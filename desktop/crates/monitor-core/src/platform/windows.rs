//! Windows 计数来源：只调用普通用户可用的 Win32 接口，不需要管理员权限。
//!
//! 本文件在 macOS 上只做类型检查（`cargo check --target x86_64-pc-windows-msvc`），
//! 实际读数须在 Windows 机器上按需求目录 03 验证。

use crate::{CounterSource, CpuTicks, DiskReading, MemoryReading, NetworkReading, ThermalReading};
use windows::Win32::Foundation::{ERROR_NETWORK_UNREACHABLE, FILETIME, NO_ERROR};
use windows::Win32::NetworkManagement::IpHelper::{GetBestInterfaceEx, GetIfEntry2, MIB_IF_ROW2};
use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
use windows::Win32::Networking::WinSock::{AF_INET, IN_ADDR, IN_ADDR_0, SOCKADDR, SOCKADDR_IN};
use windows::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
use windows::Win32::System::SystemInformation::{GetSystemWindowsDirectoryW, GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows::Win32::System::Threading::GetSystemTimes;
use windows::core::PCWSTR;

#[derive(Default)]
pub struct SystemSource;

impl SystemSource {
    pub fn new() -> Self {
        Self
    }
}

fn filetime(value: FILETIME) -> u64 {
    (u64::from(value.dwHighDateTime) << 32) | u64::from(value.dwLowDateTime)
}

impl CounterSource for SystemSource {
    fn cpu(&mut self) -> Option<CpuTicks> {
        let (mut idle, mut kernel, mut user) = (FILETIME::default(), FILETIME::default(), FILETIME::default());
        unsafe { GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user)) }.ok()?;
        let idle = filetime(idle);
        // 内核时间包含空闲时间，扣除后才是内核忙碌时间。
        let kernel_busy = filetime(kernel).checked_sub(idle)?;
        Some(CpuTicks {
            busy: vec![filetime(user), kernel_busy],
            idle: vec![idle],
        })
    }

    fn memory(&mut self) -> Option<MemoryReading> {
        let mut status = MEMORYSTATUSEX {
            dwLength: size_of::<MEMORYSTATUSEX>() as u32,
            ..Default::default()
        };
        unsafe { GlobalMemoryStatusEx(&mut status) }.ok()?;
        let total = status.ullTotalPhys;
        let used = total.checked_sub(status.ullAvailPhys)?;
        (total > 0).then_some(MemoryReading { used, total })
    }

    fn disk(&mut self) -> Option<DiskReading> {
        // 取 Windows 目录所在盘的根目录，如 C:\。
        let mut buffer = [0u16; 260];
        let length = unsafe { GetSystemWindowsDirectoryW(Some(&mut buffer)) } as usize;
        if length < 3 || length >= buffer.len() {
            return None;
        }
        let mut root: Vec<u16> = buffer[..3].to_vec();
        root.push(0);
        let (mut available, mut total) = (0u64, 0u64);
        unsafe { GetDiskFreeSpaceExW(PCWSTR(root.as_ptr()), Some(&mut available), Some(&mut total), None) }.ok()?;
        (total > 0 && available <= total).then_some(DiskReading { available, total })
    }

    fn network(&mut self) -> NetworkReading {
        // 只查询路由表选出默认出口网卡，不会发出任何网络流量。
        let destination = SOCKADDR_IN {
            sin_family: AF_INET,
            sin_port: 0,
            sin_addr: IN_ADDR {
                S_un: IN_ADDR_0 {
                    S_addr: u32::from_ne_bytes([1, 1, 1, 1]),
                },
            },
            sin_zero: [0; 8],
        };
        let mut index = 0u32;
        let result = unsafe { GetBestInterfaceEx(&destination as *const SOCKADDR_IN as *const SOCKADDR, &mut index) };
        if result == ERROR_NETWORK_UNREACHABLE.0 {
            return NetworkReading::Offline;
        }
        if result != NO_ERROR.0 {
            return NetworkReading::Unavailable(format!("查询默认网卡失败（{result}）"));
        }
        let mut row = MIB_IF_ROW2 {
            InterfaceIndex: index,
            ..Default::default()
        };
        if unsafe { GetIfEntry2(&mut row) }.is_err() {
            return NetworkReading::Unavailable("读取网卡计数失败".into());
        }
        if row.OperStatus != IfOperStatusUp {
            return NetworkReading::Offline;
        }
        // 网卡身份用 LUID，重新插拔或切换网卡时与上一次样本不同，差分规则会重建基线。
        let interface = format!("{:016x}", unsafe { row.InterfaceLuid.Value });
        NetworkReading::Online {
            interface,
            received: row.InOctets,
            sent: row.OutOctets,
        }
    }

    fn thermal(&mut self) -> ThermalReading {
        // 普通用户权限下没有可靠的温度接口，见技术方案 §4.3。
        ThermalReading::Unavailable
    }
}
