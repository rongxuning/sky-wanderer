import Foundation

/// Records-list sport menu.
///
/// The log has no stored filter. The left compass roulette is 全部 plus each
/// `SportKind` that actually appears in the loaded workouts, in
/// `SportKind.allCases` order. `apply` returns a new array for the rows on
/// screen. It does not insert, delete, or rewrite workout data, and it does not
/// change distance, pace, or load.
enum RecordListFilter {
    static func sports(in workouts: [WorkoutRecord]) -> [SportKind] {
        let present = Set(workouts.map(\.sport))
        return SportKind.allCases.filter { present.contains($0) }
    }

    static func apply(_ sport: SportKind?, to workouts: [WorkoutRecord]) -> [WorkoutRecord] {
        guard let sport else { return workouts }
        return workouts.filter { $0.sport == sport }
    }
}

/// Approved list-card measurements, in points.
///
/// The map is a fixed rectangle on the left (`mapWidth` × `mapHeight`). The
/// metrics stack height matches `mapHeight`. Distance is leading and duration
/// is trailing in equal halves. Secondary metrics are the value row only.
/// One to three cells use equal columns: first leading, middle centered, last
/// trailing, so the last cell shares duration’s right edge. Four cells use
/// equal gaps instead (`RecordListSecondarySpacing`). The map and the metrics
/// together sit 10pt inside every card edge.
enum RecordListCardLayout {
    /// Card height: vertical insets plus the fixed text / map height.
    static var standardHeight: Double {
        contentInsetVertical * 2 + standardTextBlock
    }
    static let contentInsetVertical = 10.0
    static let titleLine = 22.0
    /// Gap between the title row and the distance / duration row.
    static let titleToMiddle = 12.0
    /// Fits the 25pt distance / energy figure beside the 82pt-tall map.
    static let upperLine = 31.0
    /// Gap between the distance row and the secondary metrics.
    static let middleToBottom = 3.0
    static let lowerValueLine = 14.0
    static let mapLeading = 10.0
    static let mapToContent = 14.0
    static let contentTrailing = 10.0
    static let informationWidth = 220.0
    /// Horizontal gap reserved beside the sticky month title.
    /// Same value as `SkyTheme.Spacing.related`.
    static let headerGap = 8.0
    /// Sticky top chrome height below the status bar. Shared by every
    /// `SkyTopBar`, including records, analysis, routes, community, login,
    /// and pushed pages.
    static let headerBarHeight = 48.0
    /// Analysis top bar. Same height as every other `SkyTopBar`.
    static let analysisBannerHeight = headerBarHeight
    /// Legacy bottom inset under the old chip header row. Prefer
    /// `headerBarHeight` for the sticky chrome.
    static let filterBarBottom = 10.0
    /// Legacy chip metrics — kept for routes header height math.
    static let filterChipGap = 8.0
    static let filterChipPaddingH = 12.0
    static let filterChipPaddingV = 7.0
    /// Gap between the sticky header and the first scroll-area card.
    /// Shared by records, analysis, and routes.
    static let firstCardGap = 4.0
    /// Analysis modules sit on the same left and right edge as record-list cards.
    /// Record cards have no outer side margin, so this inset is 0.
    static let analysisModuleHorizontalInset = 0.0
    /// Inner horizontal inset of analysis modules. Matches record-list content
    /// now that the module edge is the screen edge.
    static let analysisModuleContentInset = mapLeading
    /// Vertical padding inside analysis modules. Unchanged from the card token.
    static let analysisModuleContentInsetVertical = 16.0
    /// Analysis modules meet the screen with square corners.
    static let analysisModuleCornerRadius = 0.0
    static let analysisDonutSide = 108.0
    static let analysisMixSideGap = 10.0
    /// Sport title, swatch, 次数, 消耗, 时长, and a percent, at the legend size.
    static let analysisMixLegendMinimumWidth = 220.0

