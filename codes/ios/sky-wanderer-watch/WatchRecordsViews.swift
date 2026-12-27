import Charts
import SwiftUI

enum WatchRecordChrome {
    static let canvas = Color.black
    static let card = Color(red: 19 / 255, green: 23 / 255, blue: 30 / 255)
    static let cardBorder = Color.white.opacity(0.10)
    static let accent = Color(red: 30 / 255, green: 136 / 255, blue: 254 / 255)
    static let ink = Color.white
    static let muted = Color(red: 156 / 255, green: 163 / 255, blue: 175 / 255)
    static let solar = Color(red: 239 / 255, green: 68 / 255, blue: 68 / 255)
    static let pill = Color(red: 28 / 255, green: 32 / 255, blue: 38 / 255)

    static func zoneColor(index: Int, count: Int) -> Color {
        let palette = count > 5 ? seven : five
        guard index >= 0, !palette.isEmpty else { return accent }
        if index < palette.count { return palette[index] }
        return palette[palette.count - 1]
    }

    private static let five: [Color] = [
        Color(red: 30 / 255, green: 136 / 255, blue: 254 / 255),
        Color(red: 27 / 255, green: 158 / 255, blue: 75 / 255),
        Color(red: 1, green: 204 / 255, blue: 0),
        Color(red: 1, green: 140 / 255, blue: 0),
        Color(red: 198 / 255, green: 40 / 255, blue: 40 / 255)
    ]

    private static let seven: [Color] = [
        Color(red: 30 / 255, green: 136 / 255, blue: 254 / 255),
        Color(red: 27 / 255, green: 158 / 255, blue: 75 / 255),
        Color(red: 1, green: 204 / 255, blue: 0),
        Color(red: 1, green: 140 / 255, blue: 0),
        Color(red: 229 / 255, green: 57 / 255, blue: 53 / 255),
        Color(red: 198 / 255, green: 40 / 255, blue: 40 / 255),
        Color(red: 142 / 255, green: 0, blue: 0)
    ]
}

struct WatchListView: View {
    @EnvironmentObject private var app: WatchAppState
    @State private var window: StatsWindow = .week
    @State private var pickingWindow = false

    private var stats: TrainingStats {
        app.stats(for: window)
    }

    private var rows: [WorkoutRecord] {
        RecordStats.matching(app.workouts, window: window)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                header
                if rows.isEmpty {
                    Text(app.workouts.isEmpty ? "还没有训练记录" : "\(windowTitle(window))还没有训练")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, workout in
                        NavigationLink(value: workout.id) {
                            WatchRecordCard(workout: workout, emphasized: index == 0)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
        .background(WatchRecordChrome.canvas.ignoresSafeArea())
        .navigationTitle("训练记录")
        .navigationDestination(for: UUID.self) { id in
            if let workout = app.workouts.first(where: { $0.id == id }) {
                WatchDetailView(workout: workout)
            }
        }
        .task {
            await app.importFromApple()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("训练记录")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.ink)
                    .lineLimit(1)
                Text(SolarTermCalendar.term(at: Date()).displayName)
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WatchRecordChrome.solar, in: Capsule())
                Spacer(minLength: 0)
            }
            Button {
                pickingWindow = true
            } label: {
                Text("\(windowTitle(window)) (\(stats.count)次)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(WatchRecordChrome.pill, in: Capsule())
            }
            .buttonStyle(.plain)
            .confirmationDialog("时间范围", isPresented: $pickingWindow, titleVisibility: .visible) {
                ForEach(StatsWindow.allCases) { item in
                    Button(windowTitle(item)) { window = item }
                }
            }
        }
    }

    private func windowTitle(_ window: StatsWindow) -> String {
        switch window {
        case .week: return "本周"
        case .month: return "本月"
        case .year: return "今年"
        case .all: return "全部"
        }
    }
}

private struct WatchRecordCard: View {
    var workout: WorkoutRecord
    var emphasized: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(WatchRecordCopy.listTitle(workout))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(WatchRecordCopy.hero(workout))
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(WatchRecordCopy.listMetrics(workout))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(emphasized ? WatchRecordChrome.accent : WatchRecordChrome.cardBorder, lineWidth: emphasized ? 1.5 : 1)
        )
    }
}

