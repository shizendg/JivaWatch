// 独立回归，不启动界面、不采集硬件、不修改系统登录项。在仓库根目录执行以下命令。
// mkdir -p .build/native-tests
// for name in HardwareMetrics SystemMetrics NetworkMetrics; do xcrun clang -fobjc-arc -c "$name.m" -o ".build/native-tests/$name.o"; done
// xcrun swiftc -swift-version 5 -import-objc-header App/MetricsBridge.h App/Localization.swift App/Metrics.swift App/Settings.swift Tests/MonitorLogicTests.swift .build/native-tests/*.o -framework IOKit -framework SystemConfiguration -o .build/native-tests/monitor-tests
// .build/native-tests/monitor-tests
import Foundation

@main
@MainActor
enum MonitorLogicTests {
    static func main() {
        // 每次使用独立的测试偏好域，不读写 JivaWatch 的应用偏好。
        let suite = "JivaWatch.MonitorLogicTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("无法建立测试偏好域") }
        defer { defaults.removePersistentDomain(forName: suite) }
        verifyRules(defaults)
        verifyIndividualFans(defaults)
        defaults.removePersistentDomain(forName: suite)
        verifyMigration(defaults)
        defaults.removePersistentDomain(forName: suite)
        verifyMenuOrder(defaults)
        verifyReadings()
        verifyInterruptions()
        print("八项读数、菜单栏排序、告警边界、偏好迁移和中断处理通过")
    }

    // 覆盖逐项独立开关、边界、颜色、关闭后记忆及新装默认值。
    private static func verifyRules(_ defaults: UserDefaults) {
        let settings = MonitorSettings(defaults: defaults)
        precondition(MenuMetric.allCases == [.cpu, .gpu, .memory, .disk, .cpuTemperature, .gpuTemperature, .fan, .network])
        precondition(settings.menuVisible && MenuMetric.allCases.allSatisfy(settings.enabled))
        precondition(MenuMetric.alertMetrics == MenuMetric.allCases.dropLast().map { $0 })
        precondition(defaults.object(forKey: "menuMetrics") == nil)
        settings.setAlertEnabled(true, for: .network)
        precondition(!settings.isAlertEnabled(.network) && MenuMetric.network.parseThreshold("10") == nil)
        for metric in MenuMetric.alertMetrics {
            let maximum: Int
            switch metric {
            case .fan: maximum = 20000
            case .cpuTemperature, .gpuTemperature: maximum = 130
            default: maximum = 100
            }
            let initial = metric == .fan ? 5000 : 90
            precondition(!settings.isAlertEnabled(metric))
            precondition(settings.threshold(for: metric) == initial && settings.rgb(for: metric) == 0xFF453A)
            precondition(metric.parseThreshold("1") == 1 && metric.parseThreshold(String(maximum)) == maximum)
            for invalid in ["", "0", "-1", "1.5", "x", " 90", String(maximum + 1)] {
                precondition(metric.parseThreshold(invalid) == nil)
            }
            settings.setAlertEnabled(true, for: metric)
            precondition(!settings.isHigh(metric, snapshot: MonitorSnapshot()))
            settings.setThreshold(1, for: metric)
            precondition(settings.threshold(for: metric) == 1)
            settings.setThreshold(maximum, for: metric)
            settings.setThreshold(maximum + 1, for: metric)
            settings.setThreshold(0, for: metric)
            precondition(settings.threshold(for: metric) == maximum)
            settings.setThreshold(initial, for: metric)
        }

        var sample = MonitorSnapshot()
        sample.cpu = 89.49
        sample.memoryUsed = 179
        sample.memoryTotal = 200
        sample.diskAvailable = 21
        sample.diskTotal = 200
        sample.updateHardware(gpu: 89.5, cpuTemperature: 90, gpuTemperature: 89.4, fanRPMs: [NSNull(), 4999.5, 0])
        let high = MenuMetric.alertMetrics.filter { settings.isHigh($0, snapshot: sample) }
        precondition(high == [.gpu, .memory, .disk, .cpuTemperature, .fan])
        precondition(sample.readout(for: .gpu) == "90%" && sample.readout(for: .disk) == "90%")
        precondition(sample.readout(for: .cpuTemperature) == "90 °C" && sample.readout(for: .cpuTemperature, compact: true) == "90°")
        precondition(sample.readout(for: .fan) == "5000 RPM" && sample.readout(for: .fan, compact: true) == "5000")
        settings.setThreshold(3210, for: .fan)
        settings.setRGB(0x012345, for: .fan)
        settings.setAlertEnabled(false, for: .fan)
        settings.setRGB(0x654321, for: .fan)
        settings.setThreshold(1, for: .fan)
        let restored = MonitorSettings(defaults: defaults)
        precondition(!restored.isHigh(.fan, snapshot: sample))
        precondition(restored.threshold(for: .fan) == 3210 && restored.rgb(for: .fan) == 0x012345)
        precondition(restored.isAlertEnabled(.gpu) && restored.rgb(for: .gpu) == 0xFF453A)
    }

