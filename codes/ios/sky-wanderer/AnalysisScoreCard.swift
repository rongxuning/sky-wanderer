import SwiftUI

/// Top-right 周/月/年/总 control. Dark capsule; selected cell uses a sliding white circle.
private struct AnalysisPeriodSwitcher: View {
    @Binding var window: StatsWindow
    @Namespace private var selectionNamespace

    private var cell: CGFloat { CGFloat(RecordListCardLayout.analysisPeriodCell) }
    private var fontSize: CGFloat { CGFloat(RecordListCardLayout.analysisPeriodFont) }
    private var circleInset: CGFloat { CGFloat(RecordListCardLayout.analysisPeriodCircleInset) }
    private var capsulePad: CGFloat { CGFloat(RecordListCardLayout.analysisPeriodCapsulePad) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(StatsWindow.allCases) { item in
                let selected = window == item
                Button {
                    window = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(
                            selected ? SkyTheme.Color.ink : SkyTheme.Color.onStarryGray
                        )
                        .frame(width: cell, height: cell)
                        .background {
                            if selected {
                                Circle()
                                    .fill(SkyTheme.Color.onPrimary)
                                    .padding(circleInset)
                                    .matchedGeometryEffect(id: "periodDot", in: selectionNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(capsulePad)
        .background(SkyTheme.Color.starryGray, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(SkyTheme.Color.onPrimary.opacity(0.12), lineWidth: 0.5)
        }
        .animation(.easeInOut(duration: 0.18), value: window)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("时间范围")
    }
}

/// Analysis tab body. Sticky date + top-right 周/月/年/总 capsule (record-list
/// top mask), then calendar / year cards, then training stats and score modules.
struct AnalysisBoard: View {
    @EnvironmentObject private var app: PhoneAppState
    @State private var window: StatsWindow = .week
    /// Anchor for the selected 周/月/年. Stats, calendar, and the eight-axis score follow this day.
    @State private var periodAnchor = Date()
    @State private var showsPeriodPicker = false
    /// Year shown in the header picker. In 年 mode the chevrons also move `periodAnchor`.
    @State private var pickerYear = AnalysisPeriodCalendar.shanghai.component(.year, from: Date())
    /// Same Dynamic Type base as the records sticky month title.
    @ScaledMetric(relativeTo: .title3) private var periodTitleSize: CGFloat = 20

    private var stats: TrainingStats {
        RecordStats.make(workouts: app.workouts, window: window, now: periodAnchor)
    }

    /// Eight axes for the selected period, from the workouts already stored in `phone.json`.
    /// Nothing is written back, so an app update recomputes from those records.
    /// `Date()` only cuts off a period that has not finished yet.
    private var scoreModel: AnalysisScoreCardModel {
        AnalysisPeriodScore.card(
            workouts: app.workouts,
            window: window,
            anchor: periodAnchor,
            now: Date()
        )
    }

    private var earliestWorkout: Date? {
        app.workouts.map(\.start).min()
    }

    private var periodTitle: String {
        AnalysisPeriodTitle.make(
            window: window,
            anchor: periodAnchor,
            earliestWorkout: earliestWorkout,
            now: periodAnchor
        )
    }

    private var trainingDayKeys: Set<DateComponents> {
        AnalysisCalendarLayout.trainingDayKeys(workouts: app.workouts)
    }

    var body: some View {
        let moduleGap = SkyTheme.Spacing.section / 2
        return VStack(spacing: 0) {
            periodHeader
            ScrollView {
                VStack(spacing: moduleGap) {
                    // Year cards keep their own horizontal scroll.
                    // Week and month calendars swipe to the adjacent week or month.
                    // Stats and score modules still swipe across 周/月/年/总.
                    periodLead(stats)
                        .simultaneousGesture(periodSwipeGesture)
                    periodBody
                        .simultaneousGesture(calendarPeriodSwipeGesture)
                    statsCard(stats)
                        .simultaneousGesture(periodSwipeGesture)
                    AnalysisScoreCardView(model: scoreModel)
                        .simultaneousGesture(periodSwipeGesture)
                    AnalysisTrendsCard(
                        model: scoreModel,
                        title: AnalysisPeriodScore.title(for: window),
                        trainingScore: Int(stats.trainingScore.rounded())
                    )
                        .simultaneousGesture(periodSwipeGesture)
                }
                .padding(.top, CGFloat(RecordListCardLayout.firstCardGap))
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(true, for: .top)
            .contentMargins(.top, 0, for: .scrollContent)
        }
        .background(SkyTheme.Color.grouped)
        .sheet(isPresented: $showsPeriodPicker) {
            AnalysisYearMonthPicker(
                year: pickerYear,
                highlightedMonth: highlightedPickerMonth,
                canRetreatYear: pickerYear > selectableYears.lowerBound,
                canAdvanceYear: pickerYear < selectableYears.upperBound,
                onRetreatYear: { movePickerYear(by: -1) },
                onAdvanceYear: { movePickerYear(by: 1) },
                onSelectMonth: selectPickerMonth
            )
            .presentationDetents([.height(336)])
            .presentationDragIndicator(.visible)
            .presentationBackground(SkyTheme.Color.background)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.18), value: window)
        .animation(.easeInOut(duration: 0.18), value: periodAnchor)
    }

    /// Same 40pt top mask as records: leading date, trailing period capsule.
    /// The date opens a year-month picker. 周/月 stay on that mode; 年/总 land on 月.
    private var periodHeader: some View {
        HStack(alignment: .center, spacing: CGFloat(RecordListCardLayout.headerGap)) {
            Button {
                pickerYear = AnalysisPeriodCalendar.shanghai.component(.year, from: periodAnchor)
                showsPeriodPicker = true
            } label: {
                HStack(spacing: 4) {
                    Text(periodTitle)
                        .font(.system(size: periodTitleSize, weight: .bold))
                        .foregroundStyle(SkyTheme.Color.starryGray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(SkyTheme.Color.starryGray)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityLabel(periodTitle)
            .accessibilityHint("选择年月")
            .accessibilityAddTraits(.isHeader)
            AnalysisPeriodSwitcher(window: $window)
        }
        .padding(.leading, SkyTheme.Spacing.screenInset)
        .padding(.trailing, SkyTheme.Spacing.screenInset)
        .frame(height: CGFloat(RecordListCardLayout.headerBarHeight), alignment: .center)
        .background(SkyTheme.Color.grouped, ignoresSafeAreaEdges: .top)
        .zIndex(1)
    }

    private var periodSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded(handlePeriodSwipe)
    }

    /// Week and month calendars page to the neighbor. Year still changes 周/月/年/总.
    /// Ignored in 总 so year-card horizontal scrolling wins.
    private var calendarPeriodSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded { value in
                switch window {
                case .week, .month:
                    shiftCalendar(by: value.translation)
                case .year:
                    handlePeriodSwipe(value)
                case .all:
                    break
                }
            }
    }

    private var selectableYears: ClosedRange<Int> {
        AnalysisPeriodAnchor.selectableYears(
            anchor: periodAnchor,
            earliestWorkout: earliestWorkout,
            now: Date()
        )
    }

    /// Month cell to mark. Only while the picker year is the week or month on screen.
    private var highlightedPickerMonth: Int? {
        guard window == .week || window == .month else { return nil }
        let parts = AnalysisPeriodCalendar.shanghai.dateComponents([.year, .month], from: periodAnchor)
        guard parts.year == pickerYear else { return nil }
        return parts.month
    }

    private func movePickerYear(by delta: Int) {
        let next = pickerYear + delta
        guard selectableYears.contains(next) else { return }
        pickerYear = next
        if window == .year {
            periodAnchor = AnalysisPeriodAnchor.year(next)
        }
    }

    private func selectPickerMonth(_ month: Int) {
        periodAnchor = AnalysisPeriodAnchor.anchored(
            year: pickerYear,
            month: month,
            preservingDayFrom: periodAnchor
        )
        if window == .year || window == .all {
            window = .month
        }
        showsPeriodPicker = false
    }

    private func shiftCalendar(by translation: CGSize) {
        let horizontal = abs(translation.width)
        let vertical = abs(translation.height)
        guard horizontal > vertical else { return }
        guard let next = AnalysisPeriodAnchor.shift(
            anchor: periodAnchor,
            window: window,
            translationWidth: Double(translation.width)
        ) else { return }
        periodAnchor = next
    }

    private func shiftCalendar(by delta: Int) {
        guard let next = AnalysisPeriodAnchor.shift(
            anchor: periodAnchor,
            window: window,
            by: delta
        ) else { return }
        periodAnchor = next
    }

    private func handlePeriodSwipe(_ value: DragGesture.Value) {
        let horizontal = abs(value.translation.width)
        let vertical = abs(value.translation.height)
        guard horizontal > vertical else { return }
        guard let next = AnalysisPeriodPaging.shift(
            from: window,
            translationWidth: Double(value.translation.width)
        ) else { return }
        window = next
    }

    @ViewBuilder
    private var periodBody: some View {
        switch window {
        case .week:
            AnalysisCalendarModule(
                weekdayOnly: true,
                days: AnalysisCalendarLayout.weekDays(
                    anchor: periodAnchor,
                    trainingDays: trainingDayKeys
                )
            )
            .accessibilityAction(named: "上一周") { shiftCalendar(by: -1) }
            .accessibilityAction(named: "下一周") { shiftCalendar(by: 1) }
        case .month:
            AnalysisCalendarModule(
                weekdayOnly: false,
                days: AnalysisCalendarLayout.monthDays(
                    anchor: periodAnchor,
                    trainingDays: trainingDayKeys
                )
            )
            .accessibilityAction(named: "上一月") { shiftCalendar(by: -1) }
            .accessibilityAction(named: "下一月") { shiftCalendar(by: 1) }
        case .year:
            AnalysisYearMonthsModule(
                months: AnalysisCalendarLayout.yearMonths(
                    anchor: periodAnchor,
                    trainingMonths: AnalysisCalendarLayout.trainingMonths(
                        workouts: app.workouts,
                        year: AnalysisPeriodCalendar.shanghai.component(.year, from: periodAnchor)
                    )
                ),
                onSelectMonth: { month in
                    let year = AnalysisPeriodCalendar.shanghai.component(.year, from: periodAnchor)
                    periodAnchor = AnalysisPeriodAnchor.month(year: year, month: month)
                    window = .month
                }
            )
        case .all:
            AnalysisYearSummariesModule(
                summaries: AnalysisYearSummaries.make(workouts: app.workouts),
                onSelectYear: { year in
                    periodAnchor = AnalysisPeriodAnchor.year(year)
                    window = .year
                }
            )
        }
    }

    /// First-screen scan figure. The period capsule stays the solid control above it.
    private func periodLead(_ stats: TrainingStats) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(distanceText(stats))
                .font(SkyTheme.Font.largeTitle)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("总距离")
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .accessibilityElement(children: .combine)
    }

    private func statsCard(_ stats: TrainingStats) -> some View {
        statsGrid(stats)
            .analysisCardSurface()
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
            ("训练评分", scoreText(stats)),
            ("总消耗", energyText(stats)),
            ("总训练次数", countText(stats))
        ]
        return VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            ForEach(0..<(cells.count / 2), id: \.self) { row in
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

    private func energyText(_ stats: TrainingStats) -> String {
        guard stats.totalEnergyKilocalories > 0 else { return "—" }
        return "\(Int(stats.totalEnergyKilocalories.rounded())) 千卡"
    }

    private func countText(_ stats: TrainingStats) -> String {
        "\(stats.count) 次"
    }
}

/// Week row or month grid. Weekday header is always 一…日; training days use primary.
private struct AnalysisCalendarModule: View {
    var weekdayOnly: Bool
    var days: [AnalysisCalendarDay]

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 0),
        count: 7
    )

    var body: some View {
        VStack(spacing: SkyTheme.Spacing.related) {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(AnalysisCalendarLayout.weekdayTitles, id: \.self) { title in
                    Text(title)
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
            }
            LazyVGrid(columns: columns, spacing: weekdayOnly ? 0 : 6) {
                ForEach(days) { day in
                    dayCell(day)
                }
            }
        }
        .analysisCardSurface()
        .accessibilityElement(children: .contain)
    }

    private func dayCell(_ day: AnalysisCalendarDay) -> some View {
        let showsNumber = day.inPeriod || weekdayOnly
        return Text(showsNumber ? "\(day.dayNumber)" : "")
            .font(SkyTheme.Font.subheadline)
            .fontWeight(day.hasTraining ? .semibold : .regular)
            .foregroundStyle(dayColor(day))
            .frame(maxWidth: .infinity, minHeight: 32)
            .background {
                if day.hasTraining {
                    Circle()
                        .fill(SkyTheme.Color.primary.opacity(0.14))
                        .frame(width: 32, height: 32)
                }
            }
            .accessibilityLabel(dayAccessibility(day))
            .accessibilityHidden(!showsNumber)
    }

    private func dayColor(_ day: AnalysisCalendarDay) -> Color {
        if !day.inPeriod, !weekdayOnly { return .clear }
        if day.hasTraining { return SkyTheme.Color.primary }
        return SkyTheme.Color.ink
    }

    private func dayAccessibility(_ day: AnalysisCalendarDay) -> String {
        let stamp = Format.dayTime(day.date)
        if day.hasTraining {
            return "\(stamp)，有训练"
        }
        return stamp
    }
}

/// Year mode: twelve months; months with workouts use primary. Tap opens 月 for that month.
private struct AnalysisYearMonthsModule: View {
    var months: [(month: Int, hasTraining: Bool)]
    var onSelectMonth: (Int) -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 8),
        count: 4
    )

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(months, id: \.month) { item in
                Button {
                    onSelectMonth(item.month)
                } label: {
                    Text("\(item.month)月")
                        .font(SkyTheme.Font.subheadline)
                        .fontWeight(item.hasTraining ? .semibold : .regular)
                        .foregroundStyle(item.hasTraining ? SkyTheme.Color.primary : SkyTheme.Color.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if item.hasTraining {
                                RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous)
                                    .fill(SkyTheme.Color.primary.opacity(0.12))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    item.hasTraining ? "\(item.month)月，有训练" : "\(item.month)月"
                )
                .accessibilityHint("打开月视图")
            }
        }
        .analysisCardSurface()
    }
}

/// Total mode: year cards in one horizontal row — 本年度 leftmost, older years
/// to the right (newest → oldest). Each card stacks year / distance / time /
/// energy as four rows. Swipe sideways when there is more than one. Tap opens
/// 年 for that year.
private struct AnalysisYearSummariesModule: View {
    var summaries: [AnalysisYearSummary]
    var onSelectYear: (Int) -> Void