struct WatchDetailView: View {
    var workout: WorkoutRecord
    @State private var page = 0

    var body: some View {
        TabView(selection: $page) {
            WatchDetailSummaryPage(workout: workout)
                .tag(0)
            WatchDetailHeartPage(workout: workout)
                .tag(1)
            WatchDetailZonePage(workout: workout)
                .tag(2)
        }
        .tabViewStyle(.verticalPage)
        .background(WatchRecordChrome.canvas.ignoresSafeArea())
        .navigationTitle(WatchRecordCopy.detailTitle(workout))
    }
}

private struct WatchDetailSummaryPage: View {
    var workout: WorkoutRecord

    private var showsDistance: Bool {
        WatchRecordCopy.showsDistance(workout)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(WatchRecordCopy.hero(workout))
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.ink)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(showsDistance ? "总距离" : "训练时长")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                }
                Spacer(minLength: 4)
                if showsDistance {
                    Text(Format.clock(workout.trainingDuration))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.ink)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(WatchRecordChrome.pill, in: Capsule())
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(WatchRecordCopy.kpis(workout), id: \.label) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.value)
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                        Text(item.label)
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.muted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .background(WatchRecordChrome.canvas)
    }
}

private struct WatchDetailHeartPage: View {
    var workout: WorkoutRecord

    private var points: [SeriesPoint] {
        ZoneDwell.positiveSamples(workout.heartRate)
    }

