//! 差分与断档规则，对应 Mac 版 `SystemSampler`。时间由调用方传入，便于测试。

use crate::{CounterSource, CpuTicks, NetworkReading, NetworkState, Snapshot, ThermalReading, TrafficPoint};

/// 两次采样间隔达到该值即视为断档：定时器每秒一次，错过一个完整周期就不显示长时间均值。
const MAX_CONTIGUOUS_INTERVAL: f64 = 1.9;
const HISTORY_SECONDS: f64 = 60.0;
const MEMORY_PERIOD: f64 = 2.0;
const DISK_PERIOD: f64 = 30.0;
const THERMAL_PERIOD: f64 = 5.0;

#[derive(Clone, Debug)]
struct LinkCounters {
    interface: String,
    received: u64,
    sent: u64,
}

pub struct Sampler<S: CounterSource> {
    source: S,
    previous_time: Option<f64>,
    previous_ticks: Option<CpuTicks>,
    previous_link: Option<LinkCounters>,
    next_memory: f64,
    next_disk: f64,
    next_thermal: f64,
    values: Snapshot,
}

impl<S: CounterSource> Sampler<S> {
    pub fn new(source: S) -> Self {
        Self {
            source,
            previous_time: None,
            previous_ticks: None,
            previous_link: None,
            next_memory: 0.0,
            next_disk: 0.0,
            next_thermal: 0.0,
            values: Snapshot::default(),
        }
    }

    pub fn snapshot(&self) -> &Snapshot {
        &self.values
    }

    /// 采样一次。`now` 是单调时钟的秒数，用查询完成时刻计算网速间隔。
    pub fn collect(&mut self, now: f64) -> &Snapshot {
        if now >= self.next_memory {
            let memory = self.source.memory();
            self.values.memory_used = memory.map(|m| m.used);
            self.values.memory_total = memory.map(|m| m.total);
            self.next_memory = next_boundary(now, MEMORY_PERIOD);
        }
        if now >= self.next_disk {
            let disk = self.source.disk();
            self.values.disk_available = disk.map(|d| d.available);
            self.values.disk_total = disk.map(|d| d.total);
            self.next_disk = next_boundary(now, DISK_PERIOD);
        }
        if now >= self.next_thermal {
            self.values.thermal = self.source.thermal();
            self.next_thermal = next_boundary(now, THERMAL_PERIOD);
        }

        let ticks = self.source.cpu();
        let network = self.source.network();
        let interval = self.previous_time.map_or(0.0, |previous| now - previous);
        let contiguous = interval > 0.0 && interval < MAX_CONTIGUOUS_INTERVAL;

        self.values.cpu = if contiguous {
            busy_percent(self.previous_ticks.as_ref(), ticks.as_ref())
        } else {
            None
        };

        self.values.upload = None;
        self.values.download = None;
        let link = match &network {
            NetworkReading::Online {
                interface,
                received,
                sent,
            } => {
                self.values.network_state = NetworkState::Sampling;
                Some(LinkCounters {
                    interface: interface.clone(),
                    received: *received,
                    sent: *sent,
                })
            }
            NetworkReading::Offline => {
                self.values.network_state = NetworkState::Offline;
                None
            }
            NetworkReading::Unavailable(_) => {
                self.values.network_state = NetworkState::Unavailable;
                None
            }
        };
        if contiguous
            && let (Some(link), Some(prior)) = (&link, &self.previous_link)
            && link.interface == prior.interface
            && link.received >= prior.received
            && link.sent >= prior.sent
        {
            self.values.download = Some((link.received - prior.received) as f64 / interval);
            self.values.upload = Some((link.sent - prior.sent) as f64 / interval);
            self.values.network_state = NetworkState::Connected;
        }

        self.previous_time = Some(now);
        self.previous_ticks = ticks;
        self.previous_link = link;
        self.record_traffic(now);
        &self.values
    }

    /// 系统准备睡眠时调用：清空依赖差分的读数并断开曲线，唤醒后重建基线。
    pub fn suspend(&mut self, now: f64) {
        self.values.cpu = None;
        self.values.upload = None;
        self.values.download = None;
        self.values.network_state = NetworkState::Sampling;
        if !self.values.history.is_empty() {
            self.record_traffic(now);
        }
        self.previous_time = None;
        self.previous_ticks = None;
        self.previous_link = None;
    }