    /// Leave a sliver of the next card so the row reads as scrollable.
    private static let peekRatio: CGFloat = 0.88
    private static let cardGap = SkyTheme.Spacing.section / 2

    var body: some View {
        if summaries.isEmpty {
            Text("还没有训练记录")
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .analysisCardSurface()
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: Self.cardGap) {
                    ForEach(summaries) { summary in
                        Button {
                            onSelectYear(summary.year)
                        } label: {
                            yearCard(summary)
                        }
                        .buttonStyle(.plain)
                        .containerRelativeFrame(.horizontal) { length, _ in
                            summaries.count == 1
                                ? length
                                : length * Self.peekRatio
                        }
                        .accessibilityHint("打开年视图")
                    }
                    if summaries.count > 1 {
                        // Lets the oldest card reach the same leading snap as the others.
                        Color.clear
                            .frame(height: 0)
                            .containerRelativeFrame(.horizontal) { length, _ in
                                max(length * (1 - Self.peekRatio) - Self.cardGap, 0)
                            }
                            .accessibilityHidden(true)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(true, for: .horizontal)
            .scrollTargetBehavior(.viewAligned)
            .accessibilityElement(children: .contain)
        }
    }

    private func yearCard(_ summary: AnalysisYearSummary) -> some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            yearMetric("\(summary.year)", "年份")
            yearMetric(distanceText(summary.distanceMeters), "总距离")
            yearMetric(Format.duration(summary.durationSeconds), "总时间")
            yearMetric(energyText(summary.energyKilocalories), "总消耗")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .analysisCardSurface()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(summary.year)年，总距离 \(distanceText(summary.distanceMeters))，总时间 \(Format.duration(summary.durationSeconds))，总消耗 \(energyText(summary.energyKilocalories))"
        )
    }

