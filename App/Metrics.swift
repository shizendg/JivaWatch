// Foundation 读取热状态、单调时间和系统计数，Combine 将同一个快照分发给不同界面。
import Foundation
import Combine

// 时间以包含睡眠的单调秒数表示，空速率指示断点；用 0 会在图上凭空画出零流量。
struct TrafficPoint: Sendable {
    let time: TimeInterval
    let upload: Double?
    let download: Double?
}

// 快照只保存数值与接口状态，不保存网络地址。可选数值把采样未就绪与真实的零区分开。
struct MonitorSnapshot: Sendable {
    var cpu: Double?
    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var diskAvailable: UInt64?
    var diskTotal: UInt64?
    var thermal = "—"
    var networkState = "采样中"
    var upload: Double?
    var download: Double?
    var history: [TrafficPoint] = []
}

// Swift 的值类型可将已校验的原始计数留作下一次差分，无须跨线程共享 Foundation 容器。
private struct LinkCounters {
    let interface: String
    let received: UInt64
    let sent: UInt64

    init?(_ sample: [String: Any]) {
        guard sample["state"] as? String == "online",
              let interface = sample["interface"] as? String,
              let received = sample["receivedBytes"] as? NSNumber,
              let sent = sample["sentBytes"] as? NSNumber else { return nil }
        self.interface = interface
        self.received = received.uint64Value
        self.sent = sent.uint64Value
    }
}

// 同一个 actor 串行保管累计计数与趋势，慢速系统查询不会阻塞窗口，也不会与下一轮并发。
private actor SystemSampler {
    private let origin = ContinuousClock.now
    private var generation: UInt64?
    private var previousTime: TimeInterval?
    private var previousTicks: [UInt64]?
    private var previousLink: LinkCounters?
    private var nextMemory = 0.0
    private var nextDisk = 0.0
    private var values = MonitorSnapshot()

    // Mach 的四组计数需逐项单调，任何一项回退都要重建基线，以免回绕后呈现满载。
    private func busyPercent(previous: [UInt64]?, current: [UInt64]?) -> Double? {
        guard let previous, let current else { return nil }
        var deltas: [UInt64] = []
        for (before, after) in zip(previous, current) {
            guard after >= before else { return nil }
            deltas.append(after - before)
        }
        // 原始值是内核的四个 32 位计数，先扩展到 64 位再求和，最后一项固定对应 idle。
        let total = deltas.reduce(0, +)
        guard total > 0, let idle = deltas.last else { return nil }
        return 100 * Double(total - idle) / Double(total)
    }

    // 连续时钟不受改系统时间影响，且包含睡眠，可让超过一分钟的旧网络点自然退出图表。
    private func secondsSinceStart() -> TimeInterval {
        let elapsed = origin.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    func collect(generation requested: UInt64) -> MonitorSnapshot {
        if generation != requested {
            // 即使是短暂睡眠也需要断开前后基线，醒来后的首次容量查询也应忽略旧刷新期限。
            generation = requested
            previousTime = nil
            previousTicks = nil
            previousLink = nil
            nextMemory = 0
            nextDisk = 0
        }

        let started = secondsSinceStart()
        let readMemory = started >= nextMemory
        let readDisk = started >= nextDisk
        let system = SMSystemCounters(readMemory, readDisk)
        let network = SMNetworkSample() ?? [:]
        let now = secondsSinceStart()
        if readMemory {
            let memory = system["memory"]
            values.memoryUsed = (memory?["usedBytes"] as? NSNumber)?.uint64Value
            values.memoryTotal = (memory?["totalBytes"] as? NSNumber)?.uint64Value
            nextMemory = (floor(started / 2) + 1) * 2
        }
        if readDisk {
            let disk = system["disk"]
            values.diskAvailable = (disk?["availableBytes"] as? NSNumber)?.uint64Value
            values.diskTotal = (disk?["totalBytes"] as? NSNumber)?.uint64Value
            nextDisk = (floor(started / 30) + 1) * 30
        }

        let rawTicks = system["cpuTicks"]
        let ticks = ["user", "system", "nice", "idle"].compactMap {
            (rawTicks?[$0] as? NSNumber)?.uint64Value
        }
        let currentTicks = ticks.count == 4 ? ticks : nil
        let link = LinkCounters(network)
        let interval = previousTime.map { now - $0 } ?? 0
        // 定时器每秒读取一次，错过一个完整采样周期时留空，避免把较长时间的均值当作当前速度。
        let contiguous = interval > 0 && interval < 1.9
        values.cpu = contiguous ? busyPercent(previous: previousTicks, current: currentTicks) : nil
        values.upload = nil
        values.download = nil
        switch network["state"] as? String {
        case "offline": values.networkState = "网络未连接"
        case "online": values.networkState = link == nil ? "受监控接口不可用" : "采样中"
        default: values.networkState = "受监控接口不可用"
        }
        if contiguous, let link, let prior = previousLink, link.interface == prior.interface,
           link.received >= prior.received, link.sent >= prior.sent {
            values.download = Double(link.received - prior.received) / interval
            values.upload = Double(link.sent - prior.sent) / interval
            values.networkState = "已连接"
        }
        previousTime = now
        previousTicks = currentTicks
        previousLink = link
        values.history.removeAll { $0.time < now - 60 }
        values.history.append(TrafficPoint(time: now, upload: values.upload, download: values.download))
        return values
    }
}

// 应用持有唯一的 Store，关窗或隐藏菜单栏时只改变呈现，采样任务和最近一分钟历史继续累积。
@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var snapshot = MonitorSnapshot()
    private let sampler = SystemSampler()
    private var task: Task<Void, Never>?
    private var thermalChanges: AnyCancellable?
    private var generation: UInt64 = 0

    func start() {
        guard task == nil else { return }
        // 注册后再读取初值，启动期间到达的通知不会造成永久漏报。系统等级变化立即更新各视图。
        thermalChanges = NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateThermal() }
        updateThermal()
        let source = sampler
        task = Task { [weak self] in
            let clock = ContinuousClock()
            var deadline = clock.now
            while !Task.isCancelled {
                guard let request = self?.generation else { return }
                var result = await source.collect(generation: request)
                // 等待系统调用期间可能发生唤醒或收到新的热状态，旧结果不能覆盖主线程的新值。
                if let self, self.generation == request {
                    result.thermal = self.snapshot.thermal
                    self.snapshot = result
                }
                deadline = deadline.advanced(by: .seconds(1))
                if deadline <= clock.now { deadline = clock.now.advanced(by: .seconds(1)) }
                do { try await clock.sleep(until: deadline, tolerance: .milliseconds(80)) }
                catch { return }
            }
        }
    }

    func resetAfterWake() {
        // 已入队的旧采样可自然结束，代次检查会丢弃其结果。下一轮用醒来后的计数重建基线。
        generation &+= 1
        var fresh = snapshot
        fresh.cpu = nil
        fresh.upload = nil
        fresh.download = nil
        fresh.networkState = "采样中"
        snapshot = fresh
        updateThermal()
    }

    private func updateThermal() {
        let state: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: state = "正常"
        case .fair: state = "升高"
        case .serious: state = "严重"
        case .critical: state = "危急"
        @unknown default: state = "未知"
        }
        if snapshot.thermal != state { snapshot.thermal = state }
    }

    deinit { task?.cancel() }
}