    static func analysisMixLegendFitsBesideDonut(cardWidth: Double) -> Bool {
        let inner = cardWidth - analysisModuleContentInset * 2
        return inner >= analysisDonutSide + analysisMixSideGap + analysisMixLegendMinimumWidth
    }
    /// Overview grid. Four equal columns, matching the current 4×3 board.
    static let analysisOverviewColumns = 4.0
    static let analysisOverviewColumnGap = 8.0
    /// 平均心率 icon, value, unit, and caption. Every overview cell uses these.
    static let analysisOverviewIconSize = 11.0
    /// Laid-out icon box. One point wider than the symbol so every glyph shares one slot.
    static let analysisOverviewIconFrame = analysisOverviewIconSize + 1
    static let analysisOverviewIconGap = 2.0
    /// Value text starts after the shared icon slot and the shared icon gap.
    static let analysisOverviewValueLeading = analysisOverviewIconFrame + analysisOverviewIconGap
    /// Caption sits on the cell’s left edge, under the icon row.
    static let analysisOverviewCaptionLeading = 0.0
    /// Every overview value uses the shared board size. One long clock does not shrink alone.
    static let analysisOverviewValueScalesPerCell = false
    static let analysisOverviewRowGap = 12.0
    static let analysisOverviewValueFont = 15.0
    static let analysisOverviewUnitFont = 9.0
    /// Gap between an overview value and its unit.
    static let analysisOverviewUnitGap = 2.0
    static let analysisOverviewTitleFont = 10.0
    /// Longest 总时长 the overview must show without shrinking one cell alone.
    static let analysisOverviewDurationSample = "999:00:00"
    /// Bold tabular digit width as a fraction of the value font size.
    static let analysisOverviewDigitWidthFactor = 0.62
    /// Gap between 训练趋势 and 对比.
    static let analysisTrendTitleGap = 6.0
    /// The selected point is drawn on the chart. The footer keeps 平均 and 峰值 only.
    static let analysisTrendShowsSelectedBelowChart = false
    /// Room for the y-axis labels on the left of the trend plot.
    static let analysisTrendPlotLeading = 28.0
    /// Two-line week label such as `12/27` at the 9pt axis size.
    static let analysisTrendWeekLabelWidth = 28.0
    /// Half of the last week label, so `12/27` and `周日` stay inside the chart.
    static let analysisTrendPlotTrailing = analysisTrendWeekLabelWidth / 2
    /// Selected-point capsule stays this far from either chart edge.
    static let analysisTrendCalloutInset = 36.0
    /// Half-width of an 8pt node value such as `52.1`.
    static let analysisTrendPointValueHalfWidth = 12.0
    /// Health-chart stat title, such as 平均.
    static let analysisHealthStatTitleFont = 11.0
    static let analysisHealthStatValueFont = 13.0
    static let analysisHealthStatInnerGap = 3.0
    static let analysisHealthStatsGap = 10.0
    static let analysisHealthTrendWidth = 14.0
    static let analysisHealthTitleFont = 11.0
    static let analysisHealthUnitFont = 10.0
    static let analysisHealthTitleUnitGap = 6.0
    /// Month and year charts keep this slot so dense days stay readable.
    static let analysisTrendPointSlot = 36.0
    /// Week and shorter series stay inside the card. Longer series may scroll.
    static let analysisTrendScrollAfterPoints = 8.0

    static func analysisTrendChartWidth(boardWidth: Double, pointCount: Int) -> Double {
        guard Double(pointCount) > analysisTrendScrollAfterPoints else { return boardWidth }
        return max(boardWidth, Double(pointCount) * analysisTrendPointSlot)
    }

    /// Right edge of the last x-axis label, centered on the last plot point.
    static func analysisTrendLastLabelTrailing(chartWidth: Double) -> Double {
        let plotMaxX = chartWidth - analysisTrendPlotTrailing
        return plotMaxX + analysisTrendWeekLabelWidth / 2
    }

    /// Keeps a node value inside the plot so the first label stays off the y-axis ticks.
    static func analysisTrendPointValueX(nodeX: Double, plotMinX: Double, plotMaxX: Double) -> Double {
        let half = analysisTrendPointValueHalfWidth
        let minX = plotMinX + half
        let maxX = plotMaxX - half
        if minX > maxX { return (plotMinX + plotMaxX) / 2 }
        return min(max(nodeX, minX), maxX)
    }

