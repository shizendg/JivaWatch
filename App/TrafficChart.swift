// 用 SwiftUI 画布按设备像素缩放，窗口与菜单栏浮层均可直接绘制同一份本机历史。
import SwiftUI

// 时间轴采用样本的单调时钟，暂停和切换网卡留下的缺口不会被压缩成连续曲线。
struct TrafficChart: View {
    @ObservedObject private var language = AppLanguageStore.shared
    let history: [TrafficPoint]
    let height: CGFloat

    var body: some View {
        let end = history.last?.time ?? 0
        let points = history.filter { $0.time >= end - 60 && $0.time <= end }
        let upPeak = points.compactMap(\.upload).max()
        let downPeak = points.compactMap(\.download).max()
        let ceiling = scaleCeiling(peak: max(upPeak ?? 0, downPeak ?? 0))

        HStack(alignment: .top, spacing: 7) {
            VStack(spacing: 3) {
                Canvas { context, size in
                    let plot = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                    guard plot.width > 0, plot.height > 0 else { return }
                    var grid = Path()
                    for y in [plot.minY, plot.midY, plot.maxY] {
                        grid.move(to: CGPoint(x: plot.minX, y: y))
                        grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                    }
                    context.stroke(grid, with: .color(MonitorPalette.rule), lineWidth: 0.75)
                    draw(\.upload, points: points, context: context, plot: plot, end: end, ceiling: ceiling,
                         color: MonitorPalette.upload, dash: [])
                    draw(\.download, points: points, context: context, plot: plot, end: end, ceiling: ceiling,
                         color: MonitorPalette.download, dash: [4, 2])
                }
                .frame(height: height)
                HStack {
                    Text(L10n.string("chart.ago"))
                    Spacer()
                    Text(L10n.string("chart.now"))
                }
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(MonitorFormat.speed(ceiling))
                Spacer(minLength: 0)
                Text(MonitorFormat.speed(ceiling / 2))
                Spacer(minLength: 0)
                Text("0")
            }
            .frame(minWidth: 50, alignment: .trailing)
            .frame(height: height)
        }
        .font(.system(size: 9, design: .monospaced))
        .foregroundStyle(MonitorPalette.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string("chart.a11y"))
        .accessibilityValue(L10n.format("chart.a11y_value", MonitorFormat.speed(upPeak), MonitorFormat.speed(downPeak)))
        .help(L10n.string("chart.help"))
    }

    // 纵轴取刚好覆盖峰值的 1、2、5 或 10 倍刻度，空闲时也保留可读的零刻度。
    private func scaleCeiling(peak: Double) -> Double {
        // 字节速率以整数显示，空闲时使用 0、1、2 B/s 三档，避免中线取整后也显示为零。
        guard peak.isFinite, peak > 2 else { return 2 }
        let magnitude = pow(10, floor(log10(peak)))
        for multiple in [1.0, 2.0, 5.0, 10.0] {
            let candidate = multiple * magnitude
            if candidate >= peak { return candidate.isFinite ? candidate : peak }
        }
        return peak
    }

    // 第一个有效样本只画一个点；空值或明显晚到的样本会打断连接，真实的零仍落在横轴上。
    private func draw(_ key: KeyPath<TrafficPoint, Double?>, points: [TrafficPoint],
                      context: GraphicsContext, plot: CGRect, end: TimeInterval, ceiling: Double,
                      color: Color, dash: [CGFloat]) {
        var line = Path()
        var previousTime: TimeInterval?
        for sample in points {
            guard let speed = sample[keyPath: key], speed.isFinite, speed >= 0 else {
                previousTime = nil
                continue
            }
            let x = plot.minX + CGFloat((sample.time - end + 60) / 60) * plot.width
            let y = plot.maxY - CGFloat(min(1, speed / ceiling)) * plot.height
            let position = CGPoint(x: x, y: y)
            if let previousTime, sample.time > previousTime, sample.time - previousTime <= 2.5 {
                line.addLine(to: position)
            } else {
                line.move(to: position)
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(color))
            }
            previousTime = sample.time
        }
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: dash))
    }
}
