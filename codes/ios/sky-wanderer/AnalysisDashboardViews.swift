import SwiftUI

enum AnalysisBoardChrome {
    static let cardRadius = CGFloat(RecordListCardLayout.analysisModuleCornerRadius)
    static let moduleGap: CGFloat = 12
}

extension View {
    func analysisDashboardCard() -> some View {
        padding(.horizontal, CGFloat(RecordListCardLayout.analysisModuleContentInset))
            .padding(.vertical, CGFloat(RecordListCardLayout.analysisModuleContentInsetVertical))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                SkyTheme.Color.card,
                in: RoundedRectangle(cornerRadius: AnalysisBoardChrome.cardRadius, style: .circular)
            )
            .shadow(color: SkyTheme.Shadow.card.color.opacity(0.06), radius: 8, y: 2)
    }
}

struct AnalysisModuleHeader: View {
    var title: String
    var expanded: Bool
    var onToggle: () -> Void
    var trailing: AnyView? = nil
    /// Sits just after the title. 训练趋势 uses this for 对比. Other trailing values stay at the trailing edge.
    var titleAccessory: AnyView? = nil

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(SkyTheme.Color.primary)
                .frame(width: 4, height: 14)
            Text(title)
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 8)
            if let titleAccessory {
                titleAccessory
                    .padding(.leading, CGFloat(RecordListCardLayout.analysisTrendTitleGap))
            }
            Spacer(minLength: 8)
            if let trailing { trailing }
            Button(action: onToggle) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起\(title)" : "展开\(title)")
        }
    }
}

struct AnalysisDeltaLabel: View {
    var delta: AnalysisDelta?
    /// 关键指标对比 colors the direction itself: a drop is green, a rise is red.
    var colorsByDirection = false

    var body: some View {
        if let delta {
            HStack(spacing: 2) {
                Image(systemName: delta.percent >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: 8, weight: .bold))
                Text(String(format: "%+.0f%%", delta.percent.rounded()))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(color(delta))
        } else {
            Text("—")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SkyTheme.Color.tertiary)
        }
    }

    private func color(_ delta: AnalysisDelta) -> Color {
        if colorsByDirection {
            if delta.tone == .flat { return SkyTheme.Color.secondary }
            if delta.percent < 0 { return SkyTheme.Color.success }
            if delta.percent > 0 { return SkyTheme.Color.danger }
            return SkyTheme.Color.secondary
        }
        switch delta.tone {
        case .positive: return SkyTheme.Color.success
        case .negative: return SkyTheme.Color.danger
        case .flat, .neutral: return SkyTheme.Color.secondary
        }
    }
}