    /// 唤醒后立即重读内存、系统盘和热状态。
    pub fn resume(&mut self) {
        self.next_memory = 0.0;
        self.next_disk = 0.0;
        self.next_thermal = 0.0;
        self.values.thermal = ThermalReading::Pending;
    }

    /// 以当前时间裁剪整分钟，即使睡了很久，醒来时也不会短暂显示过期的峰值。
    fn record_traffic(&mut self, now: f64) {
        self.values.history.retain(|point| point.time >= now - HISTORY_SECONDS);
        self.values.history.push(TrafficPoint {
            time: now,
            upload: self.values.upload,
            download: self.values.download,
        });
    }
}

fn next_boundary(now: f64, period: f64) -> f64 {
    ((now / period).floor() + 1.0) * period
}

/// 各项计数逐项单调才计算；回退时返回空，以免回绕后呈现满载。
fn busy_percent(previous: Option<&CpuTicks>, current: Option<&CpuTicks>) -> Option<f64> {
    let (previous, current) = (previous?, current?);
    if previous.busy.len() != current.busy.len() || previous.idle.len() != current.idle.len() {
        return None;
    }
    let delta = |before: &[u64], after: &[u64]| -> Option<u64> {
        before
            .iter()
            .zip(after)
            .try_fold(0u64, |sum, (b, a)| a.checked_sub(*b).and_then(|d| sum.checked_add(d)))
    };
    let busy = delta(&previous.busy, &current.busy)?;
    let idle = delta(&previous.idle, &current.idle)?;
    let total = busy.checked_add(idle)?;
    (total > 0).then(|| 100.0 * busy as f64 / total as f64)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DiskReading, MemoryReading, ThermalLevel};
    use std::collections::VecDeque;

    /// 按顺序回放预设计数的假数据源。
    #[derive(Default)]
    struct Script {
        cpu: VecDeque<Option<CpuTicks>>,
        network: VecDeque<NetworkReading>,
        memory_reads: usize,
        disk_reads: usize,
    }

    impl CounterSource for Script {
        fn cpu(&mut self) -> Option<CpuTicks> {
            self.cpu.pop_front().flatten()
        }
        fn memory(&mut self) -> Option<MemoryReading> {
            self.memory_reads += 1;
            Some(MemoryReading { used: 4, total: 16 })
        }
        fn disk(&mut self) -> Option<DiskReading> {
            self.disk_reads += 1;
            Some(DiskReading {
                available: 100,
                total: 500,
            })
        }
        fn network(&mut self) -> NetworkReading {
            self.network.pop_front().unwrap_or(NetworkReading::Offline)
        }
        fn thermal(&mut self) -> ThermalReading {
            ThermalReading::Level(ThermalLevel::Nominal)
        }
    }

    fn ticks(busy: u64, idle: u64) -> Option<CpuTicks> {
        Some(CpuTicks {
            busy: vec![busy],
            idle: vec![idle],
        })
    }

    fn online(interface: &str, received: u64, sent: u64) -> NetworkReading {
        NetworkReading::Online {
            interface: interface.into(),
            received,
            sent,
        }
    }

    #[test]
    fn first_sample_has_no_rates() {
        let mut script = Script::default();
        script.cpu.push_back(ticks(10, 90));
        script.network.push_back(online("eth0", 1000, 500));
        let mut sampler = Sampler::new(script);
        let snapshot = sampler.collect(1.0);
        assert_eq!(snapshot.cpu, None);
        assert_eq!(snapshot.download, None);
        assert_eq!(snapshot.network_state, NetworkState::Sampling);
        assert_eq!(snapshot.memory_total, Some(16));
        assert_eq!(snapshot.disk_available, Some(100));
    }

    #[test]
    fn contiguous_samples_compute_cpu_and_rates() {
        let mut script = Script::default();
        script.cpu.extend([ticks(10, 90), ticks(40, 160)]);
        script
            .network
            .extend([online("eth0", 1000, 500), online("eth0", 3000, 1500)]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        let snapshot = sampler.collect(2.0);
        assert_eq!(snapshot.cpu, Some(30.0));
        assert_eq!(snapshot.download, Some(2000.0));
        assert_eq!(snapshot.upload, Some(1000.0));
        assert_eq!(snapshot.network_state, NetworkState::Connected);
    }

    #[test]
    fn long_gap_leaves_rates_empty() {
        let mut script = Script::default();
        script.cpu.extend([ticks(10, 90), ticks(40, 160)]);
        script
            .network
            .extend([online("eth0", 1000, 500), online("eth0", 3000, 1500)]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        let snapshot = sampler.collect(2.9);
        assert_eq!(snapshot.cpu, None);
        assert_eq!(snapshot.download, None);
        assert_eq!(snapshot.network_state, NetworkState::Sampling);
    }

    #[test]
    fn cpu_counter_rollback_rebuilds_baseline() {
        let mut script = Script::default();
        script.cpu.extend([ticks(50, 50), ticks(40, 60), ticks(50, 70)]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        assert_eq!(sampler.collect(2.0).cpu, None);
        assert_eq!(sampler.collect(3.0).cpu, Some(50.0));
    }

    #[test]
    fn interface_switch_shows_dash_until_two_samples() {
        let mut script = Script::default();
        script.network.extend([
            online("eth0", 1000, 1000),
            online("wlan0", 5000, 5000),
            online("wlan0", 6000, 5500),
        ]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        let switched = sampler.collect(2.0);
        assert_eq!(switched.download, None);
        assert_eq!(switched.network_state, NetworkState::Sampling);
        let recovered = sampler.collect(3.0);
        assert_eq!(recovered.download, Some(1000.0));
        assert_eq!(recovered.upload, Some(500.0));
    }

    #[test]
    fn offline_then_recovery() {
        let mut script = Script::default();
        script.network.extend([
            online("eth0", 1000, 1000),
            NetworkReading::Offline,
            online("eth0", 2000, 2000),
            online("eth0", 2600, 2100),
        ]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        assert_eq!(sampler.collect(2.0).network_state, NetworkState::Offline);
        assert_eq!(sampler.collect(3.0).download, None);
        assert_eq!(sampler.collect(4.0).download, Some(600.0));
    }

    #[test]
    fn network_counter_rollback_is_skipped() {
        let mut script = Script::default();
        script
            .network
            .extend([online("eth0", 5000, 5000), online("eth0", 10, 10)]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        assert_eq!(sampler.collect(2.0).download, None);
    }

    #[test]
    fn memory_and_disk_follow_their_periods() {
        let mut sampler = Sampler::new(Script::default());
        for second in 0..=31 {
            sampler.collect(second as f64);
        }
        // 内存在 0、2、4 … 30 秒读取，磁盘在 0、30 秒读取。
        assert_eq!(sampler.source.memory_reads, 16);
        assert_eq!(sampler.source.disk_reads, 2);
    }

    #[test]
    fn history_keeps_last_minute() {
        let mut sampler = Sampler::new(Script::default());
        for second in 0..100 {
            sampler.collect(second as f64);
        }
        let history = &sampler.snapshot().history;
        assert_eq!(history.first().unwrap().time, 39.0);
        assert_eq!(history.last().unwrap().time, 99.0);
    }

    #[test]
    fn suspend_breaks_curve_and_rebuilds_baseline() {
        let mut script = Script::default();
        script.network.extend([
            online("eth0", 0, 0),
            online("eth0", 100, 100),
            online("eth0", 200, 200),
            online("eth0", 300, 300),
        ]);
        let mut sampler = Sampler::new(script);
        sampler.collect(1.0);
        assert_eq!(sampler.collect(2.0).download, Some(100.0));
        sampler.suspend(2.5);
        let gap = sampler.snapshot().history.last().copied().unwrap();
        assert_eq!((gap.time, gap.download), (2.5, None));
        sampler.resume();
        // 唤醒后第一个样本只建立基线，第二个才恢复速率。
        assert_eq!(sampler.collect(40.0).download, None);
        assert_eq!(sampler.collect(41.0).download, Some(100.0));
        assert_eq!(sampler.snapshot().thermal, ThermalReading::Level(ThermalLevel::Nominal));
    }

    #[test]
    fn snapshot_serializes_for_the_ui() {
        let snapshot = Snapshot {
            thermal: ThermalReading::Level(ThermalLevel::Serious),
            ..Snapshot::default()
        };
        let json = serde_json::to_value(&snapshot).unwrap();
        assert_eq!(json["thermal"]["state"], "level");
        assert_eq!(json["thermal"]["level"], "serious");
        assert_eq!(json["networkState"], "sampling");
        assert!(json["cpu"].is_null());
    }
}
