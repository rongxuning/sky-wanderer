import Charts
import SwiftUI

private enum WatchRecordChrome {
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
                    Text("还没有训练记录")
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
            Menu {
                ForEach(StatsWindow.allCases) { item in
                    Button(windowTitle(item)) { window = item }
                }
            } label: {
                Text("\(windowTitle(window)) (\(stats.count)次)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(WatchRecordChrome.pill, in: Capsule())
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(WatchRecordCopy.hero(workout))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(workout.sport.listShowsRouteMetrics ? "总距离" : "训练时长")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.muted)
                    }
                    Spacer(minLength: 4)
                    Text(Format.clock(workout.trainingDuration))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.ink)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(WatchRecordChrome.pill, in: Capsule())
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(WatchRecordCopy.kpis(workout), id: \.label) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.value)
                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                .foregroundStyle(WatchRecordChrome.ink)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                            Text(item.label)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(WatchRecordChrome.muted)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .background(WatchRecordChrome.canvas)
    }
}

private struct WatchDetailHeartPage: View {
    var workout: WorkoutRecord

    private var points: [SeriesPoint] {
        ZoneDwell.positiveSamples(workout.heartRate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("训练趋势 / 心率")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
            if points.count >= 2 {
                Chart(points) { point in
                    AreaMark(
                        x: .value("时间", point.second / 60),
                        y: .value("心率", point.value)
                    )
                    .foregroundStyle(WatchRecordChrome.accent.opacity(0.28))
                    LineMark(
                        x: .value("时间", point.second / 60),
                        y: .value("心率", point.value)
                    )
                    .foregroundStyle(WatchRecordChrome.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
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

private struct WatchDetailZonePage: View {
    var workout: WorkoutRecord

    private var shares: [ZoneShare] {
        let bands = HeartRateZoneMath.bands(HeartRateZoneStore.persisted())
        return ZoneDwell.shares(points: workout.heartRate, bands: bands)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("心率区间")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                        WatchRecordChrome.zoneColor(index: index, count: shares.count)
                            .frame(width: max(2, geo.size.width * share.fraction))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                HStack(spacing: 6) {
                    Circle()
                        .fill(WatchRecordChrome.zoneColor(index: index, count: shares.count))
                        .frame(width: 7, height: 7)
                    Text(share.name)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(share.fraction > 0 ? "\(Int((share.fraction * 100).rounded()))%" : "—")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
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

    static func hero(_ workout: WorkoutRecord) -> String {
        if workout.sport.listShowsRouteMetrics, workout.distanceMeters > 1 {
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