struct AnalysisOverviewRow: View {
    var overview: AnalysisOverview
    var boardWidth: CGFloat

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: CGFloat(RecordListCardLayout.analysisOverviewColumnGap)),
        count: Int(RecordListCardLayout.analysisOverviewColumns)
    )

    private var metrics: [(icon: String, tint: Color, value: String, unit: String, title: String)] {
        [
            ("figure.run", SkyTheme.Color.primary, overview.distanceMeters > 1 ? String(format: "%.1f", overview.distanceMeters / 1000) : "—", "km", "总距离"),
            ("clock", SkyTheme.Color.Metric.duration, overview.durationSeconds > 0 ? Format.clock(overview.durationSeconds) : "—", "", "总时长"),
            ("flame.fill", SkyTheme.Color.warning, overview.energyKilocalories > 0 ? "\(Int(overview.energyKilocalories.rounded()))" : "—", "kcal", "总消耗"),
            ("figure.run", SkyTheme.Color.primary, overview.count > 0 ? "\(overview.count)" : "—", "次", "总训练次数"),
            ("mountain.2.fill", SkyTheme.Color.danger, overview.elevationGainMeters > 0 ? "\(Int(overview.elevationGainMeters.rounded()))" : "—", "m", "总爬升"),
            ("gauge.with.dots.needle.67percent", Color.pink, overview.totalLoad > 0 ? "\(Int(overview.totalLoad.rounded()))" : "—", "", "总负荷"),
            ("chart.bar.fill", SkyTheme.Color.primary, overview.trainingScore > 0 ? "\(Int(overview.trainingScore.rounded()))" : "—", "", "训练评分"),
            ("heart.fill", Color.pink, overview.averageHeartRate > 0 ? "\(Int(overview.averageHeartRate.rounded()))" : "—", "次/分", "平均心率"),
            ("shoeprints.fill", SkyTheme.Color.primary, overview.averageCadence > 0 ? "\(Int(overview.averageCadence.rounded()))" : "—", "步/分", "平均步频"),
            ("ruler", SkyTheme.Color.primary, overview.averageStrideMeters > 0 ? String(format: "%.2f", overview.averageStrideMeters) : "—", "m", "平均步幅"),
            ("waveform.path.ecg", Color.purple, overview.averageVerticalOscillationCm > 0 ? String(format: "%.1f", overview.averageVerticalOscillationCm) : "—", "cm", "平均振幅"),
            ("shoe.fill", SkyTheme.Color.primary, overview.averageGroundContactMs > 0 ? "\(Int(overview.averageGroundContactMs.rounded()))" : "—", "ms", "平均触地"),
        ]
    }

    private var valueSize: CGFloat {
        let width = boardWidth > 1 ? Double(boardWidth) : 375
        let samples = metrics.map { ($0.value, $0.value == "—" ? "" : $0.unit) }
        return CGFloat(RecordListCardLayout.analysisOverviewValueFontSize(boardWidth: width, samples: samples))
    }

    var body: some View {
        LazyVGrid(
            columns: columns,
            alignment: .leading,
            spacing: CGFloat(RecordListCardLayout.analysisOverviewRowGap)
        ) {
            ForEach(Array(metrics.enumerated()), id: \.offset) { _, metric in
                cell(icon: metric.icon, tint: metric.tint, value: metric.value, unit: metric.unit, title: metric.title)
            }
        }
        .analysisDashboardCard()
    }

    private func cell(
        icon: String,
        tint: Color,
        value: String,
        unit: String,
        title: String
    ) -> some View {
        let iconSide = CGFloat(RecordListCardLayout.analysisOverviewIconSize)
        let valueLeading = CGFloat(RecordListCardLayout.analysisOverviewValueLeading)
        let captionLeading = CGFloat(RecordListCardLayout.analysisOverviewCaptionLeading)
        return VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .leading) {
                Image(systemName: icon)
                    .font(.system(size: iconSide, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(
                        width: CGFloat(RecordListCardLayout.analysisOverviewIconFrame),
                        height: CGFloat(RecordListCardLayout.analysisOverviewIconFrame),
                        alignment: .center
                    )
                HStack(alignment: .firstTextBaseline, spacing: CGFloat(RecordListCardLayout.analysisOverviewUnitGap)) {
                    Text(value)
                        .font(.system(size: valueSize, weight: .bold))
                        .foregroundStyle(SkyTheme.Color.ink)
                        .monospacedDigit()
                        .lineLimit(1)
                    if !unit.isEmpty, value != "—" {
                        Text(unit)
                            .font(.system(size: CGFloat(RecordListCardLayout.analysisOverviewUnitFont), weight: .semibold))
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, valueLeading)
            }
            .frame(maxWidth: .infinity, minHeight: valueSize, alignment: .leading)
            Text(title)
                .font(.system(size: CGFloat(RecordListCardLayout.analysisOverviewTitleFont)))
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .padding(.leading, captionLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value) \(unit)")
    }
}

struct AnalysisTrendCard: View {
    var series: AnalysisTrendSeries
    @Binding var metric: AnalysisTrendMetric
    @Binding var comparePrevious: Bool
    @Binding var selectedIndex: Int?
    var expanded: Bool
    var onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AnalysisModuleHeader(
                title: "训练趋势",
                expanded: expanded,
                onToggle: onToggle,
                titleAccessory: AnyView(compareButton)
            )
            if expanded {
                metricPicker
                if series.points.allSatisfy({ $0.value == 0 }) {
                    emptyChart
                } else {
                    AnalysisLineChart(
                        points: series.points,
                        previous: comparePrevious ? series.previousPoints : [],
                        selectedIndex: $selectedIndex,
                        unit: series.metric.unit,
                        integerAxis: series.metric.usesIntegerAxis
                    )
                    .frame(height: 196)
                    footer
                }
            }
        }
        .analysisDashboardCard()
    }

    private var compareButton: some View {
        Button {
            comparePrevious.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 11, weight: .semibold))
                Text("对比")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(comparePrevious ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(comparePrevious ? SkyTheme.Color.ink : SkyTheme.Color.grouped, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(comparePrevious ? "关闭对比" : "对比上期")
    }

    private var metricPicker: some View {
        let rows = [
            Array(AnalysisTrendMetric.allCases.prefix(6)),
            Array(AnalysisTrendMetric.allCases.dropFirst(6))
        ]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row) { item in
                        Button {
                            metric = item
                            selectedIndex = nil
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(metric == item ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(metric == item ? SkyTheme.Color.ink : SkyTheme.Color.grouped, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var emptyChart: some View {
        Text(AnalysisDashboard.missing)
            .font(SkyTheme.Font.subheadline)
            .foregroundStyle(SkyTheme.Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("平均 \(format(series.average))")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("峰值 \(format(series.peak))")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(SkyTheme.Font.caption)
        .foregroundStyle(SkyTheme.Color.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func format(_ value: Double) -> String {
        switch series.metric {
        case .distance: return String(format: "%.1f km", value)
        case .duration: return "\(Int(value.rounded())) 分钟"
        case .energy: return "\(Int(value.rounded())) kcal"
        case .count: return "\(Int(value.rounded())) 次"
        case .score, .load: return "\(Int(value.rounded()))"
        case .climb: return "\(Int(value.rounded())) m"
        case .heartRate: return "\(Int(value.rounded())) 次/分"
        case .cadence: return "\(Int(value.rounded())) 步/分"
        case .stride: return String(format: "%.2f m", value)
        case .oscillation: return String(format: "%.1f cm", value)
        case .groundContact: return "\(Int(value.rounded())) ms"
        }
    }
}

struct AnalysisLineChart: View {
    var points: [AnalysisTrendPoint]
    var previous: [AnalysisTrendPoint]
    @Binding var selectedIndex: Int?
    var unit: String
    var integerAxis: Bool = false
    var showsPointValues: Bool = false

    var body: some View {
        let values = (points + previous).filter { !$0.missing }.map(\.value)
        let top = integerAxis ? Self.integerAxisTop(values) : AnalysisDashboard.axisMaximum(values)
        return GeometryReader { geo in
            let width = CGFloat(
                RecordListCardLayout.analysisTrendChartWidth(
                    boardWidth: Double(geo.size.width),
                    pointCount: points.count
                )
            )
            ScrollView(.horizontal, showsIndicators: false) {
                chartBody(width: width, height: geo.size.height, top: top)
                    .frame(width: width, height: geo.size.height)
            }
        }
    }

    private func chartBody(width: CGFloat, height: CGFloat, top: Double) -> some View {
        let leading = CGFloat(RecordListCardLayout.analysisTrendPlotLeading)
        let trailing = CGFloat(RecordListCardLayout.analysisTrendPlotTrailing)
        let plotTop: CGFloat = showsPointValues ? 18 : 8
        let plot = CGRect(
            x: leading,
            y: plotTop,
            width: max(width - leading - trailing, 1),
            height: max(height - plotTop - 28, 1)
        )
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawGrid(context: context, plot: plot, top: top)
                if !previous.isEmpty {
                    drawSeries(context: context, plot: plot, points: previous, top: top, color: SkyTheme.Color.tertiary, fill: false)
                }
                drawSeries(context: context, plot: plot, points: points, top: top, color: SkyTheme.Color.primary, fill: true)
            }
            ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                let x = xPosition(index: index, count: points.count, plot: plot)
                if !point.missing {
                    let y = yPosition(point.value, top: top, plot: plot)
                    Circle()
                        .fill(SkyTheme.Color.card)
                        .overlay(Circle().stroke(SkyTheme.Color.primary, lineWidth: 2))
                        .frame(width: 8, height: 8)
                        .position(x: x, y: y)
                        .onTapGesture { selectedIndex = index }
                    if showsPointValues {
                        Text(pointValue(point))
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(SkyTheme.Color.ink)
                            .monospacedDigit()
                            .position(
                                x: CGFloat(
                                    RecordListCardLayout.analysisTrendPointValueX(
                                        nodeX: Double(x),
                                        plotMinX: Double(plot.minX),
                                        plotMaxX: Double(plot.maxX)
                                    )
                                ),
                                y: max(y - 12, 8)
                            )
                    }
                    if selectedIndex == index {
                        Text(callout(point))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(SkyTheme.Color.onPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(SkyTheme.Color.primary, in: Capsule())
                            .position(
                                x: min(
                                    max(x, CGFloat(RecordListCardLayout.analysisTrendCalloutInset)),
                                    width - CGFloat(RecordListCardLayout.analysisTrendCalloutInset)
                                ),
                                y: max(y - 16, 12)
                            )
                    }
                }
                Text(point.label)
                    .font(.system(size: 9))
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .multilineTextAlignment(.center)
                    .position(x: x, y: plot.maxY + 16)
            }
            ForEach(axisFractions, id: \.self) { fraction in
                Text(axisLabel(top * fraction))
                    .font(.system(size: 9))
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .position(x: 14, y: plot.maxY - CGFloat(fraction) * plot.height)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { location in
            selectedIndex = nearestIndex(x: location.x, plot: plot, count: points.count)
        }
    }

    private func drawGrid(context: GraphicsContext, plot: CGRect, top: Double) {
        _ = top
        for fraction in axisFractions {
            var line = Path()
            let y = plot.maxY - CGFloat(fraction) * plot.height
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(SkyTheme.Color.grouped), style: StrokeStyle(lineWidth: 1))
        }
    }

    private func drawSeries(
        context: GraphicsContext,
        plot: CGRect,
        points: [AnalysisTrendPoint],
        top: Double,
        color: Color,
        fill: Bool
    ) {
        guard points.count >= 1 else { return }
        var line = Path()
        var area = Path()
        var segmentStart: Int?
        var segmentEnd: Int?
        func closeSegment() {
            guard fill, let start = segmentStart, let end = segmentEnd else {
                segmentStart = nil
                segmentEnd = nil
                return
            }
            let endX = xPosition(index: end, count: points.count, plot: plot)
            let startX = xPosition(index: start, count: points.count, plot: plot)
            area.addLine(to: CGPoint(x: endX, y: plot.maxY))
            area.addLine(to: CGPoint(x: startX, y: plot.maxY))
            area.closeSubpath()
            segmentStart = nil
            segmentEnd = nil
        }
        for (index, sample) in points.enumerated() {
            guard !sample.missing else {
                closeSegment()
                continue
            }
            let point = CGPoint(
                x: xPosition(index: index, count: points.count, plot: plot),
                y: yPosition(sample.value, top: top, plot: plot)
            )
            if segmentStart == nil {
                line.move(to: point)
                area.move(to: CGPoint(x: point.x, y: plot.maxY))
                area.addLine(to: point)
                segmentStart = index
            } else {
                line.addLine(to: point)
                area.addLine(to: point)
            }
            segmentEnd = index
        }
        closeSegment()
        if fill {
            context.fill(area, with: .color(color.opacity(0.16)))
        }
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private func xPosition(index: Int, count: Int, plot: CGRect) -> CGFloat {
        guard count > 1 else { return plot.midX }
        return plot.minX + CGFloat(index) / CGFloat(count - 1) * plot.width
    }

    private func yPosition(_ value: Double, top: Double, plot: CGRect) -> CGFloat {
        let fraction = top > 0 ? min(1, max(0, value / top)) : 0
        return plot.maxY - CGFloat(fraction) * plot.height
    }

    private func nearestIndex(x: CGFloat, plot: CGRect, count: Int) -> Int? {
        guard count > 0 else { return nil }
        if count == 1 { return points[0].missing ? nil : 0 }
        let fraction = min(1, max(0, (x - plot.minX) / plot.width))
        let index = Int((fraction * CGFloat(count - 1)).rounded())
        return points.indices.contains(index) && !points[index].missing ? index : nil
    }

    private func callout(_ point: AnalysisTrendPoint) -> String {
        if unit.isEmpty { return String(format: "%.1f", point.value) }
        return String(format: "%.1f %@", point.value, unit)
    }

    private func pointValue(_ point: AnalysisTrendPoint) -> String {
        if unit == "小时" || unit == "ml/kg/min" {
            return String(format: "%.1f", point.value)
        }
        if unit.isEmpty { return String(format: "%.1f", point.value) }
        return "\(Int(point.value.rounded()))"
    }

    private var axisFractions: [Double] {
        integerAxis ? [0, 1.0 / 3.0, 2.0 / 3.0, 1] : [0, 0.5, 1]
    }

    /// Count charts keep four integer ticks. The top is at least 3 and a multiple of 3,
    /// so a peak of 1 still reads 0, 1, 2, 3 instead of rounding 1/3 and 2/3 onto 0 and 1.
    private static func integerAxisTop(_ values: [Double]) -> Double {
        let peak = ceil(values.filter(\.isFinite).max() ?? 0)
        let floor = max(3, peak)
        return ceil(floor / 3) * 3
    }

    private func axisLabel(_ value: Double) -> String {
        if integerAxis || value >= 10 || abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }
}

struct AnalysisSportMixCard: View {
    var slices: [AnalysisSportSlice]
    var selected: SportKind?
    var onSelect: (SportKind?) -> Void
    var expanded: Bool
    var onToggle: () -> Void
    @State private var cardWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnalysisModuleHeader(title: "运动结构", expanded: expanded, onToggle: onToggle)
            if expanded {
                if slices.isEmpty {
                    Text(AnalysisDashboard.missing)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                } else {
                    mixBody
                    if let selected, let slice = slices.first(where: { $0.sport == selected }) {
                        Text("\(slice.count) 次 · \(Format.clock(slice.durationSeconds)) · \(Int(slice.energyKilocalories.rounded())) kcal")
                            .font(SkyTheme.Font.caption)
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
        }
        .analysisDashboardCard()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            cardWidth = width
        }
    }

    private var mixBody: some View {
        let beside = cardWidth > 0
            && RecordListCardLayout.analysisMixLegendFitsBesideDonut(cardWidth: Double(cardWidth))
        return Group {
            if beside {
                HStack(alignment: .center, spacing: CGFloat(RecordListCardLayout.analysisMixSideGap)) {
                    donut
                    legend
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    donut
                        .frame(maxWidth: .infinity)
                    legend
                }
            }
        }
    }

    private var donut: some View {
        AnalysisDonutChart(slices: slices, selected: selected, onSelect: onSelect)
            .frame(
                width: CGFloat(RecordListCardLayout.analysisDonutSide),
                height: CGFloat(RecordListCardLayout.analysisDonutSide)
            )
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            mixLegendHeader
            ForEach(slices) { slice in
                Button {
                    onSelect(selected == slice.sport ? nil : slice.sport)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(SkyTheme.Color.sport(slice.sport))
                            .frame(width: 7, height: 7)
                        Text(slice.sport.title)
                            .font(.system(size: 11, weight: selected == slice.sport ? .semibold : .regular))
                            .foregroundStyle(SkyTheme.Color.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        Text("\(slice.count)")
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: 22, alignment: .trailing)
                        Text("\(Int(slice.energyKilocalories.rounded()))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: 36, alignment: .trailing)
                        Text(Format.clock(slice.durationSeconds))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: 52, alignment: .trailing)
                        Text("\(Int((slice.share * 100).rounded()))%")
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: 32, alignment: .trailing)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .monospacedDigit()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mixLegendHeader: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 7, height: 1)
            Spacer(minLength: 4)
            Text("次数")
                .frame(width: 22, alignment: .trailing)
            Text("消耗")
                .frame(width: 36, alignment: .trailing)
            Text("时长")
                .frame(width: 52, alignment: .trailing)
            Color.clear.frame(width: 32, height: 1)
        }
        .font(.system(size: 10))
        .foregroundStyle(SkyTheme.Color.secondary)
    }
}

struct AnalysisDonutChart: View {
    var slices: [AnalysisSportSlice]
    var selected: SportKind?
    var onSelect: (SportKind?) -> Void

    var body: some View {
        let total = max(slices.reduce(0) { $0 + $1.count }, 1)
        return ZStack {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
                var start = Angle.degrees(-90)
                for slice in slices {
                    let sweep = Angle.degrees(360 * Double(slice.count) / Double(total))
                    var path = Path()
                    path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: start, endAngle: start + sweep, clockwise: false)
                    context.stroke(
                        path,
                        with: .color(SkyTheme.Color.sport(slice.sport).opacity(selected == nil || selected == slice.sport ? 1 : 0.28)),
                        style: StrokeStyle(lineWidth: 16, lineCap: .butt)
                    )
                    start += sweep
                }
            }
            VStack(spacing: 0) {
                Text("\(total)")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(SkyTheme.Color.ink)
                    .monospacedDigit()
                Text("次")
                    .font(.system(size: 11))
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect(nil) }
    }
}

struct AnalysisAbilityCard: View {
    var report: AnalysisAbilityReport
    @Binding var selected: AnalysisScoreDimension?
    var expanded: Bool
    var onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnalysisModuleHeader(
                title: "能力表现",
                expanded: expanded,
                onToggle: onToggle,
                trailing: AnyView(
                    Text(report.composite.map(String.init) ?? AnalysisDashboard.missing)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .monospacedDigit()
                )
            )
            if expanded {
                AnalysisRadarChart(
                    scores: report.axes.map { $0.score ?? 0 },
                    missingIndices: Set(report.axes.enumerated().compactMap { $0.element.score == nil ? $0.offset : nil }),
                    labels: report.axes.map { axis in
                        if let score = axis.score { return "\(axis.dimension.title)\n\(score)" }
                        return "\(axis.dimension.title)\n暂无"
                    },
                    onSelect: { index in
                        guard report.axes.indices.contains(index) else { return }
                        selected = report.axes[index].dimension
                    }
                )
                if let selected, let axis = report.axes.first(where: { $0.dimension == selected }) {
                    abilityDetail(axis)
                }
            }
        }
        .analysisDashboardCard()
    }

    private func abilityDetail(_ axis: AnalysisAbilityAxis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(axis.dimension.title)
                    .font(SkyTheme.Font.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                Text(axis.score.map(String.init) ?? AnalysisDashboard.missing)
                    .font(SkyTheme.Font.subheadline)
                    .monospacedDigit()
                if let score = axis.score, let previous = axis.previousScore {
                    AnalysisDeltaLabel(delta: AnalysisDashboard.delta(Double(score), previous: Double(previous), rule: .higherBetter))
                }
            }
            Text(axis.note)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
            if let trend = report.trends.first(where: { $0.dimension == axis.dimension }), axis.score != nil {
                Text(trend.samples.suffix(4).map { "\($0.score)" }.joined(separator: " → "))
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.nickname)
                    .monospacedDigit()
            }
        }
    }
}

struct AnalysisPerformanceCard: View {
    var report: AnalysisPerformanceReport
    @Binding var compare: AnalysisCompareTarget
    var window: StatsWindow
    var expanded: Bool
    var onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AnalysisModuleHeader(title: "关键指标对比", expanded: expanded, onToggle: onToggle)
            if expanded {
                HStack(spacing: 6) {
                    ForEach(compareTargets) { item in
                        Button {
                            compare = item
                        } label: {
                            Text(label(item))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(compare == item ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(compare == item ? SkyTheme.Color.ink : SkyTheme.Color.grouped, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(report.metrics) { metric in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(metric.value)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(metric.value == AnalysisDashboard.missing ? SkyTheme.Color.secondary : SkyTheme.Color.ink)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            AnalysisDeltaLabel(delta: metric.delta, colorsByDirection: true)
                            Text(metric.title)
                                .font(SkyTheme.Font.caption)
                                .foregroundStyle(SkyTheme.Color.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if report.zoneShares.isEmpty {
                    Text("心率区间 \(AnalysisDashboard.missing)")
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                } else {
                    zoneBars
                }
            }
        }
        .analysisDashboardCard()
    }

    private var compareTargets: [AnalysisCompareTarget] {
        switch window {
        case .week: return [.previous, .lastMonth]
        case .month: return [.previous, .lastWeek]
        case .year: return [.previous, .lastMonth]
        case .all: return [.lastWeek, .lastMonth]
        }
    }

    private func label(_ item: AnalysisCompareTarget) -> String {
        switch (window, item) {
        case (.week, .previous): return "上周"
        case (.month, .previous): return "上月"
        case (.year, .previous): return "上年"
        default: return item.rawValue
        }
    }

    private var zoneBars: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            Text("心率区间")
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
            ForEach(Array(report.zoneShares.enumerated()), id: \.offset) { index, share in
                ZoneShareRow(
                    name: share.name,
                    range: share.range,
                    seconds: share.seconds,
                    fraction: share.fraction,
                    mark: zoneMark(index),
                    label: zoneLabel(index)
                )
            }
        }
    }

    private func zoneMark(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.marks(forZoneCount: report.zoneShares.count)
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.base }
        return colors[index]
    }

    private func zoneLabel(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.Label.marks(forZoneCount: report.zoneShares.count)
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.Label.base }
        return colors[index]
    }
}

private enum AnalysisLoadHelpTopic: String, Identifiable {
    case acute
    case chronic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .acute: AnalysisLoadHelp.acuteTitle
        case .chronic: AnalysisLoadHelp.chronicTitle
        }
    }

    var body: String {
        switch self {
        case .acute: AnalysisLoadHelp.acuteBody
        case .chronic: AnalysisLoadHelp.chronicBody
        }
    }
}

