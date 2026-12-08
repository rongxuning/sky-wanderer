import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AnalysisScorePlaceholder.swift \
//   codes/ios/Shared/AnalysisPeriod.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/Database.swift \
//   codes/ios/Shared/AccountIdentity.swift \
//   codes/ios/analysis-score-check/main.swift \
//   -o /tmp/analysis-score-check && /tmp/analysis-score-check

/// SampleLibrary's preset route names this. The check does not compile LiveSession.
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

let calendar = AnalysisScoreCalendar.shanghai

func shanghai(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

// MARK: - Eight axes, clockwise from the top

let titles = AnalysisScoreDimension.allCases.map(\.title)
check(
    titles == ["体力", "力量", "爆发", "多样", "技术", "经验", "意志", "恢复"],
    "radar axes stay in clockwise order \(titles)"
)
check(AnalysisScoreDimension.allCases.count == 8, "eight dimensions")
check(AnalysisScorePlaceholder.isFrameworkPlaceholder, "score card is marked as a framework placeholder")

let now = shanghai(2026, 11, 11, 16, 40)
let card = AnalysisScorePlaceholder.card(now: now)
check(card.isFrameworkPlaceholder, "card carries the placeholder mark")
check(card.composite == AnalysisScorePlaceholder.compositeScore, "composite is the stored sample, not a training formula")
check(card.composite > 0 && card.composite < 100, "composite sample is neither empty nor full")

let ordered = AnalysisScorePlaceholder.orderedScores(card.current)
check(ordered.count == 8, "one current score per axis")
check(ordered.allSatisfy { $0 > 0 && $0 < 100 }, "current scores stay off 0 and 100, \(ordered)")
check(Set(ordered).count >= 5, "current scores are not one repeated value \(ordered)")
check(
    ordered == AnalysisScoreDimension.allCases.map { AnalysisScorePlaceholder.series[$0]!.last! },
    "current score is the last sample of that axis, still not a workout calculation"
)

check(card.trends.map(\.dimension) == AnalysisScoreDimension.allCases, "trends follow the radar order")
check(card.trends.allSatisfy { $0.samples.count == AnalysisScorePlaceholder.sampleCount }, "each trend has the full sample")
for trend in card.trends {
    let scores = trend.samples.map(\.score)
    check(scores.allSatisfy { $0 > 0 && $0 < 100 }, "\(trend.dimension.title) samples stay inside 1...99")
    check((scores.max() ?? 0) - (scores.min() ?? 0) >= 8, "\(trend.dimension.title) line has a shape \(scores)")
    check(
        zip(trend.samples, trend.samples.dropFirst()).allSatisfy { $0.date < $1.date },
        "\(trend.dimension.title) samples move forward in time"
    )
}
let shapes = Set(card.trends.map { $0.samples.map(\.score) })
check(shapes.count == 8, "the eight lines are not copies of one series")

// MARK: - The sparkline window is the last three calendar months

let expectedStart = calendar.date(byAdding: .month, value: -3, to: now)!
check(card.window.end == now, "window ends at the anchor instant")
check(card.window.start == expectedStart, "window starts three calendar months earlier")
check(card.window.start != now.addingTimeInterval(-90 * 24 * 60 * 60), "three calendar months is not a fixed 90 days")

let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: card.window.start)
check(parts.year == 2026 && parts.month == 8 && parts.day == 11, "2026-11-11 minus three months is 2026-08-11, got \(parts)")
check(parts.hour == 16 && parts.minute == 40, "the window keeps the clock time")

let may31 = shanghai(2026, 5, 31, 8, 0)
let clamped = AnalysisScoreWindow.lastThreeMonths(ending: may31, calendar: calendar)
let clampedParts = calendar.dateComponents([.year, .month, .day], from: clamped.start)
check(
    clampedParts.year == 2026 && clampedParts.month == 2 && clampedParts.day == 28,
    "a short month clamps, May 31 minus three months is Feb 28, got \(clampedParts)"
)

for trend in card.trends {
    check(
        trend.samples.allSatisfy { $0.date >= card.window.start && $0.date <= card.window.end },
        "\(trend.dimension.title) samples stay inside the three-month window"
    )
    check(trend.samples.first?.date == card.window.start, "\(trend.dimension.title) starts on the window")
    check(trend.samples.last?.date == card.window.end, "\(trend.dimension.title) ends on the window")
}

