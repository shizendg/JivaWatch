// 串行采集硬件读数与系统计数，Combine 将同一个快照分发给不同界面。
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
    var gpu: Double?
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    // 外层 nil 表示未知，空数组表示无风扇。内层 nil 保留未读取到转速的物理序号。
    private(set) var fanRPMs: [Double?]?
    var networkState = NetworkState.sampling
    var upload: Double?
    var download: Double?
    var history: [TrafficPoint] = []

    // 每次完整覆盖四项硬件读数。NSNull 必须在原位置留下空值，不能把下一只风扇前移。
    mutating func updateHardware(gpu: Double?, cpuTemperature: Double?, gpuTemperature: Double?, fanRPMs: [Any]?) {
        self.gpu = gpu
        self.cpuTemperature = cpuTemperature
        self.gpuTemperature = gpuTemperature
        self.fanRPMs = fanRPMs?.map { entry in
            guard let number = entry as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  (0...20000).contains(number.doubleValue) else { return nil }
            return number.doubleValue
        }
    }

    // 以当前时间裁剪整分钟，即使睡了很久，醒来时也不会短暂显示过期的峰值。
    mutating func recordTraffic(at time: TimeInterval) {
        history.removeAll { $0.time < time - 60 }
        history.append(TrafficPoint(time: time, upload: upload, download: download))
    }

    // 清空即时硬件读数和依赖差分的读数，保留最近一次容量值；已画出的曲线须在此处显式断开。
    mutating func interruptRates() {
        cpu = nil
        updateHardware(gpu: nil, cpuTemperature: nil, gpuTemperature: nil, fanRPMs: nil)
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
    // 延迟到 actor 首次采样时创建，主线程构造采样任务时不接触硬件。
    private lazy var hardware = SMHardwareSampler()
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

        let sample = hardware.sample()
        values.updateHardware(gpu: sample.gpuPercent?.doubleValue,
                              cpuTemperature: sample.cpuTemperatureCelsius?.doubleValue,
                              gpuTemperature: sample.gpuTemperatureCelsius?.doubleValue,
                              fanRPMs: sample.fanRPMs)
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
        snapshot = fresh
        let source = SystemSampler(history: fresh.history)
        task = Task { [weak self] in
            let clock = ContinuousClock()
            var deadline = clock.now
            while !Task.isCancelled {
                let result = await source.collect()
                // 系统调用可能在取消之后才返回，旧任务不能覆盖唤醒后的快照。
                guard !Task.isCancelled else { return }
                if let self { self.snapshot = result } else { return }
                deadline = deadline.advanced(by: .seconds(1))
                if deadline <= clock.now { deadline = clock.now.advanced(by: .seconds(1)) }
                do { try await clock.sleep(until: deadline, tolerance: .milliseconds(80)) }
                catch { return }
            }
        }
    }

    deinit { task?.cancel() }
}
