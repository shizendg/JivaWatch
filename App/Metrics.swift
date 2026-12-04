// Foundation 读取热状态、单调时间和系统计数，Combine 将同一个快照分发给不同界面。
import Foundation
import Combine

// 所有采样任务共用一个包含睡眠的单调时钟，重建计数基线时仍能对齐睡前曲线。
private let samplingOrigin = ContinuousClock.now
private func secondsSinceStart() -> TimeInterval {
    let elapsed = samplingOrigin.duration(to: .now).components
    return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
}

// 时间以包含睡眠的单调秒数表示，空速率指示断点；用 0 会在图上凭空画出零流量。
struct TrafficPoint: Sendable {
    let time: TimeInterval
    let upload: Double?
    let download: Double?
}

/// 系统热压力的四个等级，rawValue 即设置里保存的阈值序号，顺序与 macOS 从低到高一致。
enum ThermalLevel: Int, CaseIterable, Sendable {
    case nominal, fair, serious, critical

    var title: String {
        switch self {
        case .nominal: return L10n.string("thermal.nominal")
        case .fair: return L10n.string("thermal.fair")
        case .serious: return L10n.string("thermal.serious")
        case .critical: return L10n.string("thermal.critical")
        }
    }
}

/// 读数只保存语义，界面按当前语言取词；切换语言后无需等下一次采样就能显示新文案。
enum ThermalReading: Equatable, Sendable {
    case pending
    case known(ThermalLevel)
    // 系统未来新增的枚举值保留为未知，与当前四个等级区分，也不参与阈值判断。
    case unknown

    var level: ThermalLevel? {
        if case .known(let level) = self { return level }
        return nil
    }

    var title: String {
        switch self {
        case .pending: return "—"
        case .known(let level): return level.title
        case .unknown: return L10n.string("thermal.unknown")
        }
    }
}

enum NetworkState: Equatable, Sendable {
    case sampling, offline, unavailable, connected

    var title: String {
        switch self {
        case .sampling: return L10n.string("network.state_sampling")
        case .offline: return L10n.string("network.state_offline")
        case .unavailable: return L10n.string("network.state_unavailable")
        case .connected: return L10n.string("network.state_connected")
        }
    }
}

// 快照只保存数值与接口状态，不保存网络地址。可选数值把采样未就绪与真实的零区分开。
struct MonitorSnapshot: Sendable {
    var cpu: Double?
    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var diskAvailable: UInt64?
    var diskTotal: UInt64?
    var thermal = ThermalReading.pending
    var networkState = NetworkState.sampling
    var upload: Double?
    var download: Double?
    var history: [TrafficPoint] = []

    // 以当前时间裁剪整分钟，即使睡了很久，醒来时也不会短暂显示过期的峰值。
    mutating func recordTraffic(at time: TimeInterval) {
        history.removeAll { $0.time < time - 60 }
        history.append(TrafficPoint(time: time, upload: upload, download: download))
    }

    // 清空依赖差分的读数，保留最近一次容量值；已画出的曲线须在此处显式断开。
    mutating func interruptRates() {
        cpu = nil
        upload = nil
        download = nil
        networkState = .sampling
        if !history.isEmpty { recordTraffic(at: secondsSinceStart()) }
    }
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

// 每段清醒时间独立保管累计计数，取消前已进入的同步系统调用只能更新其旧采样器。
private actor SystemSampler {
    private var previousTime: TimeInterval?
    private var previousTicks: [UInt64]?
    private var previousLink: LinkCounters?
    private var nextMemory = 0.0
    private var nextDisk = 0.0
    private var values = MonitorSnapshot()

    // 只继承已呈现的曲线；唤醒首轮立即重读内存和磁盘，再按原周期刷新。
    init(history: [TrafficPoint]) {
        values.history = history
    }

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

    // 查询完成的时刻用作网络计数的时间戳，容量读取较慢时也以实际间隔计算。
    func collect() -> MonitorSnapshot {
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
        case "offline": values.networkState = .offline
        case "online": values.networkState = link == nil ? .unavailable : .sampling
        default: values.networkState = .unavailable
        }
        if contiguous, let link, let prior = previousLink, link.interface == prior.interface,
           link.received >= prior.received, link.sent >= prior.sent {
            values.download = Double(link.received - prior.received) / interval
            values.upload = Double(link.sent - prior.sent) / interval
            values.networkState = .connected
        }
        previousTime = now
        previousTicks = currentTicks
        previousLink = link
        values.recordTraffic(at: now)
        return values
    }
}

// 应用持有唯一的 Store，关窗或隐藏菜单栏时只改变呈现，采样任务和最近一分钟历史继续累积。
@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var snapshot = MonitorSnapshot()
    private var task: Task<Void, Never>?
    private var thermalChanges: AnyCancellable?

    // 热状态观察只注册一次，睡眠期间暂停更新，唤醒时主动读取可以补回错过的变化。
    init() {
        thermalChanges = NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.task != nil else { return }
                let state = self.thermalState()
                if self.snapshot.thermal != state { self.snapshot.thermal = state }
            }
    }

    // 进入系统睡眠前停止计时器并立即发布空值，后台维护唤醒时不会继续更新菜单栏。
    func pauseForSleep() {
        guard let active = task else { return }
        active.cancel()
        task = nil
        var paused = snapshot
        paused.interruptRates()
        snapshot = paused
    }

    // 启动和系统唤醒都从新基线开始；单独收到唤醒通知时也要作废仍在运行的旧任务。
    func startSampling() {
        task?.cancel()
        var fresh = snapshot
        fresh.interruptRates()
        fresh.thermal = thermalState()
        snapshot = fresh
        let source = SystemSampler(history: fresh.history)
        task = Task { [weak self] in
            let clock = ContinuousClock()
            var deadline = clock.now
            while !Task.isCancelled {
                var result = await source.collect()
                // 系统调用可能在取消之后才返回；确认任务仍有效，再发布历史并保留最新的热状态。
                guard !Task.isCancelled else { return }
                if let self {
                    result.thermal = self.snapshot.thermal
                    self.snapshot = result
                } else { return }
                deadline = deadline.advanced(by: .seconds(1))
                if deadline <= clock.now { deadline = clock.now.advanced(by: .seconds(1)) }
                do { try await clock.sleep(until: deadline, tolerance: .milliseconds(80)) }
                catch { return }
            }
        }
    }

    // 系统未来若新增枚举值，保留未知态以便与当前的四个热等级区分。
    private func thermalState() -> ThermalReading {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .known(.nominal)
        case .fair: return .known(.fair)
        case .serious: return .known(.serious)
        case .critical: return .known(.critical)
        @unknown default: return .unknown
        }
    }

    deinit { task?.cancel() }
}
