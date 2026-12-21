//! 连续采样六次并逐行输出 JSON，对应 Mac 版 MetricsProbe，用于与系统工具对照。

use monitor_core::{Sampler, platform::SystemSource};
use std::time::{Duration, Instant};

fn main() {
    let start = Instant::now();
    let mut sampler = Sampler::new(SystemSource::new());
    for round in 0..6 {
        let began = Instant::now();
        let mut snapshot = sampler.collect(start.elapsed().as_secs_f64()).clone();
        let cost = began.elapsed();
        snapshot.history.clear();
        let json = serde_json::to_string(&snapshot).expect("快照可以序列化");
        println!(
            "{{\"round\":{round},\"costMicros\":{},\"snapshot\":{json}}}",
            cost.as_micros()
        );
        std::thread::sleep(Duration::from_secs(1).saturating_sub(began.elapsed()));
    }
}