    private var plotPoints: [HeartChartPoint] {
        HeartChartPoint.segments(from: points)
    }

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 4) : max(abs(high) * 0.08, 4)
        return (low - pad)...(high + pad)
    }

    private var canPlot: Bool {
        Dictionary(grouping: plotPoints, by: \.segment).values.contains { $0.count >= 2 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("训练趋势 / 心率")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
            if canPlot {
                Chart(plotPoints) { point in
                    AreaMark(
                        x: .value("时间", point.minute),
                        y: .value("心率", point.bpm),
                        series: .value("段", point.segment)
                    )
                    .foregroundStyle(WatchRecordChrome.accent.opacity(0.28))
                    LineMark(
                        x: .value("时间", point.minute),
                        y: .value("心率", point.bpm),
                        series: .value("段", point.segment)
                    )
                    .foregroundStyle(WatchRecordChrome.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: yDomain)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("这次没有心率曲线")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 2)
        .background(WatchRecordChrome.canvas)
    }
}

private struct HeartChartPoint: Identifiable {
    var id: String
    var minute: Double
    var bpm: Double
    var segment: Int

    /// Splits the stroke on the same pause cutoff the zone shares use.
    /// The 30-second rule stays in place whenever it still counts time.
    /// Only a series whose gaps are all longer than that widens to 1.5× the median.
    static func segments(from points: [SeriesPoint]) -> [HeartChartPoint] {
        let ordered = points.sorted { $0.second < $1.second }
        guard ordered.count >= 2 else { return [] }
        let gaps = (1..<ordered.count).map { ordered[$0].second - ordered[$0 - 1].second }.filter { $0 > 0 }
        let pause = TrainingSeriesMath.pauseGapSeconds
        let limit: Double
        if gaps.contains(where: { $0 <= pause }) {
            limit = pause
        } else if let typical = median(gaps) {
            limit = max(pause, typical * 1.5)
        } else {
            limit = pause
        }
        var segment = 0
        var result: [HeartChartPoint] = [
            HeartChartPoint(id: "0-0", minute: ordered[0].second / 60, bpm: ordered[0].value, segment: 0)
        ]
        for index in 1..<ordered.count {
            let dt = ordered[index].second - ordered[index - 1].second
            if dt > limit { segment += 1 }
            result.append(
                HeartChartPoint(
                    id: "\(segment)-\(index)",
                    minute: ordered[index].second / 60,
                    bpm: ordered[index].value,
                    segment: segment
                )
            )
        }
        return result
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}

private struct WatchDetailZonePage: View {
    var workout: WorkoutRecord

    private var shares: [ZoneShare] {
        let bands = HeartRateZoneMath.bands(HeartRateZoneStore.persisted())
        return ZoneDwell.shares(points: ZoneDwell.positiveSamples(workout.heartRate), bands: bands)
    }

    private var filledShares: [(offset: Int, element: ZoneShare)] {
        Array(shares.enumerated()).filter { $0.element.fraction > 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("心率区间")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.ink)
                GeometryReader { geo in
                    if filledShares.isEmpty {
                        Capsule()
                            .fill(WatchRecordChrome.pill)
                    } else {
                        let gap = CGFloat(max(0, filledShares.count - 1)) * 2
                        let usable = max(0, geo.size.width - gap)
                        HStack(spacing: 2) {
                            ForEach(filledShares, id: \.element.id) { index, share in
                                WatchRecordChrome.zoneColor(index: index, count: shares.count)
                                    .frame(width: usable * share.fraction)
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
                .frame(height: 8)
                ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(WatchRecordChrome.zoneColor(index: index, count: shares.count))
                            .frame(width: 6, height: 6)
                        Text(share.name)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        Text(share.fraction > 0 ? "\(Int((share.fraction * 100).rounded()))%" : "—")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.muted)
                            .monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .background(WatchRecordChrome.canvas)
    }
}

private enum WatchRecordCopy {
    static func listTitle(_ workout: WorkoutRecord) -> String {
        "\(dayStamp(workout.start)) · \(workout.sport.title)"
    }

    static func detailTitle(_ workout: WorkoutRecord) -> String {
        "\(workout.sport.title) \(monthDay(workout.start))"
    }

    static func showsDistance(_ workout: WorkoutRecord) -> Bool {
        workout.sport.listShowsRouteMetrics && workout.distanceMeters > 1
    }

    static func hero(_ workout: WorkoutRecord) -> String {
        if showsDistance(workout) {
            return "\(Format.kilometers(workout.distanceMeters)) km"
        }
        return Format.clock(workout.trainingDuration)
    }

    static func listMetrics(_ workout: WorkoutRecord) -> String {
        var parts: [String] = []
        if workout.sport.listShowsRouteMetrics {
            parts.append(Format.clock(workout.trainingDuration))
        }
        if workout.resolvedAverageHeartRate > 0 {
            parts.append("\(Format.integer(workout.resolvedAverageHeartRate)) 次/分")
        }
        if workout.energyKilocalories > 0 {
            parts.append("\(Format.integer(workout.energyKilocalories)) kcal")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " | ")
    }

    static func kpis(_ workout: WorkoutRecord) -> [(label: String, value: String)] {
        var items: [(String, String)] = [
            ("总时间", Format.clock(workout.trainingDuration))
        ]
        if workout.sport.detailShowsRouteModules {
            items.append(("平均配速", paceText(workout.averagePaceSecPerKm)))
        }
        items.append(("平均心率", heartText(workout.resolvedAverageHeartRate)))
        items.append(("总消耗", energyText(workout.energyKilocalories)))
        if workout.sport.detailShowsRouteModules {
            items.append(("平均步频", cadenceText(workout.resolvedAverageCadence)))
            items.append(("平均步幅", strideText(workout.averageStrideMeters)))
        }
        return items
    }

    private static func paceText(_ seconds: Double) -> String {
        let pace = Format.pace(seconds)
        return pace == "—" ? "—" : "\(pace) /km"
    }

    private static func heartText(_ bpm: Double) -> String {
        bpm > 0 ? "\(Format.integer(bpm)) 次/分" : "—"
    }

    private static func energyText(_ kcal: Double) -> String {
        kcal > 0 ? "\(Format.integer(kcal)) kcal" : "—"
    }

    private static func cadenceText(_ cadence: Double) -> String {
        cadence > 0 ? "\(Format.integer(cadence)) 步/分" : "—"
    }

    private static func strideText(_ meters: Double) -> String {
        meters > 0 ? String(format: "%.2f m", meters) : "—"
    }

    private static func dayStamp(_ date: Date, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let stamp = monthDay(date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "\(stamp) 今天"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE"
        return "\(stamp) \(formatter.string(from: date))"
    }

    private static func monthDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M/d"
        return formatter.string(from: date)
    }
}