    /// Width of 平均, 最大, 最小, and the trend arrow. The unit sits on the title.
    static func analysisHealthStatsRowWidth(sample: String) -> Double {
        let titleWidth = analysisHealthStatTitleFont * 2
        let valueWidth = analysisHealthStatValueFont * analysisOverviewDigitWidthFactor * Double(sample.count)
        let stat = titleWidth + analysisHealthStatInnerGap + valueWidth
        return stat * 3 + analysisHealthStatsGap * 3 + analysisHealthTrendWidth
    }

    static func analysisHealthStatsFit(cardWidth: Double, sample: String) -> Bool {
        cardWidth - analysisModuleContentInset * 2 >= analysisHealthStatsRowWidth(sample: sample)
    }

    static func analysisHealthTitleWidth(title: String, unit: String) -> Double {
        let titleWidth = analysisHealthTitleFont * Double(title.count)
        guard !unit.isEmpty else { return titleWidth }
        return titleWidth + analysisHealthTitleUnitGap + analysisHealthUnitFont * Double(unit.count)
    }

    static func analysisOverviewCellWidth(boardWidth: Double) -> Double {
        let inner = boardWidth - analysisModuleContentInset * 2
        let gaps = analysisOverviewColumnGap * (analysisOverviewColumns - 1)
        return max(0, (inner - gaps) / analysisOverviewColumns)
    }

    /// Width of one overview unit. Each character is budgeted at a full em,
    /// because Latin letters such as `m` are wider than a tabular digit.
    static func analysisOverviewUnitWidth(_ unit: String) -> Double {
        guard !unit.isEmpty else { return 0 }
        return analysisOverviewUnitFont * Double(unit.count)
    }

    /// Laid-out width of one overview value, including the icon slot, gap, and unit.
    static func analysisOverviewContentWidth(value: String, unit: String, valueSize: Double) -> Double {
        let shownUnit = (unit.isEmpty || value == "—") ? "" : unit
        let valueWidth = valueSize * analysisOverviewDigitWidthFactor * Double(value.count)
        let unitWidth = shownUnit.isEmpty ? 0 : analysisOverviewUnitGap + analysisOverviewUnitWidth(shownUnit)
        return analysisOverviewValueLeading + valueWidth + unitWidth
    }

    /// One value size for every overview metric. Stays at the 平均心率 15pt
    /// when `999:00:00` fits beside the icon; otherwise every value uses the
    /// largest size that still fits that clock.
    static func analysisOverviewValueFontSize(boardWidth: Double) -> Double {
        analysisOverviewValueFontSize(
            boardWidth: boardWidth,
            samples: [(analysisOverviewDurationSample, "")]
        )
    }