let outside = AnalysisScoreSample(date: card.window.start.addingTimeInterval(-86_400), score: 40)
let inside = AnalysisScoreSample(date: card.window.start, score: 0)
let top = AnalysisScoreSample(date: card.window.end, score: 100)
let plotted = AnalysisSparklineLayout.normalized(samples: [outside, inside, top], window: card.window)
check(plotted.count == 2, "a day before the window is not drawn, count \(plotted.count)")
near(plotted[0].x, 0, 0.000_001, "first kept sample is the start of the window")
near(plotted[0].y, 0, 0.000_001, "score 0 sits on the bottom of a 0...100 axis")
near(plotted[1].x, 1, 0.000_001, "last sample is the end of the window")
near(plotted[1].y, 1, 0.000_001, "score 100 sits on the top of a 0...100 axis")

let midDate = card.window.start.addingTimeInterval(card.window.end.timeIntervalSince(card.window.start) / 2)
let mid = AnalysisSparklineLayout.normalized(
    samples: [AnalysisScoreSample(date: midDate, score: 50)],
    window: card.window
)
near(mid[0].x, 0.5, 0.000_001, "the middle of the window is the middle of the chart")
near(mid[0].y, 0.5, 0.000_001, "score 50 is halfway up the fixed axis")

// MARK: - Radar geometry follows the same clockwise order

check(AnalysisRadarLayout.vertexCount == 8, "radar has eight vertices")
check(AnalysisRadarLayout.fillOpacity >= 0.12 && AnalysisRadarLayout.fillOpacity <= 0.20, "radar fill stays a light primary")
check(AnalysisRadarLayout.ringFractions == [0.25, 0.5, 0.75, 1], "grid rings quarter the 100-point scale")

let topVertex = AnalysisRadarLayout.unitVertex(index: 0)
near(topVertex.x, 0, 0.000_001, "体力 is the top vertex")
near(topVertex.y, 1, 0.000_001, "体力 points up")
let upperRight = AnalysisRadarLayout.unitVertex(index: 1)
check(upperRight.x > 0 && upperRight.y > 0, "力量 is clockwise from 体力, in the upper right")

for index in 0..<AnalysisRadarLayout.vertexCount {
    let current = AnalysisRadarLayout.unitVertex(index: index)
    let next = AnalysisRadarLayout.unitVertex(index: (index + 1) % AnalysisRadarLayout.vertexCount)
    let cross = current.x * next.y - current.y * next.x
    check(cross < -0.5, "vertex \(index) steps clockwise, cross \(cross)")
    near(hypot(current.x, current.y), 1, 0.000_001, "unit vertex \(index) is on the ring")
}

let fullTop = AnalysisRadarLayout.point(index: 0, score: 100)
near(fullTop.x, 0, 0.000_001, "100 maps to the outer vertex")
near(fullTop.y, 1, 0.000_001, "100 reaches the top ring")
let halfTop = AnalysisRadarLayout.point(index: 0, score: 50)
near(halfTop.y, 0.5, 0.000_001, "50 is halfway to the ring")
let origin = AnalysisRadarLayout.point(index: 2, score: 0)
near(origin.x, 0, 0.000_001, "0 is the center")
near(origin.y, 0, 0.000_001, "0 has no radius")
let overScore = AnalysisRadarLayout.point(index: 2, score: 140)
near(overScore.x, 1, 0.000_001, "a score above 100 stays on the ring")
near(overScore.y, 0, 0.000_001, "爆发 is the right-hand vertex")

let samplePolygon = AnalysisRadarLayout.polygon(scores: ordered)
check(samplePolygon.count == 8, "the sample draws one vertex per axis")
check(
    zip(samplePolygon, ordered).allSatisfy { point, score in
        abs(hypot(point.x, point.y) - Double(score) / 100) < 0.000_001
    },
    "vertex radius is the axis score over 100"
)
check(
    Set(samplePolygon.map { hypot($0.x, $0.y) }).count >= 5,
    "the sample polygon is not a regular octagon"
)

// MARK: - The period control changes stats only