    private func yearMetric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(
                    size: CGFloat(RecordListCardLayout.analysisYearValueFont),
                    weight: .bold
                ))
                .foregroundStyle(SkyTheme.Color.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: CGFloat(RecordListCardLayout.analysisYearLabelFont)))
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func distanceText(_ meters: Double) -> String {
        guard meters > 1 else { return "—" }
        return String(format: "%.1f km", meters / 1000)
    }

    private func energyText(_ kcal: Double) -> String {
        guard kcal > 0 else { return "—" }
        return "\(Int(kcal.rounded())) 千卡"
    }
}

/// 「综合评分」card. Radar only; three-month trends live in `AnalysisTrendsCard`.
struct AnalysisScoreCardView: View {
    var model: AnalysisScoreCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            header
            AnalysisRadarChart(scores: AnalysisScorePlaceholder.orderedScores(model.current))
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .analysisTitledCard()
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        AnalysisModuleTitle(title: "综合评分") {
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

/// Training-score bars for the period selected above. Title follows 周/月/年/总.
/// Layout follows the contribution reference (value + bar chart); surface stays
/// Sky `card` white — no tinted background from the reference.
struct AnalysisTrendsCard: View {
    var model: AnalysisScoreCardModel
    var title: String
    /// Period training score (心率 / 180). The bars use the same measure.
    /// This is not the eight-axis composite shown on the radar.
    var trainingScore: Int

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
            AnalysisModuleTitle(title: title) { EmptyView() }
                .accessibilityAddTraits(.isHeader)
            AnalysisTrendChart(
                dimension: .stamina,
                samples: model.chartSamples,
                window: model.window,
                current: trainingScore,
                label: "训练评分"
            )
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .analysisTitledCard()
        .accessibilityElement(children: .contain)
    }
}

/// Leading mark + title, same as record-detail `DetailSectionTitle`.
/// The mark sits on the screen edge; trailing content keeps card padding.
private struct AnalysisModuleTitle<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(SkyTheme.Color.primary)
                .frame(width: 4, height: 16)
                .accessibilityHidden(true)
            Text(title)
                .font(SkyTheme.Font.title3)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            trailing()
                .padding(.trailing, SkyTheme.Spacing.cardPadding)
        }
    }
}