    // 菜单栏和标题取最高转速，卡片中的每一列只用自身的显示值。
    private static func verifyIndividualFans(_ defaults: UserDefaults) {
        let settings = MonitorSettings(defaults: defaults)
        settings.setAlertEnabled(true, for: .fan)
        settings.setThreshold(2400, for: .fan)
        var sample = MonitorSnapshot()
        func check(_ speeds: [Any], _ expected: [Bool]) {
            sample.updateHardware(gpu: nil, cpuTemperature: nil, gpuTemperature: nil, fanRPMs: speeds)
            let alerts = speeds.indices.map { settings.isHigh(.fan, displayedValue: sample.fanSpeed(at: $0)) }
            precondition(alerts == expected)
            precondition(settings.isHigh(.fan, snapshot: sample) == expected.contains(true))
        }
        check([2323, 2534], [false, true])
        check([2400, NSNull()], [true, false])
        check([0, 2399.49], [false, false])
        check([2399.5, 0], [true, false])
        check([NSNull(), 2600], [false, true])
        check([2550, 2600], [true, true])
        settings.setAlertEnabled(false, for: .fan)
        check([2550, 2600], [false, false])
    }

    // 旧字段只影响原有指标，显式关闭优先，旧等级及其颜色不能套用到摄氏温度。
    private static func verifyMigration(_ defaults: UserDefaults) {
        defaults.set(false, forKey: "menuVisible")
        defaults.set(["disk", "cpu", "thermal", "obsolete"], forKey: "menuMetrics")
        defaults.set(["cpu": 75, "memory": 60, "disk": 101, "thermal": 2], forKey: "loadThresholds")
        defaults.set(["cpu": 0x101010, "thermal": 0x123456], forKey: "loadColorsRGB")
        defaults.set(["thermal": true, "memory": false], forKey: "loadAlertsEnabled")
        let settings = MonitorSettings(defaults: defaults)
        precondition(!settings.menuVisible)
        precondition(MenuMetric.allCases.filter(settings.enabled) == [.cpu, .disk, .cpuTemperature, .gpuTemperature])
        precondition(MenuMetric.alertMetrics.filter(settings.isAlertEnabled) == [.cpu])
        precondition(settings.threshold(for: .cpu) == 75 && settings.rgb(for: .cpu) == 0x101010)
        precondition(settings.threshold(for: .memory) == 60 && settings.threshold(for: .disk) == 90)
        for metric in [MenuMetric.cpuTemperature, .gpuTemperature] {
            precondition(settings.threshold(for: metric) == 90 && settings.rgb(for: metric) == 0xFF453A)
        }
        settings.setEnabled(.cpuTemperature, false)
        let restored = MonitorSettings(defaults: defaults)
        precondition(MenuMetric.allCases.filter(restored.enabled) == [.cpu, .disk, .gpuTemperature])
        defaults.set(["network"], forKey: "menuMetrics")
        precondition(MenuMetric.allCases.filter(MonitorSettings(defaults: defaults).enabled) == [.network])
        defaults.set([String](), forKey: "menuMetrics")
        precondition(MenuMetric.allCases.filter(MonitorSettings(defaults: defaults).enabled).isEmpty)
    }