func workout(start: Date, meters: Double, heart: Double = 140) -> WorkoutRecord {
    WorkoutRecord(
        id: UUID(),
        sport: .outdoorRunning,
        start: start,
        end: start.addingTimeInterval(1800),
        distanceMeters: meters,
        energyKilocalories: 120,
        averageHeartRate: heart,
        averageCadence: 170,
        elevationGainMeters: 20,
        route: [],
        splits: [],
        heartRate: [],
        cadenceSeries: [],
        paceSeries: [],
        stride: [],
        elevation: [],
        groundContact: [],
        power: [],
        origin: .apple,
        healthKitUUID: UUID().uuidString
    )
}

let workouts = [
    workout(start: shanghai(2026, 11, 11, 7, 0), meters: 5_000),
    workout(start: shanghai(2026, 11, 1, 7, 0), meters: 3_000),
    workout(start: shanghai(2026, 1, 15, 7, 0), meters: 2_000),
    workout(start: shanghai(2025, 6, 1, 7, 0), meters: 1_000)
]

let windows = StatsWindow.allCases
let snapshots = windows.map { window in
    AnalysisPageFrame.snapshot(workouts: workouts, window: window, now: now)
}
check(snapshots.count == 4, "week, month, year, and all")
let distances = snapshots.map(\.stats.distanceMeters)
check(
    distances == [5_000, 8_000, 10_000, 11_000],
    "each period keeps a different training total \(distances)"
)
check(
    snapshots.map(\.score.composite) == [78, 78, 78, 78],
    "same heart rate keeps the period score, got \(snapshots.map(\.score.composite))"
)
check(
    snapshots.map(\.score.chartSamples.count) == [7, 30, 12, 2],
    "week, month, year, and all use their own buckets \(snapshots.map(\.score.chartSamples.count))"
)
check(snapshots.allSatisfy { !$0.score.isFrameworkPlaceholder }, "period scores are not the frozen sample")
check(snapshots[0].score.window != snapshots[1].score.window, "week and month score windows differ")
check(snapshots[1].score.window != snapshots[2].score.window, "month and year score windows differ")
check(snapshots[2].score.window != snapshots[3].score.window, "year and all score windows differ")

let empty = AnalysisPageFrame.snapshot(workouts: [], window: .week, now: now)
check(empty.stats.distanceMeters == 0, "a period with no workouts still has empty stats")
check(empty.score.composite == 0, "a period with no workouts scores 0")
check(empty.score.current.values.allSatisfy { $0 == 0 }, "an empty period collapses the radar")
check(empty.score != snapshots[0].score, "clearing workouts changes the score card")
check(empty.stats.distanceMeters != snapshots[0].stats.distanceMeters, "the week control still changes the stats card")

// MARK: - Period title + Monday-first calendar

let periodCalendar = AnalysisPeriodCalendar.shanghai
check(periodCalendar.firstWeekday == 2, "analysis calendar starts on Monday")
check(
    AnalysisCalendarLayout.weekdayTitles == ["一", "二", "三", "四", "五", "六", "日"],
    "weekday header is 一 through 日"
)