struct AnalysisLoadCard: View {
    var load: AnalysisLoadReport
    var health: AnalysisRecoveryHealth
    var expanded: Bool
    var onToggle: () -> Void
    @State private var helpTopic: AnalysisLoadHelpTopic?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AnalysisModuleHeader(title: "训练负荷与恢复", expanded: expanded, onToggle: onToggle)
            if expanded {
                HStack(alignment: .center, spacing: 12) {
                    loadRing
                    VStack(alignment: .leading, spacing: 8) {
                        metric("周负荷", load.weeklyLoad > 0 ? "\(Int(load.weeklyLoad.rounded()))" : AnalysisDashboard.missing)
                        metric(
                            AnalysisLoadHelp.acuteTitle,
                            load.acute.map { String(Int($0.rounded())) } ?? AnalysisDashboard.missing,
                            help: .acute
                        )
                        metric(
                            AnalysisLoadHelp.chronicTitle,
                            load.chronic.map { String(Int($0.rounded())) } ?? AnalysisDashboard.missing,
                            help: .chronic
                        )
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(load.fatigue ?? AnalysisDashboard.missing)
                            .font(SkyTheme.Font.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(SkyTheme.Color.ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text(load.recovery ?? AnalysisDashboard.missing)
                            .font(SkyTheme.Font.caption)
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                }
                if load.daily.contains(where: { $0.value > 0 }) {
                    AnalysisLineChart(
                        points: load.daily,
                        previous: [],
                        selectedIndex: .constant(nil),
                        unit: ""
                    )
                    .frame(height: 120)
                }
                healthChart("HRV", points: health.series.hrv, unit: "ms", digits: 0)
                healthChart("静息心率", points: health.series.restingHeartRate, unit: "bpm", digits: 0)
                healthChart("睡眠", points: health.series.sleepHours, unit: "小时", digits: 1)
                healthChart("最大摄氧量", points: health.series.vo2Max, unit: "ml/kg/min", digits: 1)
            }
        }
        .analysisDashboardCard()
        .sheet(item: $helpTopic) { topic in
            AnalysisLoadHelpSheet(title: topic.title, message: topic.body)
                .preferredColorScheme(.light)
        }
    }

    private var loadRing: some View {
        ZStack {
            Circle()
                .stroke(SkyTheme.Color.grouped, lineWidth: 8)
            Circle()
                .trim(from: 0, to: CGFloat(load.loadScore ?? 0) / 100)
                .stroke(SkyTheme.Color.primary, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(load.loadScore.map(String.init) ?? "—")
                    .font(.system(size: 20, weight: .bold))
                    .monospacedDigit()
                Text("训练负荷")
                    .font(.system(size: 10))
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
        }
        .frame(width: 84, height: 84)
    }

    private func metric(_ title: String, _ value: String, help: AnalysisLoadHelpTopic? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(value == AnalysisDashboard.missing ? SkyTheme.Color.secondary : SkyTheme.Color.ink)
                .monospacedDigit()
            HStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(SkyTheme.Color.secondary)
                if let help {
                    Button {
                        helpTopic = help
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title)说明")
                }
            }
        }
    }