/// Year and month grid opened from the analysis date. Tapping a month applies it.
private struct AnalysisYearMonthPicker: View {
    var year: Int
    var highlightedMonth: Int?
    var canRetreatYear: Bool
    var canAdvanceYear: Bool
    var onRetreatYear: () -> Void
    var onAdvanceYear: () -> Void
    var onSelectMonth: (Int) -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 8),
        count: 4
    )

    var body: some View {
        VStack(spacing: SkyTheme.Spacing.screenInset) {
            HStack(spacing: 0) {
                yearStep(
                    systemName: "chevron.left",
                    enabled: canRetreatYear,
                    label: "上一年",
                    action: onRetreatYear
                )
                Spacer(minLength: 0)
                Text("\(year)年")
                    .font(SkyTheme.Font.title2)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .monospacedDigit()
                Spacer(minLength: 0)
                yearStep(
                    systemName: "chevron.right",
                    enabled: canAdvanceYear,
                    label: "下一年",
                    action: onAdvanceYear
                )
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(1...12, id: \.self) { month in
                    monthCell(month)
                }
            }
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .padding(.top, SkyTheme.Spacing.related)
        .padding(.bottom, SkyTheme.Spacing.screenInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SkyTheme.Color.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("选择年月")
    }

    private func yearStep(
        systemName: String,
        enabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? SkyTheme.Color.ink : SkyTheme.Color.tertiary)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func monthCell(_ month: Int) -> some View {
        let selected = highlightedMonth == month
        return Button {
            onSelectMonth(month)
        } label: {
            Text("\(month)月")
                .font(SkyTheme.Font.subheadline)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? SkyTheme.Color.primary : SkyTheme.Color.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous)
                            .fill(SkyTheme.Color.primary.opacity(0.12))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(year)年\(month)月")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
    var label: String = ""

    private var rowTitle: String { label.isEmpty ? dimension.title : label }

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
        .accessibilityLabel("\(rowTitle) \(current)%")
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
            Text(rowTitle)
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

    /// Same white band, but only vertical padding, so a section mark can sit on the
    /// leading edge the way record-detail `DetailSectionTitle` does.
    func analysisTitledCard() -> some View {
        padding(.vertical, SkyTheme.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SkyTheme.Color.card)
    }
}