    /// One value size for the metrics actually on this board. The size shrinks
    /// together when a clock, a unit, or both would otherwise leave the cell.
    static func analysisOverviewValueFontSize(boardWidth: Double, samples: [(String, String)]) -> Double {
        let cell = analysisOverviewCellWidth(boardWidth: boardWidth)
        let pairs = samples.isEmpty ? [(analysisOverviewDurationSample, "")] : samples
        var size = analysisOverviewValueFont
        for (value, unit) in pairs {
            let shownUnit = (unit.isEmpty || value == "—") ? "" : unit
            let unitWidth = shownUnit.isEmpty ? 0 : analysisOverviewUnitGap + analysisOverviewUnitWidth(shownUnit)
            let available = cell - analysisOverviewValueLeading - unitWidth
            let chars = Double(max(value.count, 1))
            guard analysisOverviewDigitWidthFactor > 0, chars > 0 else { continue }
            if available <= 0 {
                size = min(size, 1)
                continue
            }
            let natural = analysisOverviewValueFont * analysisOverviewDigitWidthFactor * chars
            if natural <= available { continue }
            size = min(size, available / (analysisOverviewDigitWidthFactor * chars))
        }
        return max(size, 1)
    }
    /// Analysis 周/月/年/总 capsule cell (fits inside `headerBarHeight`).
    static let analysisPeriodCell = 28.0
    /// Label inside each analysis period cell.
    static let analysisPeriodFont = 12.0
    /// Inset of the selected white circle from the cell edge.
    static let analysisPeriodCircleInset = 2.0
    /// Outer padding around the period cells inside the dark capsule.
    static let analysisPeriodCapsulePad = 2.0
    /// Value size on 总-mode year cards. Label is `analysisYearLabelFont`.
    static let analysisYearValueFont = 15.0
    /// Label size on 总-mode year cards — 4pt under the value.
    static let analysisYearLabelFont = analysisYearValueFont - 4.0
    /// Top inset of an in-list year-month label. Half of `SkyTheme.Spacing.section`.
    static let monthSectionTop = 12.0
    /// Bottom inset under an in-list year-month label before the first card.
    static let monthSectionBottom = 8.0
    /// Leading inset for in-list month titles. Matches `mapLeading` so the
    /// year-month lines up with the card map’s left edge.
    static let monthSectionLeading = mapLeading
    /// Trailing inset for the full-bleed month band.
    static let monthSectionTrailing = 16.0
    /// Leading accent bar retired — cards no longer draw a colored stripe.
    static let accentBarWidth = 0.0
    /// Thumbnail corner. Slightly tighter than `SkyTheme.Radius.chip`.
    static let mapCorner = 4.0
    /// Fallback / pending stroke width inside the plate before the basemap lands.
    static let mapTrackLineWidth = 3.5
    /// Matches `TrackPaint.recordListInnerPoints` on the baked basemap plate.
    static let mapTrackBasemapLineWidth = 5.0
    /// Gap between the track bounding box (long axis) and the thumbnail edge.
    /// 5pt clears the basemap stroke (half of 5) and the canvas end dot.
    static let mapTrackEdgePad = 5.0
    /// Fixed map plate width.
    static let mapWidth = 88.0
    /// Fixed map plate height. Same as `standardTextBlock`.
    static let mapHeight = 82.0

    static var lowerBlock: Double {
        lowerValueLine
    }

    static var standardTextBlock: Double {
        titleLine
            + titleToMiddle
            + upperLine
            + middleToBottom
            + lowerBlock
    }

    /// Shorter map axis. Used for stroke-pad math and legacy `mapSide` callers.
    static var mapSide: Double { mapHeight }

    /// Disk / cache token for the plate size, e.g. `88x82`.
    static var mapSizeToken: String {
        "\(Int(mapWidth))x\(Int(mapHeight))"
    }

    /// `mapTrackEdgePad` as a fraction of `mapHeight`. Long axis meets this inset;
    /// short axis stays centered with more margin.
    static var mapTrackInsetFraction: Double { mapTrackEdgePad / mapHeight }

    static var standardMapBlock: Double {
        mapHeight
    }

    /// Width of the right data region inside the card.
    static func informationWidth(cardWidth: Double) -> Double {
        let room = cardWidth - mapLeading - mapWidth - mapToContent - contentTrailing
        return min(informationWidth, max(0, room))
    }
}

/// List-card chrome. Duration uses light gray (`secondary`). Sport title,
/// distance, and energy share `ink` (`labelHex`). Start time and month titles
/// use `starryGray` (`dateHex`). Thumbnail tracks still use `distanceHex`.
/// Legacy chip / energy hexes stay for older checks.
enum RecordListChrome {
    static let labelHex: UInt32 = 0x1C1C1E
    /// Month titles and card start time. Same value as `SkyTheme.Color.starryGray`.
    static let dateHex: UInt32 = 0x2C2C2E
    /// Legacy dark chip fill. List cards no longer paint a chip background.
    static let chipFillHex: UInt32 = 0x3A3A3C
    /// Training duration on the list card. Same value as `SkyTheme.Color.secondary`.
    static let durationHex: UInt32 = 0x8E8E93
    /// Thumbnail track stroke. Same value as `SkyTheme.Color.recordDistance`.
    /// List distance text uses `labelHex`, not this blue.
    static let distanceHex: UInt32 = 0x1E7DD6
    /// Legacy energy figure. List energy text uses `labelHex`.
    /// Same value as `SkyTheme.Color.Metric.energy` for detail / older checks.
    static let energyHex: UInt32 = 0xC2183B