// 2026-11-11 is a Wednesday in Shanghai; its Monday-start week is 11/09…11/15.
let weekDays = AnalysisCalendarLayout.weekDates(anchor: now, calendar: periodCalendar)
check(weekDays.count == 7, "week shows seven days")
let weekStartParts = periodCalendar.dateComponents([.year, .month, .day], from: weekDays[0])
let weekEndParts = periodCalendar.dateComponents([.year, .month, .day], from: weekDays[6])
check(
    weekStartParts.year == 2026 && weekStartParts.month == 11 && weekStartParts.day == 9,
    "week starts Monday 2026-11-09, got \(weekStartParts)"
)
check(
    weekEndParts.year == 2026 && weekEndParts.month == 11 && weekEndParts.day == 15,
    "week ends Sunday 2026-11-15, got \(weekEndParts)"
)
check(
    AnalysisPeriodTitle.make(window: .week, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年11月9日 ~ 15日",
    "week title shortens the end day in the same month"
)
check(
    AnalysisPeriodTitle.make(window: .month, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年11月",
    "month title is yyyy年M月"
)
check(
    AnalysisPeriodTitle.make(window: .year, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年",
    "year title is yyyy年"
)
let earliest = shanghai(2024, 3, 15)
check(
    AnalysisPeriodTitle.make(window: .all, anchor: now, earliestWorkout: earliest, now: now, calendar: periodCalendar)
        == "2024年3月15日 ~ 至今",
    "total title is earliest day through 至今"
)

let monthGrid = AnalysisCalendarLayout.monthDays(anchor: now, trainingDays: [], calendar: periodCalendar)
check(monthGrid.count % 7 == 0, "month grid is weekday-aligned")
check(monthGrid.contains { $0.dayNumber == 1 && $0.inPeriod }, "month grid includes day 1")
check(
    AnalysisCalendarLayout.yearMonths(anchor: now, trainingMonths: [1, 11]).filter(\.hasTraining).map(\.month)
        == [1, 11],
    "year months mark training months only"
)

let yearCards = AnalysisYearSummaries.make(
    workouts: [
        workout(start: shanghai(2025, 6, 1, 8), meters: 10_000),
        workout(start: shanghai(2026, 1, 2, 8), meters: 5_000)
    ],
    calendar: periodCalendar
)
// 总 horizontal row: leftmost is 本年度 (newest), then older years to the right.
check(yearCards.map(\.year) == [2026, 2025], "year cards newest-first for row \(yearCards.map(\.year))")
check(yearCards[0].year == 2026, "first year card is 本年度")
check(yearCards[0].distanceMeters == 5_000, "2026 distance")
check(yearCards[1].distanceMeters == 10_000, "2025 distance")
check(yearCards[1].energyKilocalories == 120, "2025 energy from the sample workout")

// Drill-down anchors: 总 year card → 年, 年 month → 月.
let yearDrill = AnalysisPeriodAnchor.year(2025, calendar: periodCalendar)
check(
    periodCalendar.component(.year, from: yearDrill) == 2025,
    "year drill-down keeps the tapped year"
)
check(
    AnalysisPeriodTitle.make(
        window: .year,
        anchor: yearDrill,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2025年",
    "year drill-down title matches the tapped year"
)
let monthDrill = AnalysisPeriodAnchor.month(year: 2025, month: 6, calendar: periodCalendar)
check(
    periodCalendar.dateComponents([.year, .month], from: monthDrill).year == 2025
        && periodCalendar.dateComponents([.year, .month], from: monthDrill).month == 6,
    "month drill-down keeps the tapped year-month"
)
check(
    AnalysisPeriodTitle.make(
        window: .month,
        anchor: monthDrill,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2025年6月",
    "month drill-down title matches the tapped month"
)

// MARK: - Period paging (swipe + top-right control)

check(AnalysisPeriodPaging.shift(.week, by: 1) == .month, "week next is month")
check(AnalysisPeriodPaging.shift(.month, by: 1) == .year, "month next is year")
check(AnalysisPeriodPaging.shift(.year, by: 1) == .all, "year next is all")
check(AnalysisPeriodPaging.shift(.all, by: 1) == nil, "all has no next")
check(AnalysisPeriodPaging.shift(.week, by: -1) == nil, "week has no previous")
check(AnalysisPeriodPaging.shift(.all, by: -1) == .year, "all previous is year")
check(
    AnalysisPeriodPaging.shift(from: .week, translationWidth: -80) == .month,
    "swipe left advances week → month"
)
check(
    AnalysisPeriodPaging.shift(from: .month, translationWidth: 80) == .week,
    "swipe right goes month → week"
)
check(
    AnalysisPeriodPaging.shift(from: .week, translationWidth: -20) == nil,
    "short horizontal drag does not page"
)

// MARK: - Calendar swipe pages the adjacent week or month

let nextWeek = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 1, calendar: periodCalendar)
let nextWeekParts = periodCalendar.dateComponents([.year, .month, .day], from: nextWeek!)
check(
    nextWeekParts.year == 2026 && nextWeekParts.month == 11 && nextWeekParts.day == 18,
    "week swipe forward is seven days later, got \(nextWeekParts)"
)
check(
    AnalysisPeriodTitle.make(
        window: .week,
        anchor: nextWeek!,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2026年11月16日 ~ 22日",
    "the next week title follows the shifted anchor"
)
let previousWeek = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: -1, calendar: periodCalendar)
let previousWeekParts = periodCalendar.dateComponents([.year, .month, .day], from: previousWeek!)
check(
    previousWeekParts.year == 2026 && previousWeekParts.month == 11 && previousWeekParts.day == 4,
    "week swipe back is seven days earlier, got \(previousWeekParts)"
)
let nextMonth = AnalysisPeriodAnchor.shift(anchor: now, window: .month, by: 1, calendar: periodCalendar)
let nextMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: nextMonth!)
check(
    nextMonthParts.year == 2026 && nextMonthParts.month == 12 && nextMonthParts.day == 11,
    "month swipe forward keeps the day in the next month, got \(nextMonthParts)"
)
let january = shanghai(2026, 1, 11, 8, 0)
let previousMonth = AnalysisPeriodAnchor.shift(anchor: january, window: .month, by: -1, calendar: periodCalendar)
let previousMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: previousMonth!)
check(
    previousMonthParts.year == 2025 && previousMonthParts.month == 12 && previousMonthParts.day == 11,
    "month swipe back crosses the year, got \(previousMonthParts)"
)
let januaryEnd = shanghai(2026, 1, 31, 8, 0)
let clampedMonth = AnalysisPeriodAnchor.shift(anchor: januaryEnd, window: .month, by: 1, calendar: periodCalendar)
let clampedMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: clampedMonth!)
check(
    clampedMonthParts.year == 2026 && clampedMonthParts.month == 2 && clampedMonthParts.day == 28,
    "Jan 31 plus one month clamps to Feb 28, got \(clampedMonthParts)"
)
check(AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 0, calendar: periodCalendar) == nil, "a zero step does not move")
check(AnalysisPeriodAnchor.shift(anchor: now, window: .year, by: 1, calendar: periodCalendar) == nil, "year calendar does not page by this swipe")
check(AnalysisPeriodAnchor.shift(anchor: now, window: .all, by: -1, calendar: periodCalendar) == nil, "total calendar does not page by this swipe")
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .week, translationWidth: -80, calendar: periodCalendar) == nextWeek,
    "finger left moves to the later week"
)
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .month, translationWidth: 80, calendar: periodCalendar)
        == AnalysisPeriodAnchor.shift(anchor: now, window: .month, by: -1, calendar: periodCalendar),
    "finger right moves to the previous month"
)
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .week, translationWidth: -20, calendar: periodCalendar) == nil,
    "a short calendar drag does not change the week"
)