    private func healthChart(_ title: String, points: [AnalysisTrendPoint], unit: String, digits: Int) -> some View {
        let stats = AnalysisDashboard.healthPeriodStats(points)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: CGFloat(RecordListCardLayout.analysisHealthTitleUnitGap)) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(SkyTheme.Color.secondary)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10))
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
            healthStatsRow(stats, digits: digits)
            if points.isEmpty || points.allSatisfy(\.missing) {
                Text(AnalysisDashboard.missing)
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 72)
            } else {
                AnalysisLineChart(
                    points: points,
                    previous: [],
                    selectedIndex: .constant(nil),
                    unit: unit,
                    showsPointValues: true
                )
                .frame(height: 136)
            }
        }
    }

    private func healthStatsRow(_ stats: AnalysisHealthPeriodStats, digits: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            healthStat("平均", stats.average, digits: digits)
            healthStat("最大", stats.maximum, digits: digits)
            healthStat("最小", stats.minimum, digits: digits)
            healthTrend(stats.trend)
            Spacer(minLength: 0)
        }
    }

    private func healthStat(_ title: String, _ value: Double?, digits: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(SkyTheme.Color.secondary)
            Text(healthValue(value, digits: digits))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(value == nil ? SkyTheme.Color.secondary : SkyTheme.Color.ink)
                .monospacedDigit()
        }
    }

    private func healthTrend(_ trend: AnalysisHealthTrend) -> some View {
        Group {
            switch trend {
            case .up:
                Image(systemName: "arrow.up")
                    .foregroundStyle(SkyTheme.Color.ink)
            case .down:
                Image(systemName: "arrow.down")
                    .foregroundStyle(SkyTheme.Color.ink)
            case .flat, .unknown:
                Text("—")
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .accessibilityLabel(trendLabel(trend))
    }

    private func trendLabel(_ trend: AnalysisHealthTrend) -> String {
        switch trend {
        case .up: return "上升"
        case .down: return "下降"
        case .flat: return "持平"
        case .unknown: return "暂无趋势"
        }
    }

    private func healthValue(_ value: Double?, digits: Int) -> String {
        guard let value else { return AnalysisDashboard.missing }
        if digits == 0 { return "\(Int(value.rounded()))" }
        return String(format: "%.\(digits)f", value)
    }
}

struct AnalysisLoadHelpSheet: View {
    var title: String
    var message: String
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: SkyTheme.Spacing.related) {
                Text(title)
                    .font(SkyTheme.Font.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: SkyTheme.Spacing.related)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.nickname)
                        .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.grouped, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            Text(message)
                .font(.system(size: bodySize, weight: .regular))
                .foregroundStyle(SkyTheme.Color.nickname)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SkyTheme.Color.card)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct AnalysisRecordsCard: View {
    var records: [AnalysisPersonalRecord]
    var expanded: Bool
    var onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnalysisModuleHeader(title: "个人纪录", expanded: expanded, onToggle: onToggle)
            if expanded {
                ForEach(records) { record in
                    if let id = record.workoutID {
                        NavigationLink(value: RecordRoute.detail(id)) {
                            recordRow(record, linked: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        recordRow(record, linked: false)
                    }
                }
            }
        }
        .analysisDashboardCard()
    }

    private func recordRow(_ record: AnalysisPersonalRecord, linked: Bool) -> some View {
        HStack {
            Text(record.title)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.ink)
            Spacer()
            Text(record.value)
                .font(SkyTheme.Font.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(record.value == AnalysisDashboard.missing ? SkyTheme.Color.secondary : SkyTheme.Color.ink)
                .monospacedDigit()
            if linked {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SkyTheme.Color.tertiary)
            }
        }
        .padding(.vertical, 6)
    }
}