    /// List sport title and primary figures — always ink, no colored chip.
    static func accentHex(for sport: SportKind) -> UInt32 {
        _ = sport
        return labelHex
    }
}

/// What the list card draws on the left plate.
enum RecordListThumbnailKind: Equatable {
    /// GPS polyline, two or more points.
    case track
    /// One start coordinate — neighborhood map with a round pin.
    case startPoint
    /// No usable coordinate. Every sport uses the full-color
    /// `RecordEmptyMark` plate. 力量 / 综合 still set
    /// `listUsesStartLocationMap` so a start fix draws the pin map instead.
    case swatch

    static func resolve(routeCount: Int) -> RecordListThumbnailKind {
        if routeCount >= 2 { return .track }
        if routeCount == 1 { return .startPoint }
        return .swatch
    }
}

/// How a route sits inside the square record thumbnail.
///
/// The longer ground axis meets the 5pt edge pad on both sides. The shorter
/// axis stays centered with more margin. Horizontally and vertically the track
/// is centered; at least one axis is flush to the inset. The full-screen 1.6×
/// map fit is not used here.
enum RecordThumbnailFit {
    struct Frame {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    /// Normalized frame inside a unit-square thumbnail.
    /// `width` and `height` are the track extent in the same ground units.
    static func normalizedFrame(width: Double, height: Double) -> Frame {
        let inset = RecordListCardLayout.mapTrackInsetFraction
        let inner = max(1 - inset * 2, 0.01)
        let spanX = max(width, 0)
        let spanY = max(height, 0)
        let limit = max(spanX, spanY, 1e-9)
        let drawWidth = inner * (spanX / limit)
        let drawHeight = inner * (spanY / limit)
        return Frame(
            x: (1 - drawWidth) / 2,
            y: (1 - drawHeight) / 2,
            width: drawWidth,
            height: drawHeight
        )
    }

    /// How much to grow an aspect-filled map rect so a point pad survives.
    /// Used when framing without relying on MapKit `edgePadding` alone.
    static func visibleMapScale(side: Double, edgePad: Double) -> Double {
        let usable = max(side - edgePad * 2, 1)
        return side / usable
    }
}

/// Lower row, left to right. Heart rate, pace, load, score.
/// Cadence and the motivation line are not list-card columns.
enum RecordListMetricColumn: String, CaseIterable {
    case heartRate
    case pace
    case load
    case score

    var unit: String {
        switch self {
        case .heartRate: return "次/分"
        case .pace: return "分/公里"
        case .load: return "TL"
        case .score: return "评分"
        }
    }
}

/// One secondary metric that has a value to draw on the list card.
struct RecordListSecondaryMetric: Equatable, Identifiable {
    var column: RecordListMetricColumn
    var value: String

    var id: String { column.rawValue }
    var unit: String { column.unit }

    /// Heart rate, pace, load, score — skip missing cells, keep order.
    static func visible(in workout: WorkoutRecord) -> [RecordListSecondaryMetric] {
        var items: [RecordListSecondaryMetric] = []
        let heart = RecordListCardText.heartRate(workout.resolvedAverageHeartRate)
        if heart != "—" {
            items.append(RecordListSecondaryMetric(column: .heartRate, value: heart))
        }
        if workout.sport.listShowsRouteMetrics {
            let pace = RecordListCardText.pace(workout.averagePaceSecPerKm)
            if pace != "—" {
                items.append(RecordListSecondaryMetric(column: .pace, value: pace))
            }
        }
        let load = RecordListCardText.load(workout.sessionLoad)
        if load != "—" {
            items.append(RecordListSecondaryMetric(column: .load, value: load))
        }
        let score = RecordListCardText.score(of: workout)
        if score != "—" {
            items.append(RecordListSecondaryMetric(column: .score, value: score))
        }
        return items
    }
}

/// Horizontal alignment inside an equal-width secondary column.
/// First leading, middle centered, last trailing — so three cells read evenly
/// and the last cell shares the duration’s right edge.
/// Used only when `RecordListSecondaryDistribution` is `equalColumns`.
enum RecordListSecondaryColumnAlign: Equatable {
    case leading
    case center
    case trailing

