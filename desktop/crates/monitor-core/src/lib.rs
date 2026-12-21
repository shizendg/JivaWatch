//! 诺娃监视器的跨平台采样核心。
//!
//! 平台层只负责读取系统累计计数（[`CounterSource`]），差分、断档与趋势规则集中在
//! [`Sampler`]，与 Mac 版 `App/Metrics.swift` 的口径保持一致，可在任何平台上单元测试。

pub mod platform;
mod sampler;

pub use sampler::Sampler;

use serde::Serialize;

/// CPU 累计计数。`busy` 与 `idle` 各项都应单调递增，任一项回退即重建基线。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CpuTicks {
    pub busy: Vec<u64>,
    pub idle: Vec<u64>,
}

/// 物理内存的已用与总量，单位字节。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MemoryReading {
    pub used: u64,
    pub total: u64,
}

/// 系统盘的可用与总量，单位字节。空间耗尽时零是有效值。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DiskReading {
    pub available: u64,
    pub total: u64,
}

/// 单个物理网卡的累计收发字节；只有连续两次属于同一网卡时才能换算速率。
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NetworkReading {
    Online {
        interface: String,
        received: u64,
        sent: u64,
    },
    /// 受监控的物理网卡均已断开。
    Offline,
    /// 读不到计数或无法确定当前网卡，原因只用于诊断输出。
    Unavailable(String),
}

/// 四级热状态，与 Mac 版的 nominal / fair / serious / critical 对应。
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum ThermalLevel {
    Nominal,
    Fair,
    Serious,
    Critical,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(tag = "state", content = "level", rename_all = "camelCase")]
pub enum ThermalReading {
    Pending,
    Level(ThermalLevel),
    Unavailable,
}

/// 界面显示的网络状态：采样中（尚无基线）、已连接、离线或不可用。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum NetworkState {
    Sampling,
    Connected,
    Offline,
    Unavailable,
}

/// 趋势中的一个点。速率为空表示断档，曲线在此断开。
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct TrafficPoint {
    pub time: f64,
    pub upload: Option<f64>,
    pub download: Option<f64>,
}

/// 推送给界面的快照。可选数值把「采样未就绪」与真实的零区分开，不含网络地址。
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub cpu: Option<f64>,
    pub memory_used: Option<u64>,
    pub memory_total: Option<u64>,
    pub disk_available: Option<u64>,
    pub disk_total: Option<u64>,
    pub thermal: ThermalReading,
    pub network_state: NetworkState,
    pub upload: Option<f64>,
    pub download: Option<f64>,
    pub history: Vec<TrafficPoint>,
}

impl Default for Snapshot {
    fn default() -> Self {
        Self {
            cpu: None,
            memory_used: None,
            memory_total: None,
            disk_available: None,
            disk_total: None,
            thermal: ThermalReading::Pending,
            network_state: NetworkState::Sampling,
            upload: None,
            download: None,
            history: Vec::new(),
        }
    }
}

/// 平台计数来源。每个方法只做一次系统查询，失败时返回 `None` 或不可用，不返回零。
pub trait CounterSource {
    fn cpu(&mut self) -> Option<CpuTicks>;
    fn memory(&mut self) -> Option<MemoryReading>;
    fn disk(&mut self) -> Option<DiskReading>;
    fn network(&mut self) -> NetworkReading;
    fn thermal(&mut self) -> ThermalReading;
}