let picked = AnalysisPeriodAnchor.anchored(
    year: 2024,
    month: 6,
    preservingDayFrom: now,
    calendar: periodCalendar
)
let pickedParts = periodCalendar.dateComponents([.year, .month, .day], from: picked)
check(
    pickedParts.year == 2024 && pickedParts.month == 6 && pickedParts.day == 11,
    "the year-month picker keeps the day, got \(pickedParts)"
)
let clampedPick = AnalysisPeriodAnchor.anchored(
    year: 2025,
    month: 2,
    preservingDayFrom: januaryEnd,
    calendar: periodCalendar
)
let clampedPickParts = periodCalendar.dateComponents([.year, .month, .day], from: clampedPick)
check(
    clampedPickParts.year == 2025 && clampedPickParts.month == 2 && clampedPickParts.day == 28,
    "picking February clamps Jan 31 to Feb 28, got \(clampedPickParts)"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: now,
        earliestWorkout: earliest,
        now: now,
        calendar: periodCalendar
    ) == 2024...2026,
    "picker years run from the earliest workout through today"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: shanghai(2027, 1, 4),
        earliestWorkout: earliest,
        now: now,
        calendar: periodCalendar
    ) == 2024...2027,
    "a week already on screen stays inside the picker years"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: now,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == 2026...2026,
    "with no workouts the picker stays on the current year"
)

check(snapshots[0].stats.count == 1, "week training count")
check(snapshots[0].stats.totalEnergyKilocalories == 120, "week energy is the one workout")
check(snapshots[1].stats.count == 2, "November training count")
check(snapshots[1].stats.totalEnergyKilocalories == 240, "November energy")
check(snapshots[2].stats.count == 3, "2026 training count")
check(snapshots[2].stats.totalEnergyKilocalories == 360, "2026 energy")
check(snapshots[3].stats.count == 4, "all-time training count")
check(snapshots[3].stats.totalEnergyKilocalories == 480, "all-time energy")
check(empty.stats.count == 0, "an empty period counts zero workouts")
check(empty.stats.totalEnergyKilocalories == 0, "an empty period has no energy")

