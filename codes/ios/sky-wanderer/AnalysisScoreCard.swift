import SwiftUI

/// Analysis tab body. The period control feeds `AnalysisPageFrame`, which changes
/// training stats only. The score card stays on `AnalysisScorePlaceholder`.
struct AnalysisBoard: View {
    @EnvironmentObject private var app: PhoneAppState
    @State private var window: StatsWindow = .week
    /// Fixed when the page appears, so a period tap cannot move the score sample.
    @State private var scoreClock = Date()

    private var snapshot: AnalysisPageSnapshot {
        AnalysisPageFrame.snapshot(workouts: app.workouts, window: window, now: scoreClock)
    }

    var body: some View {
        // Same module gap as record-detail charts (`section / 2`).
        let moduleGap = SkyTheme.Spacing.section / 2
        return ScrollView {
            VStack(spacing: moduleGap) {
                statsCard(snapshot.stats)
                AnalysisScoreCardView(model: snapshot.score)
                AnalysisTrendsCard(model: snapshot.score)
            }
            // Full-bleed modules: white cards reach the screen edges; body content
            // keeps its own inset via `analysisCardSurface`.
            .padding(.top, moduleGap)
            .padding(.bottom, SkyTheme.Spacing.section)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(SkyTheme.Color.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func statsCard(_ stats: TrainingStats) -> some View {
        HStack(alignment: .center, spacing: AnalysisStatsMetrics.gap) {
            periodColumn
                .frame(width: AnalysisStatsMetrics.periodWidth)
            statsGrid(stats)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background {
            // The line sits in the gap. It is a background so it takes the row's height
            // without stretching the card the way a flexible Rectangle in the HStack would.
            HStack(spacing: 0) {
                Color.clear.frame(width: AnalysisStatsMetrics.periodWidth)
                Rectangle()
                    .fill(SkyTheme.Color.tertiary)
                    .frame(width: 1)
                    .padding(.leading, AnalysisStatsMetrics.gap / 2)
                Spacer(minLength: 0)
            }
        }
        .analysisCardSurface()
    }

    private var periodColumn: some View {
        VStack(spacing: 4) {
            ForEach(StatsWindow.allCases) { item in
                let selected = window == item
                Button {
                    window = item
                } label: {
                    Text(item.rawValue)
                        .font(SkyTheme.Font.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(selected ? SkyTheme.Color.onPrimary : SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                        .background {
                            if selected {
                                Capsule().fill(SkyTheme.Color.primary)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(.easeInOut(duration: 0.18), value: window)
    }

    private func statsGrid(_ stats: TrainingStats) -> some View {
        let cells: [(String, String)] = [
            ("总距离", distanceText(stats)),
            ("平均配速", Format.pace(stats.averagePaceSecPerKm)),
            ("平均心率", Format.integer(stats.averageHeartRate)),
            ("总爬升", metersText(stats.elevationGainMeters)),
            ("平均步频", Format.integer(stats.averageCadence)),
            ("平均步幅", strideText(stats)),
            ("总负荷", loadText(stats)),
            ("训练评分", scoreText(stats))
        ]
        return VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            ForEach(0..<4, id: \.self) { row in
                HStack(alignment: .top, spacing: 12) {
                    statCell(cells[row * 2].0, cells[row * 2].1)
                    statCell(cells[row * 2 + 1].0, cells[row * 2 + 1].1)
                }
            }
        }
    }

    private func statCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(SkyTheme.Font.title3)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func distanceText(_ stats: TrainingStats) -> String {
        guard stats.distanceMeters > 1 else { return "—" }
        return String(format: "%.1f km", stats.distanceMeters / 1000)
    }

    private func metersText(_ meters: Double) -> String {
        guard meters > 0 else { return "—" }
        return "\(Int(meters.rounded())) m"
    }

    private func strideText(_ stats: TrainingStats) -> String {
        guard stats.averageStrideMeters > 0 else { return "—" }
        return "\(Int((stats.averageStrideMeters * 100).rounded())) cm"
    }

    private func loadText(_ stats: TrainingStats) -> String {
        guard stats.totalSessionLoad > 0 else { return "—" }
        return String(Int(stats.totalSessionLoad.rounded()))
    }

    private func scoreText(_ stats: TrainingStats) -> String {
        guard stats.trainingScore > 0 else { return "—" }
        return String(Int(stats.trainingScore.rounded()))
    }
}

private enum AnalysisStatsMetrics {
    static let periodWidth: CGFloat = 52
    static let gap: CGFloat = 12
}

/// 「综合评分」card. Radar only; three-month trends live in `AnalysisTrendsCard`.
struct AnalysisScoreCardView: View {
    var model: AnalysisScoreCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            header
            AnalysisRadarChart(scores: AnalysisScorePlaceholder.orderedScores(model.current))
        }
        .analysisCardSurface()
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
            Text("综合评分")
                .font(SkyTheme.Font.headline)
                .fontWeight(.semibold)
                .foregroundStyle(SkyTheme.Color.ink)
            Spacer(minLength: SkyTheme.Spacing.related)
            Text("\(model.composite)")
                .font(SkyTheme.Font.title2)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.primary)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("综合评分 \(model.composite)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// 「近三个月」module. Layout follows the contribution reference (value + bar chart
/// rows); surface stays Sky `card` white — no tinted background from the reference.
struct AnalysisTrendsCard: View {
    var model: AnalysisScoreCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            Text("近三个月")
                .font(SkyTheme.Font.headline)
                .fontWeight(.semibold)
                .foregroundStyle(SkyTheme.Color.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: SkyTheme.Spacing.screenInset) {
                ForEach(model.trends, id: \.dimension) { trend in
                    AnalysisTrendChart(
                        dimension: trend.dimension,
                        samples: trend.samples,
                        window: model.window,
                        current: model.current[trend.dimension] ?? 0
                    )
                }
            }
        }
        .analysisCardSurface()
        .accessibilityElement(children: .contain)
    }
}

struct AnalysisRadarChart: View {
    /// Clockwise from the top: 体力 through 恢复. Full scale is 100.
    var scores: [Int]

    var body: some View {
        let axisScores = scores
        return GeometryReader { geo in
            let frame = AnalysisRadarFrame.make(in: geo.size)
            ZStack {
                Canvas { context, _ in
                    AnalysisRadarDrawing.grid(in: context, frame: frame)
                    AnalysisRadarDrawing.polygon(in: context, frame: frame, scores: axisScores)
                }
                ForEach(Array(AnalysisScoreDimension.allCases.enumerated()), id: \.element.id) { index, dimension in
                    Text(dimension.title)
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .position(frame.label(index))
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 268)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        let parts = zip(AnalysisScoreDimension.allCases, scores).map { dimension, score in
            "\(dimension.title) \(score)"
        }
        return "八维评分，" + parts.joined(separator: "，")
    }

}

private enum AnalysisRadarDrawing {
    static func grid(in context: GraphicsContext, frame: AnalysisRadarFrame) {
        let style = StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        for fraction in AnalysisRadarLayout.ringFractions {
            var path = Path()
            for index in 0..<AnalysisRadarLayout.vertexCount {
                let point = frame.screen(AnalysisRadarLayout.unitVertex(index: index), scale: fraction)
                if index == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
            path.closeSubpath()
            context.stroke(path, with: .color(SkyTheme.Color.tertiary), style: style)
        }
        for index in 0..<AnalysisRadarLayout.vertexCount {
            var spoke = Path()
            spoke.move(to: frame.center)
            spoke.addLine(to: frame.screen(AnalysisRadarLayout.unitVertex(index: index), scale: 1))
            context.stroke(spoke, with: .color(SkyTheme.Color.tertiary), style: style)
        }
    }

    static func polygon(in context: GraphicsContext, frame: AnalysisRadarFrame, scores: [Int]) {
        let vertices = AnalysisRadarLayout.polygon(scores: scores)
        guard vertices.count >= 3 else { return }
        var path = Path()
        for (index, vertex) in vertices.enumerated() {
            let point = frame.screen(vertex, scale: 1)
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        context.fill(path, with: .color(SkyTheme.Color.primary.opacity(AnalysisRadarLayout.fillOpacity)))
        context.stroke(
            path,
            with: .color(SkyTheme.Color.primary),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )
        for vertex in vertices {
            let point = frame.screen(vertex, scale: 1)
            let dot = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
            context.fill(Path(ellipseIn: dot), with: .color(SkyTheme.Color.primary))
        }
    }
}

private struct AnalysisRadarFrame {
    var center: CGPoint
    var radius: CGFloat

    static func make(in size: CGSize) -> AnalysisRadarFrame {
        AnalysisRadarFrame(
            center: CGPoint(x: size.width / 2, y: size.height / 2),
            radius: max(0, min(size.width, size.height) / 2 - 28)
        )
    }

    func screen(_ point: AnalysisChartPoint, scale: Double) -> CGPoint {
        CGPoint(
            x: center.x + CGFloat(point.x * scale) * radius,
            y: center.y - CGFloat(point.y * scale) * radius
        )
    }

    func label(_ index: Int) -> CGPoint {
        let unit = AnalysisRadarLayout.unitVertex(index: index)
        let reach = radius + 16
        return CGPoint(
            x: center.x + CGFloat(unit.x) * reach,
            y: center.y - CGFloat(unit.y) * reach
        )
    }
}

struct AnalysisTrendChart: View {
    var dimension: AnalysisScoreDimension
    var samples: [AnalysisScoreSample]
    var window: AnalysisScoreWindow
    var current: Int

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            valueColumn
                .frame(width: AnalysisTrendMetrics.valueWidth, alignment: .leading)
            AnalysisTrendBarChart(samples: samples, window: window)
                .frame(maxWidth: .infinity)
                .frame(height: AnalysisTrendMetrics.chartHeight)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(dimension.title) \(current)%")
    }

    private var valueColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Number and `%` share primary blue — layout from the reference, Sky palette only.
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(current)")
                    .font(SkyTheme.Font.title2)
                    .fontWeight(.bold)
                    .monospacedDigit()
                Text("%")
                    .font(SkyTheme.Font.title3)
                    .fontWeight(.bold)
            }
            .foregroundStyle(SkyTheme.Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text(dimension.title)
                .font(SkyTheme.Font.caption)
                .fontWeight(.medium)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
        }
    }
}

/// Bar chart with Y marks 0.0 / 0.5 / 1.0 and four date ticks on X.
private struct AnalysisTrendBarChart: View {
    var samples: [AnalysisScoreSample]
    var window: AnalysisScoreWindow

    var body: some View {
        let points = AnalysisSparklineLayout.normalized(samples: samples, window: window)
        let xLabels = AnalysisTrendAxis.dateLabels(window: window)
        return GeometryReader { geo in
            let plot = AnalysisTrendAxis.plotRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    AnalysisTrendBarDrawing.grid(in: context, plot: plot)
                    AnalysisTrendBarDrawing.bars(in: context, plot: plot, points: points)
                }
                ForEach(Array(AnalysisTrendAxis.yMarks.enumerated()), id: \.offset) { _, mark in
                    Text(AnalysisTrendAxis.yLabel(mark))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .position(
                            x: plot.minX - AnalysisTrendMetrics.yLabelGap,
                            y: plot.maxY - CGFloat(mark) * plot.height
                        )
                }
                ForEach(Array(xLabels.enumerated()), id: \.offset) { index, label in
                    let isFirst = index == 0
                    let isLast = index == xLabels.count - 1
                    let fraction = xLabels.count <= 1
                        ? 0.0
                        : Double(index) / Double(xLabels.count - 1)
                    Text(label)
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize()
                        .frame(width: 0, alignment: isFirst ? .leading : (isLast ? .trailing : .center))
                        .position(
                            x: plot.minX + CGFloat(fraction) * plot.width,
                            y: plot.maxY + AnalysisTrendMetrics.xLabelGap
                        )
                }
            }
        }
    }
}

private enum AnalysisTrendMetrics {
    /// Fits a three-digit score plus `%` in title2/title3.
    static let valueWidth: CGFloat = 64
    static let chartHeight: CGFloat = 96
    static let yLabelWidth: CGFloat = 28
    static let yLabelGap: CGFloat = 14
    /// Half of a caption line sits below the plot, so the band must hold it fully.
    static let xLabelGap: CGFloat = 11
    static let xLabelBand: CGFloat = 22
    /// Half of the top `1.0` caption sits above the plot.
    static let plotTop: CGFloat = 10
}

private enum AnalysisTrendAxis {
    static let yMarks: [Double] = [1.0, 0.5, 0.0]
    static let dateTickCount = 4

    static func yLabel(_ mark: Double) -> String {
        String(format: "%.1f", mark)
    }

    static func plotRect(in size: CGSize) -> CGRect {
        CGRect(
            x: AnalysisTrendMetrics.yLabelWidth,
            y: AnalysisTrendMetrics.plotTop,
            width: max(size.width - AnalysisTrendMetrics.yLabelWidth, 1),
            height: max(
                size.height
                    - AnalysisTrendMetrics.plotTop
                    - AnalysisTrendMetrics.xLabelBand,
                1
            )
        )
    }

    static func dateLabels(window: AnalysisScoreWindow) -> [String] {
        let formatter = dateFormatter
        let span = window.end.timeIntervalSince(window.start)
        guard span > 0, dateTickCount > 1 else {
            return [formatter.string(from: window.end)]
        }
        return (0..<dateTickCount).map { index in
            let fraction = Double(index) / Double(dateTickCount - 1)
            let date = window.start.addingTimeInterval(span * fraction)
            return formatter.string(from: date)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M/dd"
        return formatter
    }()
}

private enum AnalysisTrendBarDrawing {
    static func grid(in context: GraphicsContext, plot: CGRect) {
        let style = StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        for mark in AnalysisTrendAxis.yMarks {
            var line = Path()
            let y = plot.maxY - CGFloat(mark) * plot.height
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(SkyTheme.Color.tertiary), style: style)
        }
    }

    static func bars(in context: GraphicsContext, plot: CGRect, points: [AnalysisChartPoint]) {
        guard !points.isEmpty else { return }
        let count = points.count
        let slot = plot.width / CGFloat(count)
        let barWidth = max(min(slot * 0.55, 6), 2)
        for point in points {
            let height = CGFloat(point.y) * plot.height
            let x = plot.minX + CGFloat(point.x) * plot.width - barWidth / 2
            let y = plot.maxY - height
            let rect = CGRect(
                x: min(max(x, plot.minX), plot.maxX - barWidth),
                y: y,
                width: barWidth,
                height: max(height, 0)
            )
            // Latest sample reads stronger; earlier bars stay muted like the reference.
            let isLatest = point.x >= 0.999
            let color = isLatest
                ? SkyTheme.Color.ink
                : SkyTheme.Color.tertiary
            context.fill(Path(rect), with: .color(color))
        }
    }
}

private extension View {
    /// Full-bleed white module, matching record-detail `detailCard`: no side margin
    /// or rounded frame. Content keeps `cardPadding` so text clears the screen edge.
    func analysisCardSurface() -> some View {
        padding(SkyTheme.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SkyTheme.Color.card)
    }
}