    static func resolve(index: Int, count: Int) -> RecordListSecondaryColumnAlign {
        guard count > 1 else { return .leading }
        if index == 0 { return .leading }
        if index == count - 1 { return .trailing }
        return .center
    }
}

/// How the lower metric row shares the track.
enum RecordListSecondaryDistribution: Equatable {
    /// Equal-width columns. Alignment comes from `RecordListSecondaryColumnAlign`.
    case equalColumns
    /// Intrinsic widths and equal gaps. First cell leading, last cell trailing.
    case evenGaps

    /// Four cells in equal columns do not space evenly. The two centered
    /// middles (配速 and 负荷) sit one column apart at their centers, so the
    /// gap between them is tighter than the gaps beside 心率 and 评分.
    /// Even gaps keep the first cell on the distance’s leading edge and the
    /// last on the duration’s trailing edge, with the same space between each pair.
    static func resolve(count: Int) -> RecordListSecondaryDistribution {
        count >= 4 ? .evenGaps : .equalColumns
    }
}

/// Frames for the even-gap secondary row. Foundation-only so the list check
/// can lock the spacing without SwiftUI.
enum RecordListSecondarySpacing {
    struct Frame: Equatable {
        var x: Double
        var width: Double
    }

    /// Places each cell at its own width across `rowWidth`.
    /// The first cell starts at 0. The last cell ends at `rowWidth`.
    /// Leftover width is split into equal gaps. When the cells are wider
    /// than the row, each width scales down by the same factor and the gaps
    /// are 0, so the row still ends on the trailing edge.
    static func evenGapFrames(cellWidths: [Double], rowWidth: Double) -> [Frame] {
        guard !cellWidths.isEmpty else { return [] }
        var widths = cellWidths.map { $0.isFinite ? max(0, $0) : 0 }
        let row = rowWidth.isFinite ? max(0, rowWidth) : 0
        if widths.count == 1 {
            let width = row > 0 ? min(widths[0], row) : widths[0]
            return [Frame(x: 0, width: width)]
        }
        let content = widths.reduce(0, +)
        if content > row, content > 0 {
            let scale = row / content
            widths = widths.map { $0 * scale }
        }
        let fitted = widths.reduce(0, +)
        let gap = (row - fitted) / Double(widths.count - 1)
        var x = 0.0
        return widths.map { width in
            let frame = Frame(x: x, width: width)
            x += width + gap
            return frame
        }
    }
}

/// Strings drawn on a record card. Missing numbers stay 「—」 for formatters;
/// the list hides those cells instead of drawing the dash.
/// Distance keeps 公里. Pace keeps the minute and second marks.
/// Heart rate, load, and score are the number only.
enum RecordListCardText {
    /// Shanghai clock, matching the rest of the log. No seconds.
    /// Example: `2026-11-21 15:52 星期六`.
    static func started(_ date: Date) -> String {
        let day = startFormatter.string(from: date)
        let index = max(0, min(6, calendar.component(.weekday, from: date) - 1))
        return "\(day) 星期\(weekdays[index])"
    }

    /// Training duration, `HH:mm:ss`. Hours grow past 99 instead of clipping.
    static func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    }

    /// Two decimals and 公里, or 「—」 at or below 1 meter.
    static func distance(_ meters: Double) -> String {
        guard meters.isFinite, meters > 1 else { return "—" }
        return String(format: "%.2f", meters / 1000) + "公里"
    }