// MARK: - Score cards follow the selected period

check(AnalysisPeriodScore.title(for: .week) == "本周", "week score section title")
check(AnalysisPeriodScore.title(for: .month) == "本月", "month score section title")
check(AnalysisPeriodScore.title(for: .year) == "本年", "year score section title")
check(AnalysisPeriodScore.title(for: .all) == "全部", "all score section title")

let weekScore = snapshots[0].score
check(weekScore.chartSamples.count == 7, "a week draws seven score bars")
let scoredDays = weekScore.chartSamples.filter { $0.score == 78 }
check(scoredDays.count == 1, "only the workout day scores in that week, got \(scoredDays.count)")
let scoredDay = periodCalendar.dateComponents([.year, .month, .day], from: scoredDays[0].date)
check(
    scoredDay.year == 2026 && scoredDay.month == 11 && scoredDay.day == 11,
    "the week bar sits on Nov 11, got \(scoredDay)"
)
let weekEnd = periodCalendar.dateComponents([.year, .month, .day], from: weekScore.window.end)
check(
    weekEnd.year == 2026 && weekEnd.month == 11 && weekEnd.day == 15,
    "week chart ends on Sunday, not the next Monday, got \(weekEnd)"
)
let monthEnd = periodCalendar.dateComponents([.month, .day], from: snapshots[1].score.window.end)
check(monthEnd.month == 11 && monthEnd.day == 30, "month chart ends on the last day, got \(monthEnd)")
let yearEnd = periodCalendar.dateComponents([.year, .month, .day], from: snapshots[2].score.window.end)
check(
    yearEnd.year == 2026 && yearEnd.month == 12 && yearEnd.day == 1,
    "year chart ends in December, got \(yearEnd)"
)
let allEnd = periodCalendar.dateComponents([.year, .month, .day], from: snapshots[3].score.window.end)
check(
    allEnd.year == 2026 && allEnd.month == 1 && allEnd.day == 1,
    "all chart ends on the latest year, got \(allEnd)"
)
let plottedWeek = AnalysisSparklineLayout.normalized(samples: weekScore.chartSamples, window: weekScore.window)
near(plottedWeek.last?.x ?? -1, 1, 0.000_001, "the last bar of the week sits on the trailing edge")
let instant = AnalysisScoreWindow(start: now, end: now)
let oneBar = AnalysisSparklineLayout.normalized(
    samples: [AnalysisScoreSample(date: now, score: 40)],
    window: instant
)
check(oneBar.count == 1, "a single instant still draws")
near(oneBar.first?.x ?? -1, 1, 0.000_001, "the only bar is the latest")
check(weekScore.current[.stamina] == 83, "the radar scales the sample by 78/73, got \(weekScore.current[.stamina] ?? -1)")
check(
    weekScore.current.values.contains { $0 != (weekScore.current[.stamina] ?? 0) },
    "scaled axes are not one repeated value"
)

let nextWeekAnchor = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 1, calendar: periodCalendar)!
let nextWeekScore = AnalysisPeriodScore.card(
    workouts: workouts,
    window: .week,
    anchor: nextWeekAnchor,
    calendar: periodCalendar
)
check(nextWeekScore.composite == 0, "the next week has no workouts, so the score is 0")
check(nextWeekScore.chartSamples.allSatisfy { $0.score == 0 }, "the next week bars are empty")
check(nextWeekScore.composite != weekScore.composite, "swiping to the next week changes the score")

let monthScore = snapshots[1].score
check(monthScore.chartSamples.filter { $0.score == 78 }.count == 2, "November scores the 1st and the 11th")
let yearScore = snapshots[2].score
check(yearScore.chartSamples.filter { $0.score == 78 }.count == 2, "2026 scores January and November")
check(snapshots[3].score.chartSamples.count == 2, "总 draws one bar per year")

let easyAnchor = shanghai(2026, 11, 18, 7, 0)
let easyScore = AnalysisPeriodScore.card(
    workouts: [workout(start: easyAnchor, meters: 1_000, heart: 90)],
    window: .week,
    anchor: easyAnchor,
    calendar: periodCalendar
)
check(easyScore.composite == 50, "heart rate 90 is a training score of 50, got \(easyScore.composite)")

if failures.isEmpty {
    print("analysis-score-check ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