    // 菜单栏列与读屏共用可见顺序，重排、隐藏和重启均不能改变告警顺序或用户的规则。
    private static func verifyMenuOrder(_ defaults: UserDefaults) {
        let original = MonitorSettings(defaults: defaults)
        precondition(original.menuOrder == MenuMetric.allCases && original.visibleMenuMetrics == MenuMetric.allCases)
        original.moveMenuMetric(.cpu, to: -1)
        original.moveMenuMetric(.network, to: original.menuOrder.count)
        original.moveMenuMetric(.gpu, to: 1)
        precondition(defaults.object(forKey: "menuMetricOrder") == nil)

        defaults.set(["thermal", "disk", "network"], forKey: "menuMetrics")
        let upgraded = MonitorSettings(defaults: defaults)
        precondition(upgraded.visibleMenuMetrics == [.disk, .cpuTemperature, .gpuTemperature, .network])
        upgraded.menuVisible = false
        upgraded.setAlertEnabled(true, for: .disk)
        upgraded.setThreshold(72, for: .disk)
        upgraded.setRGB(0xABCDEF, for: .disk)
        upgraded.moveMenuMetric(.network, to: 0)
        upgraded.moveMenuMetric(.fan, to: 1)
        precondition(upgraded.menuOrder == [.network, .fan, .cpu, .gpu, .memory, .disk, .cpuTemperature, .gpuTemperature])
        precondition(upgraded.visibleMenuMetrics == [.network, .disk, .cpuTemperature, .gpuTemperature])
        precondition(defaults.stringArray(forKey: "menuMetrics") == ["thermal", "disk", "network"])

        let restored = MonitorSettings(defaults: defaults)
        precondition(restored.menuOrder == upgraded.menuOrder && restored.visibleMenuMetrics == upgraded.visibleMenuMetrics)
        restored.setEnabled(.fan, true)
        precondition(restored.visibleMenuMetrics == [.network, .fan, .disk, .cpuTemperature, .gpuTemperature])
        restored.moveMenuMetric(.network, to: 5)
        precondition(restored.visibleMenuMetrics == [.fan, .disk, .network, .cpuTemperature, .gpuTemperature])
        restored.restoreMenuOrder()
        let reset = MonitorSettings(defaults: defaults)
        precondition(reset.menuOrder == MenuMetric.allCases)
        precondition(reset.visibleMenuMetrics == [.disk, .cpuTemperature, .gpuTemperature, .fan, .network])
        precondition(!reset.menuVisible && reset.isAlertEnabled(.disk))
        precondition(reset.threshold(for: .disk) == 72 && reset.rgb(for: .disk) == 0xABCDEF)
        precondition(MenuMetric.alertMetrics == [.cpu, .gpu, .memory, .disk, .cpuTemperature, .gpuTemperature, .fan])

        // 重复、未知及非字符串条目逐个跳过，缺失项按默认顺序放到末尾。
        defaults.set(["fan", 99, "unknown", "cpuTemperature", "fan", "thermal", "cpu"] as [Any], forKey: "menuMetricOrder")
        defaults.set([String](), forKey: "menuMetrics")
        let partial = MonitorSettings(defaults: defaults)
        precondition(partial.menuOrder == [.fan, .cpuTemperature, .cpu, .gpu, .memory, .disk, .gpuTemperature, .network])
        precondition(partial.visibleMenuMetrics.isEmpty)
        partial.restoreMenuOrder()
        precondition(partial.visibleMenuMetrics.isEmpty)
        defaults.set("invalid", forKey: "menuMetricOrder")
        precondition(MonitorSettings(defaults: defaults).menuOrder == MenuMetric.allCases)
    }

    // 缺值、无风扇、部分读取失败、停转与持续非零读数是不同状态。
    private static func verifyReadings() {
        var sample = MonitorSnapshot()
        sample.updateHardware(gpu: 0, cpuTemperature: 10, gpuTemperature: 130, fanRPMs: [0, NSNull()])
        precondition(sample.readout(for: .gpu) == "0%" && sample.fanRPMs == [0, nil])
        precondition(sample.readout(for: .fan) == "0 RPM")
        precondition(sample.readout(for: .cpuTemperature) == "10 °C" && sample.readout(for: .gpuTemperature) == "130 °C")
        sample.updateHardware(gpu: 101, cpuTemperature: .nan, gpuTemperature: .infinity,
                              fanRPMs: [NSNull(), -1, true, 20001, Double.nan])
        precondition(sample.fanRPMs == [nil, nil, nil, nil, nil])
        precondition(MenuMetric.alertMetrics.allSatisfy { sample.readout(for: $0) == "—" })
        sample.updateHardware(gpu: 99, cpuTemperature: 48, gpuTemperature: 44, fanRPMs: [])
        precondition(sample.fanRPMs == [] && sample.reading(for: .fan) == nil)
        sample.updateHardware(gpu: nil, cpuTemperature: nil, gpuTemperature: nil, fanRPMs: nil)
        precondition(sample.fanRPMs == nil && MenuMetric.alertMetrics.allSatisfy { sample.reading(for: $0) == nil })
        sample.memoryUsed = 1
        sample.memoryTotal = 0
        sample.diskAvailable = 101
        sample.diskTotal = 100
        precondition(sample.reading(for: .memory) == nil && sample.diskUsed == nil && sample.reading(for: .disk) == nil)
    }

    // 睡眠丢弃过期即时读数，保留历史断点；60 秒之前的记录不计入新窗口。
    private static func verifyInterruptions() {
        var sample = MonitorSnapshot()
        sample.cpu = 77
        sample.updateHardware(gpu: 45, cpuTemperature: 53, gpuTemperature: 50, fanRPMs: [1500])
        sample.networkState = .connected
        sample.upload = 123
        sample.download = 456
        sample.recordTraffic(at: 0)
        sample.interruptRates()
        precondition(sample.history.count == 2 && sample.history.last?.upload == nil && sample.history.last?.download == nil)
        precondition(sample.networkState == .sampling && sample.upload == nil && sample.download == nil)
        precondition(MenuMetric.alertMetrics.allSatisfy { sample.reading(for: $0) == nil } && sample.fanRPMs == nil)
        sample.recordTraffic(at: 120)
        precondition(sample.history.count == 1 && sample.history.first?.time == 120)
    }
}