    /// Whole kilocalories and 千卡, or 「—」 when none were recorded.
    static func energy(_ kilocalories: Double) -> String {
        guard kilocalories.isFinite, kilocalories >= 0.5 else { return "—" }
        return "\(Int(kilocalories.rounded()))千卡"
    }

    static func pace(_ secondsPerKm: Double) -> String {
        Format.pace(secondsPerKm)
    }

    static func heartRate(_ beatsPerMinute: Double) -> String {
        Format.integer(beatsPerMinute)
    }

    static func load(_ load: Int) -> String {
        load > 0 ? "\(load)" : "—"
    }

    /// Weighted composite of this workout's eight axes. `0` stays 「—」 and the cell is omitted.
    static func score(of workout: WorkoutRecord) -> String {
        let composite = AnalysisScore.session(workout).composite
        return composite > 0 ? "\(composite)" : "—"
    }

    private static let startFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private static let weekdays = ["日", "一", "二", "三", "四", "五", "六"]
}

/// Copy for the load and score explanation.
///
/// Load is the existing Edwards TRIMP integer from `TrainingEstimate.sessionLoad`.
/// The list score is `AnalysisScore.session`'s composite for this workout. It is
/// not the analysis page's duration-weighted heart-rate intensity, and it is not stored.
enum RecordMetricHelp {
    static let title = "指标说明"
    static let loadTitle = "训练负荷"
    static let loadBody = "单次负荷是 Edwards TRIMP 的整数。各心率区间的训练分钟分别乘 1、2、3、4、5，相加后四舍五入。乳酸阈七区的后三档仍乘 5。区间来自『我的 → 心率区间』。有心率序列时按各区时间计算，暂停空档不计入。没有序列、但平均心率大于 0 时，整段训练时间记入该心率所在的区间。没有可用心率时，列表不展示负荷。"
    static let scoreTitle = "训练评分"
    static let scoreBody = "单次评分是这一次八维的加权综合分，0 到 100。体力、力量、爆发、多样、技术、经验、意志、恢复只看这一次的心率区间、爬升、时长和跑姿，不读其他日子。权重与分析页八维相同。分析页另有一项训练评分：有心率的记录按平均心率除以 180、上限 100，再按经过时间加权，和这一格不是同一个数。综合分为 0 时列表不展示评分。"
    static let missing = "没有数值的指标不出现在列表卡片上，不是 0。"
}

/// Copy for the analysis load card's acute and chronic explanations.
///
/// Both values are the existing EWMA of daily Edwards TRIMP in
/// `AnalysisDashboard.load`: 7 days for acute, 42 days for chronic.
/// Session load is `TrainingEstimate.sessionLoad`.
enum AnalysisLoadHelp {
    static let acuteTitle = "急性负荷"
    static let acuteBody = "急性负荷表示最近的训练负荷。它是每日训练负荷的指数加权平均，时间常数 7 日。每天的负荷是当天各次训练负荷之和，休息日记为 0。单次负荷是 Edwards TRIMP 的整数：各心率区间的训练分钟分别乘 1、2、3、4、5，相加后四舍五入。乳酸阈七区的后三档仍乘 5。区间来自『我的 → 心率区间』。从有记录的第一天起算到当前统计截止日，每天用当天负荷把当前值往当天负荷拉近 1/7。页面显示四舍五入后的整数。没有负荷记录时显示暂无数据。"
    static let chronicTitle = "慢性负荷"
    static let chronicBody = "慢性负荷表示更长时间的训练基数。它是每日训练负荷的指数加权平均，时间常数 42 日。每天的负荷是当天各次训练负荷之和，休息日记为 0。单次负荷是 Edwards TRIMP 的整数：各心率区间的训练分钟分别乘 1、2、3、4、5，相加后四舍五入。乳酸阈七区的后三档仍乘 5。区间来自『我的 → 心率区间』。从有记录的第一天起算到当前统计截止日，每天用当天负荷把当前值往当天负荷拉近 1/42。页面显示四舍五入后的整数。没有负荷记录时显示暂无数据。"
}
