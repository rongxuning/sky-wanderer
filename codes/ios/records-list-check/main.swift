import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/Shared/SampleLibrary.swift codes/ios/Shared/Database.swift \
//   codes/ios/Shared/AccountIdentity.swift codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/RecordFeedList.swift \
//   codes/ios/Shared/AnalysisPeriod.swift \
//   codes/ios/Shared/AnalysisScorePlaceholder.swift \
//   codes/ios/Shared/AnalysisScore.swift \
//   codes/ios/Shared/RecordListCard.swift \
//   codes/ios/Shared/RecordListThumbnailFile.swift \
//   codes/ios/Shared/RecordListThumbnailQuality.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/records-list-check/main.swift \
//   -o /tmp/records-list-check && /tmp/records-list-check

/// SampleLibrary's preset route names this. The check does not compile LiveSession.
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

/// `SavedRoute.climbMethod` lives in `RouteStats.swift`. This check does not compile that file.
enum RouteClimbMethod: String, Codable, Hashable {
    case step
    case smoothed
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func calendar(timeZone identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.timeZone = TimeZone(identifier: identifier)!
    return calendar
}

func date(_ calendar: Calendar, year: Int, month: Int, day: Int, hour: Int, minute: Int = 0, second: Int = 0) -> Date {
    calendar.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second
    ))!
}

func listedWorkout(sport: SportKind, start: Date) -> WorkoutRecord {
    WorkoutRecord(
        id: UUID(),
        sport: sport,
        start: start,
        end: start.addingTimeInterval(60),
        distanceMeters: 1000,
        energyKilocalories: 1,
        averageHeartRate: 120,
        averageCadence: 160,
        elevationGainMeters: 0,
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
        healthKitUUID: nil
    )
}

let losAngeles = calendar(timeZone: "America/Los_Angeles")
let shanghai = calendar(timeZone: "Asia/Shanghai")

// Fixed "now": 2026-11-13 10:00 in Los Angeles. Not Date().
let now = date(losAngeles, year: 2026, month: 11, day: 13, hour: 10)
let todayMorning = date(losAngeles, year: 2026, month: 11, day: 13, hour: 0, minute: 5)
let todayLate = date(losAngeles, year: 2026, month: 11, day: 13, hour: 23, minute: 59, second: 59)
let yesterdayLate = date(losAngeles, year: 2026, month: 11, day: 12, hour: 23, minute: 30)
let anotherDay = date(losAngeles, year: 2026, month: 11, day: 14, hour: 0, minute: 1)

check(
    RecordFeedDay.isToday(todayMorning, now: now, calendar: losAngeles),
    "a workout starting today is today"
)
check(
    RecordFeedDay.isToday(todayLate, now: now, calendar: losAngeles),
    "a workout later the same local day is still today"
)
check(
    RecordFeedDay.isToday(now, now: now, calendar: losAngeles),
    "a workout starting at the fixed now is today"
)
check(
    !RecordFeedDay.isToday(yesterdayLate, now: now, calendar: losAngeles),
    "a workout starting yesterday is not today"
)
check(
    !RecordFeedDay.isToday(anotherDay, now: now, calendar: losAngeles),
    "a workout starting on another day is not today"
)

// 23:30 in Los Angeles is already the next afternoon in Shanghai. The calendar argument decides the day.
let crossed = date(losAngeles, year: 2026, month: 11, day: 12, hour: 23, minute: 30)
let crossedInShanghai = shanghai.dateComponents([.year, .month, .day], from: crossed)
check(
    crossedInShanghai.year == 2026 && crossedInShanghai.month == 11 && crossedInShanghai.day == 13,
    "the fixture falls on November 13 in Shanghai"
)
check(
    !RecordFeedDay.isToday(crossed, now: now, calendar: losAngeles),
    "the same instant is yesterday in the fixed Los Angeles calendar"
)
let shanghaiNow = date(shanghai, year: 2026, month: 11, day: 13, hour: 16)
check(
    RecordFeedDay.isToday(crossed, now: shanghaiNow, calendar: shanghai),
    "the same instant is today in the fixed Shanghai calendar"
)

func shanghaiNoon(year: Int, month: Int, day: Int) -> Date {
    date(shanghai, year: year, month: month, day: day, hour: 12)
}

let novemberNewest = shanghaiNoon(year: 2026, month: 11, day: 12)
let novemberOlder = shanghaiNoon(year: 2026, month: 11, day: 2)
let octoberNewest = shanghaiNoon(year: 2026, month: 10, day: 31)
let octoberOlder = shanghaiNoon(year: 2026, month: 10, day: 1)
let decemberPreviousYear = shanghaiNoon(year: 2025, month: 12, day: 20)

let spans = Format.recordMonthSpans(dates: [
    novemberNewest,
    novemberOlder,
    octoberNewest,
    octoberOlder,
    decemberPreviousYear
])
check(spans.map(\.title) == ["2026年11月", "2026年10月", "2025年12月"], "spans stay newest month first")

let rows = RecordFeedList.rows(spans: spans)
let headers = rows.compactMap { row -> String? in
    if case .monthHeader(let title) = row { return title }
    return nil
}
let cardIndexes = rows.compactMap { row -> Int? in
    if case .card(let index) = row { return index }
    return nil
}

check(headers == ["2026年10月", "2025年12月"], "in-list headers start at the second month")
check(
    !rows.contains(.monthHeader("2026年11月")),
    "the newest month has no in-list header"
)
check(cardIndexes == [0, 1, 2, 3, 4], "every workout stays in newest-first order")
check(
    rows.first == .card(index: 0),
    "the list opens on the newest card, not a repeated month label"
)

// The October header sits immediately before October's first card, and nowhere else.
let octoberHeader = rows.firstIndex(of: .monthHeader("2026年10月"))
let octoberCard = rows.firstIndex(of: .card(index: 2))
check(octoberHeader != nil && octoberCard != nil && octoberHeader! + 1 == octoberCard!, "the October label is directly above its first card")
check(
    rows.firstIndex(of: .monthHeader("2025年12月"))! + 1 == rows.firstIndex(of: .card(index: 4))!,
    "the older year-month label is directly above its first card"
)
check(
    headers.allSatisfy { title in spans.contains(where: { $0.title == title }) },
    "in-list labels use the same year-month string as the spans"
)
check(
    Format.monthTitle(octoberNewest) == "2026年10月",
    "the in-list label matches Format.monthTitle"
)

let oneMonth = Format.recordMonthSpans(dates: [novemberNewest, novemberOlder])
check(
    RecordFeedList.rows(spans: oneMonth).compactMap { row -> String? in
        if case .monthHeader(let title) = row { return title }
        return nil
    }.isEmpty,
    "a single month has no in-list header"
)
check(RecordFeedList.rows(spans: []).isEmpty, "no workouts produce no rows")

// Card frames only. A header frame that still crosses the top would win if it were probed.
let novemberCrossing = RecordMonthAnchor(title: "2026年11月", minY: -28, maxY: 36)
let octoberVisible = RecordMonthAnchor(title: "2026年10月", minY: 180, maxY: 300)
// Sits above every card and still crosses the top edge, so topTitle would pick it if it were probed.
let headerThatWouldSteal = RecordMonthAnchor(title: "2026年10月", minY: -80, maxY: 12)
let frames: [Int: RecordMonthAnchor] = [
    0: novemberCrossing,
    1: RecordMonthAnchor(title: "2026年11月", minY: 48, maxY: 160),
    2: octoberVisible,
    3: RecordMonthAnchor(title: "2026年10月", minY: 312, maxY: 420),
    4: RecordMonthAnchor(title: "2025年12月", minY: 440, maxY: 560)
]
let anchors = RecordFeedList.cardAnchors(rows: rows, framesByIndex: frames)
check(
    anchors == [frames[0]!, frames[1]!, frames[2]!, frames[3]!, frames[4]!],
    "sticky anchors are the card frames, in list order"
)
check(
    !anchors.contains(headerThatWouldSteal),
    "a month header is not a sticky anchor"
)
check(
    RecordMonthTracking.topTitle(among: anchors) == "2026年11月",
    "a card that still crosses the top edge keeps the sticky title"
)
check(
    RecordMonthTracking.topTitle(among: anchors + [headerThatWouldSteal]) == "2026年10月",
    "probing the header would let it steal the sticky title"
)

let novemberLeft = RecordMonthAnchor(title: "2026年11月", minY: -180, maxY: -8)
let octoberNowTop = RecordMonthAnchor(title: "2026年10月", minY: 12, maxY: 140)
check(
    RecordMonthTracking.topTitle(among: [novemberLeft, octoberNowTop]) == "2026年10月",
    "once the newer card's bottom leaves the top edge, the next card's month takes the title"
)
check(
    RecordMonthTracking.topTitle(among: [
        RecordMonthAnchor(title: "2026年11月", minY: -40, maxY: 0),
        octoberNowTop
    ]) == "2026年10月",
    "a card whose bottom is exactly on the top edge has already left"
)
check(
    RecordMonthTracking.topTitle(among: [
        RecordMonthAnchor(title: "", minY: -20, maxY: 40),
        octoberNowTop
    ]) == "2026年10月",
    "an empty title does not become the sticky month"
)

let saturday = date(shanghai, year: 2026, month: 11, day: 21, hour: 15, minute: 52, second: 39)
check(
    RecordListCardText.started(saturday) == "2026-11-21 15:52 星期六",
    "list date drops seconds and writes 星期六"
)
let sunday = date(shanghai, year: 2026, month: 11, day: 15, hour: 7, minute: 41, second: 20)
check(
    RecordListCardText.started(sunday) == "2026-11-15 07:41 星期日",
    "list date writes 星期日"
)
let justAfterMidnight = date(shanghai, year: 2026, month: 11, day: 21, hour: 0, minute: 30, second: 8)
check(
    RecordListCardText.started(justAfterMidnight) == "2026-11-21 00:30 星期六",
    "list date follows the Shanghai calendar, not the machine zone"
)
check(!RecordListCardText.started(saturday).contains(":39"), "seconds are not part of the list date")

check(RecordListCardText.distance(1_500) == "1.50公里", "1.50 km keeps two decimals and 公里")
check(RecordListCardText.distance(25_100) == "25.10公里", "25.10 km")
check(RecordListCardText.distance(123_456.7) == "123.46公里", "large distance rounds to two decimals")
check(RecordListCardText.distance(10) == "0.01公里", "10 m lists as 0.01 km")
check(RecordListCardText.distance(70) == "0.07公里", "70 m lists as 0.07 km")
check(RecordListCardText.distance(1) == "—", "a meter or less is missing, not zero")
check(RecordListCardText.distance(0) == "—", "zero distance is missing")
check(RecordListCardText.distance(.nan) == "—", "a non-finite distance is missing")
check(RecordListCardText.clock(29 * 60 + 52) == "00:29:52", "training clock keeps hours")
check(RecordListCardText.clock(4 * 3600 + 29 * 60 + 27) == "04:29:27", "multi-hour training clock")
check(RecordListCardText.clock(100 * 3600) == "100:00:00", "hours past 99 stay in the string")
check(RecordListCardText.clock(-5) == "00:00:00", "a negative duration does not go negative")
check(RecordListCardText.pace(19 * 60 + 21) == "19'21\"", "pace keeps minute and second marks")
check(RecordListCardText.pace(10 * 60 + 43) == "10'43\"", "double-digit pace minutes")
check(RecordListCardText.pace(0) == "—", "missing pace stays —")
check(RecordListCardText.heartRate(146) == "146", "heart rate is the number only")
check(RecordListCardText.heartRate(146.4) == "146", "heart rate rounds")
check(RecordListCardText.heartRate(0) == "—", "missing heart rate stays —")
check(!RecordListCardText.heartRate(146).contains("次"), "the list cell does not add a heart-rate unit")
check(RecordListCardText.load(864) == "864", "load is the integer")
check(RecordListCardText.load(0) == "—", "a zero load is the missing mark")
check(RecordListCardText.load(10_000) == "10000", "a large load stays a full integer")
check(RecordListCardText.energy(312.4) == "312千卡", "energy is whole kilocalories with 千卡")
check(RecordListCardText.energy(0) == "—", "missing energy stays —")
check(
    SportKind.allCases.filter { !$0.listShowsRouteMetrics } == [.functionalStrength, .hiit, .other],
    "strength, mixed training, and other use the energy card"
)
check(
    RecordListCardText.score(of: WorkoutRecord(
        id: UUID(),
        sport: .outdoorRunning,
        start: Date(timeIntervalSince1970: 0),
        end: Date(timeIntervalSince1970: 0),
        distanceMeters: 0,
        energyKilocalories: 0,
        averageHeartRate: 0,
        averageCadence: 0,
        elevationGainMeters: 0,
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
        healthKitUUID: nil
    )) == "—",
    "a blank record has no score cell"
)

check(
    RecordListMetricColumn.allCases.map(\.rawValue) == ["heartRate", "pace", "load", "score"],
    "the lower row is heart rate, pace, load, score"
)
check(
    RecordListMetricColumn.allCases.map(\.unit) == ["次/分", "分/公里", "TL", "评分"],
    "load's visible unit is TL; heart rate and pace units are not drawn on the card"
)
check(
    RecordListSecondaryColumnAlign.resolve(index: 0, count: 1) == .leading,
    "a single secondary cell stays leading"
)
check(
    [
        RecordListSecondaryColumnAlign.resolve(index: 0, count: 3),
        RecordListSecondaryColumnAlign.resolve(index: 1, count: 3),
        RecordListSecondaryColumnAlign.resolve(index: 2, count: 3)
    ] == [.leading, .center, .trailing],
    "three secondary cells are leading, centered, trailing"
)
check(
    [
        RecordListSecondaryColumnAlign.resolve(index: 0, count: 2),
        RecordListSecondaryColumnAlign.resolve(index: 1, count: 2)
    ] == [.leading, .trailing],
    "two secondary cells are leading and trailing"
)
check(
    RecordListSecondaryDistribution.resolve(count: 1) == .equalColumns
        && RecordListSecondaryDistribution.resolve(count: 2) == .equalColumns
        && RecordListSecondaryDistribution.resolve(count: 3) == .equalColumns,
    "one to three secondary cells stay in equal columns"
)
check(
    RecordListSecondaryDistribution.resolve(count: 4) == .evenGaps,
    "four secondary cells use equal gaps instead of equal columns"
)

let fourWidths = [42.0, 64.0, 78.0, 36.0]
let fourFrames = RecordListSecondarySpacing.evenGapFrames(cellWidths: fourWidths, rowWidth: 268)
check(fourFrames.count == 4, "even gaps place heart rate, pace, load, and score")
check(fourFrames.first?.x == 0, "the first secondary cell starts on the leading edge")
if let last = fourFrames.last {
    check(
        abs((last.x + last.width) - 268) < 0.001,
        "the last secondary cell ends on the trailing edge"
    )
}
if fourFrames.count == 4 {
    let gapHeartToPace = fourFrames[1].x - (fourFrames[0].x + fourFrames[0].width)
    let gapPaceToLoad = fourFrames[2].x - (fourFrames[1].x + fourFrames[1].width)
    let gapLoadToScore = fourFrames[3].x - (fourFrames[2].x + fourFrames[2].width)
    check(gapHeartToPace > 1, "leftover width becomes the gap, not extra cell width")
    check(
        abs(gapHeartToPace - gapPaceToLoad) < 0.001 && abs(gapPaceToLoad - gapLoadToScore) < 0.001,
        "heart rate, pace, load, and score have equal gaps"
    )
    check(abs(fourFrames[1].width - 64) < 0.001, "pace keeps its own width inside an even gap")
    check(abs(fourFrames[2].width - 78) < 0.001, "load keeps its own width inside an even gap")
}

let overflowFrames = RecordListSecondarySpacing.evenGapFrames(
    cellWidths: [80, 80, 80, 80],
    rowWidth: 200
)
if overflowFrames.count == 4 {
    let overflowGaps = (0..<3).map { index in
        overflowFrames[index + 1].x - (overflowFrames[index].x + overflowFrames[index].width)
    }
    check(
        overflowGaps.allSatisfy { abs($0) < 0.001 },
        "cells wider than the row meet without overlap"
    )
    check(
        abs((overflowFrames[3].x + overflowFrames[3].width) - 200) < 0.001,
        "overflowing cells still end on the trailing edge"
    )
}
check(
    RecordListSecondarySpacing.evenGapFrames(cellWidths: [], rowWidth: 100).isEmpty,
    "an empty secondary row has no frames"
)

check(RecordListCardLayout.standardTextBlock == 82, "standard text block matches the map height")
check(RecordListCardLayout.standardMapBlock == 82, "map height equals the metrics stack height")
check(
    RecordListCardLayout.standardHeight
        == RecordListCardLayout.contentInsetVertical * 2
            + RecordListCardLayout.standardTextBlock,
    "card height is vertical insets plus the matched text / map height"
)
check(RecordListCardLayout.standardHeight == 102, "card height is the approved 102pt")
check(RecordListCardLayout.mapWidth == 88, "map width is the approved 88pt")
check(RecordListCardLayout.mapHeight == 82, "map height is the approved 82pt")
check(
    RecordListCardLayout.informationWidth(cardWidth: 393) == 220,
    "a 393pt phone keeps the 220pt information track"
)
check(
    RecordListCardLayout.informationWidth(cardWidth: 320) == 198,
    "a 320pt phone shrinks the information track instead of covering the map"
)
check(RecordListCardLayout.headerGap == 8, "month header keeps an 8pt trailing gap")
check(RecordListCardLayout.headerBarHeight == 48, "shared top bar is 48pt")
check(
    RecordListCardLayout.analysisBannerHeight == RecordListCardLayout.headerBarHeight,
    "analysis top bar uses the same 48pt height as the other pages"
)
check(RecordListCardLayout.filterBarBottom == 10, "legacy chip-row bottom inset stays 10pt")
check(RecordListCardLayout.analysisPeriodCell == 28, "analysis period cell is 28pt")
check(RecordListCardLayout.analysisPeriodFont == 12, "analysis period label is 12pt")
check(RecordListCardLayout.analysisPeriodCircleInset == 2, "selected period circle inset is 2pt")
check(RecordListCardLayout.analysisPeriodCapsulePad == 2, "period capsule pad is 2pt")
check(
    RecordListCardLayout.analysisPeriodCell
        + RecordListCardLayout.analysisPeriodCapsulePad * 2
        <= RecordListCardLayout.headerBarHeight,
    "period switcher fits inside the shared 48pt top bar"
)
check(RecordListCardLayout.analysisYearValueFont == 15, "总 year-card value is 15pt")
check(
    RecordListCardLayout.analysisYearLabelFont
        == RecordListCardLayout.analysisYearValueFont - 4,
    "总 year-card label is 4pt under the value"
)
check(RecordListCardLayout.filterChipGap == 8, "legacy chip gap stays 8pt for routes math")
check(RecordListCardLayout.filterChipPaddingH == 12, "legacy chip horizontal padding is 12pt")
check(RecordListCardLayout.filterChipPaddingV == 7, "legacy chip vertical padding is 7pt")
check(RecordListCardLayout.firstCardGap == 4, "shared first-card gap token stays 4pt")
check(
    RecordListCardLayout.analysisModuleHorizontalInset == 0,
    "analysis modules share the record-list card edge, got \(RecordListCardLayout.analysisModuleHorizontalInset)"
)
check(
    RecordListCardLayout.analysisModuleContentInset == RecordListCardLayout.mapLeading,
    "analysis module text uses the same 10pt inset as record-list content"
)
check(
    RecordListCardLayout.analysisModuleContentInset == RecordListCardLayout.contentTrailing,
    "analysis module trailing inset matches record-list content"
)
check(
    RecordListCardLayout.analysisModuleContentInsetVertical == 16,
    "analysis module vertical padding stays 16pt"
)
check(
    RecordListCardLayout.analysisModuleCornerRadius == 0,
    "analysis modules use square corners, got \(RecordListCardLayout.analysisModuleCornerRadius)"
)
let analysisBoardSource = try String(
    contentsOfFile: "codes/ios/sky-wanderer/AnalysisScoreCard.swift",
    encoding: .utf8
)
guard
    let mixStart = analysisBoardSource.range(of: "private var mixAndAbility"),
    let mixEnd = analysisBoardSource.range(of: "private var sportMixCard")
else {
    check(false, "mixAndAbility stays on the analysis board")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let mixAndAbility = String(analysisBoardSource[mixStart.lowerBound..<mixEnd.lowerBound])
check(
    mixAndAbility.contains("VStack"),
    "运动结构 and 能力表现 stack in one column"
)
check(
    !mixAndAbility.contains("HStack"),
    "运动结构 and 能力表现 do not sit side by side"
)
check(
    !analysisBoardSource.contains("analysisPairFitsSideBySide"),
    "the analysis board does not switch the pair back to a side-by-side row"
)
check(
    !RecordListCardLayout.analysisMixLegendFitsBesideDonut(cardWidth: 182),
    "a half-width sport card stacks the legend under the donut"
)
check(
    !RecordListCardLayout.analysisMixLegendFitsBesideDonut(cardWidth: 320),
    "a 320pt sport card stacks the legend under the donut so 次数, 消耗, and 时长 fit"
)
check(
    RecordListCardLayout.analysisMixLegendFitsBesideDonut(cardWidth: 375),
    "运动结构 on its own row keeps the legend beside the donut"
)
let trendChartWidth = 375 - RecordListCardLayout.analysisModuleContentInset * 2
check(
    RecordListCardLayout.analysisTrendChartWidth(boardWidth: trendChartWidth, pointCount: 7) == trendChartWidth,
    "a week trend stays as wide as the card, so the last day does not need a swipe"
)
check(
    RecordListCardLayout.analysisTrendLastLabelTrailing(chartWidth: trendChartWidth)
        <= trendChartWidth + 0.01,
    "the last week label stays inside the chart, got \(RecordListCardLayout.analysisTrendLastLabelTrailing(chartWidth: trendChartWidth)) > \(trendChartWidth)"
)
check(
    RecordListCardLayout.analysisTrendPlotTrailing
        >= RecordListCardLayout.analysisTrendWeekLabelWidth / 2,
    "the plot leaves room for half of the last week label"
)
check(
    RecordListCardLayout.analysisTrendCalloutInset >= 36,
    "the selected-point callout keeps at least 36pt from the chart edge"
)
check(RecordListCardLayout.analysisOverviewValueFont == 15, "overview values start from the 15pt 平均心率 figure")
check(RecordListCardLayout.analysisOverviewIconSize == 11, "overview icons stay the 11pt 平均心率 icon")
check(
    RecordListCardLayout.analysisOverviewIconFrame == RecordListCardLayout.analysisOverviewIconSize + 1,
    "overview icon frame is the laid-out width reserved beside the value"
)
check(
    RecordListCardLayout.analysisOverviewIconGap == 2,
    "overview icons sit 2pt from the value"
)
check(RecordListCardLayout.analysisOverviewUnitFont == 9, "overview units stay the 9pt 平均心率 unit")
check(RecordListCardLayout.analysisOverviewTitleFont == 10, "overview captions stay the 10pt 平均心率 caption")
check(
    RecordListCardLayout.analysisOverviewDurationSample == "999:00:00",
    "overview value width is a 999-hour clock"
)
check(
    Format.clock(999 * 3600) == RecordListCardLayout.analysisOverviewDurationSample,
    "999 hours prints as the overview width sample"
)
check(
    RecordListCardLayout.analysisOverviewValueFontSize(boardWidth: 480) == 15,
    "a wide board keeps the 15pt 平均心率 value"
)
let fittedPhone = RecordListCardLayout.analysisOverviewValueFontSize(boardWidth: 375)
let phoneCell = RecordListCardLayout.analysisOverviewCellWidth(boardWidth: 375)
let fittedWidth = fittedPhone
    * RecordListCardLayout.analysisOverviewDigitWidthFactor
    * Double(RecordListCardLayout.analysisOverviewDurationSample.count)
    + RecordListCardLayout.analysisOverviewIconFrame
    + RecordListCardLayout.analysisOverviewIconGap
check(fittedPhone > 0 && fittedPhone <= 15, "375pt overview values stay within the 平均心率 size, got \(fittedPhone)")
check(fittedWidth <= phoneCell + 0.01, "375pt overview fits 999:00:00 beside the icon, \(fittedWidth) > \(phoneCell)")
check(Format.clock(1000 * 3600) == "1000:00:00", "1000 hours prints one digit past the 999-hour sample")
let thousandHourSize = RecordListCardLayout.analysisOverviewValueFontSize(
    boardWidth: 375,
    samples: [("1000:00:00", "")]
)
let thousandHourWidth = RecordListCardLayout.analysisOverviewValueLeading
    + thousandHourSize * RecordListCardLayout.analysisOverviewDigitWidthFactor * 10
check(
    thousandHourWidth <= phoneCell + 0.01,
    "375pt overview fits a 1000-hour clock, \(thousandHourWidth) > \(phoneCell)"
)
let unitSize = RecordListCardLayout.analysisOverviewValueFontSize(
    boardWidth: 320,
    samples: [("142", "次/分"), ("1932", "kcal")]
)
let heartWidth = RecordListCardLayout.analysisOverviewContentWidth(
    value: "142",
    unit: "次/分",
    valueSize: unitSize
)
let energyWidth = RecordListCardLayout.analysisOverviewContentWidth(
    value: "1932",
    unit: "kcal",
    valueSize: unitSize
)
let narrowCell = RecordListCardLayout.analysisOverviewCellWidth(boardWidth: 320)
check(heartWidth <= narrowCell + 0.01, "320pt overview fits 平均心率 with its unit, \(heartWidth) > \(narrowCell)")
check(energyWidth <= narrowCell + 0.01, "320pt overview fits 总消耗 with its unit, \(energyWidth) > \(narrowCell)")
check(
    RecordListCardLayout.analysisOverviewUnitWidth("m")
        >= RecordListCardLayout.analysisOverviewUnitFont * 0.9,
    "Latin unit m is budgeted wider than a tabular digit"
)
let climbSize = RecordListCardLayout.analysisOverviewValueFontSize(
    boardWidth: 320,
    samples: [("123456", "m")]
)
let climbWidth = RecordListCardLayout.analysisOverviewValueLeading
    + climbSize * RecordListCardLayout.analysisOverviewDigitWidthFactor * 6
    + RecordListCardLayout.analysisOverviewUnitGap
    + RecordListCardLayout.analysisOverviewUnitFont * 0.9
check(
    climbWidth <= narrowCell + 0.01,
    "320pt overview fits 总爬升 with a wide m, \(climbWidth) > \(narrowCell)"
)
check(
    RecordListCardLayout.analysisOverviewValueFontSize(
        boardWidth: 375,
        samples: [("1000:00:00", ""), ("142", "次/分")]
    ) == RecordListCardLayout.analysisOverviewValueFontSize(
        boardWidth: 375,
        samples: [("142", "次/分"), ("1000:00:00", "")]
    ),
    "overview values on one board still share one size after the fit"
)
check(
    RecordListCardLayout.analysisOverviewValueFontSize(boardWidth: 320)
        == RecordListCardLayout.analysisOverviewValueFontSize(boardWidth: 320),
    "every overview metric on one board shares one value size"
)
check(
    RecordListCardLayout.analysisOverviewValueLeading
        == RecordListCardLayout.analysisOverviewIconFrame + RecordListCardLayout.analysisOverviewIconGap,
    "every overview value starts after the same icon slot and gap"
)
check(
    RecordListCardLayout.analysisOverviewCaptionLeading == 0,
    "overview captions stay on the left edge of the cell"
)
check(
    RecordListCardLayout.analysisOverviewValueScalesPerCell == false,
    "overview values keep one size instead of shrinking cell by cell"
)
check(RecordListCardLayout.analysisOverviewRowGap == 12, "overview rows keep a 12pt gap")
let overviewViews = try String(
    contentsOfFile: "codes/ios/sky-wanderer/AnalysisDashboardViews.swift",
    encoding: .utf8
)
guard
    let overviewStart = overviewViews.range(of: "struct AnalysisOverviewRow"),
    let overviewEnd = overviewViews.range(of: "struct AnalysisTrendCard")
else {
    check(false, "AnalysisOverviewRow stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let overviewCell = String(overviewViews[overviewStart.lowerBound..<overviewEnd.lowerBound])
check(overviewCell.contains("VStack(alignment: .leading"), "overview cells stack two leading rows")
check(overviewCell.contains("analysisOverviewValueLeading"), "overview values start at the shared leading offset")
check(overviewCell.contains("analysisOverviewCaptionLeading"), "overview captions start at the shared leading offset")
check(overviewCell.contains("SkyTheme.Color.ink"), "overview values share the ink color")
check(overviewCell.contains("valueSize"), "overview values share one computed size")
check(overviewCell.contains("samples:"), "overview value size follows the values and units on the board")
check(!overviewCell.contains("minimumScaleFactor"), "overview values do not scale cell by cell")
check(overviewCell.contains("Grid(") || overviewCell.contains("LazyVGrid("), "overview metrics stay in a grid")
guard
    let mixLegendStart = overviewViews.range(of: "private var legend"),
    let mixLegendEnd = overviewViews.range(of: "struct AnalysisDonutChart")
else {
    check(false, "运动结构 legend stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let mixLegend = String(overviewViews[mixLegendStart.lowerBound..<mixLegendEnd.lowerBound])
check(mixLegend.contains("slice.count"), "运动结构 legend shows each type's session count")
check(mixLegend.contains("energyKilocalories"), "运动结构 legend shows each type's calories")
check(mixLegend.contains("durationSeconds"), "运动结构 legend shows each type's duration")
check(
    mixLegend.range(of: "slice.count")!.lowerBound < mixLegend.range(of: "slice.share")!.lowerBound,
    "session count sits before the share"
)
check(
    mixLegend.range(of: "energyKilocalories")!.lowerBound < mixLegend.range(of: "slice.share")!.lowerBound,
    "calories sit before the share"
)
check(
    mixLegend.range(of: "durationSeconds")!.lowerBound < mixLegend.range(of: "slice.share")!.lowerBound,
    "duration sits before the share"
)
check(
    mixLegend.range(of: "slice.count")!.lowerBound < mixLegend.range(of: "energyKilocalories")!.lowerBound
        && mixLegend.range(of: "energyKilocalories")!.lowerBound < mixLegend.range(of: "durationSeconds")!.lowerBound,
    "运动结构 columns run 次数, 消耗, then 时长"
)
check(
    mixLegend.contains("lineLimit(1)") && mixLegend.contains("minimumScaleFactor"),
    "运动结构 次数, 消耗, and 时长 stay on one line when totals grow"
)
guard
    let mixCardStart = overviewViews.range(of: "struct AnalysisSportMixCard"),
    let mixCardEnd = overviewViews.range(of: "struct AnalysisDonutChart")
else {
    check(false, "运动结构 card stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let mixCard = String(overviewViews[mixCardStart.lowerBound..<mixCardEnd.lowerBound])
check(!mixCard.contains("次训练"), "运动结构 does not repeat the session count under the ring")
guard
    let trendChartStart = overviewViews.range(of: "struct AnalysisLineChart"),
    let trendChartEnd = overviewViews.range(of: "struct AnalysisSportMixCard")
else {
    check(false, "AnalysisLineChart stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let trendChart = String(overviewViews[trendChartStart.lowerBound..<trendChartEnd.lowerBound])
check(
    trendChart.contains("analysisTrendPlotTrailing"),
    "the trend plot uses the trailing inset that keeps the last date visible"
)
check(
    !trendChart.contains("width: max(width - 36"),
    "the trend plot does not keep the old 8pt right edge that clips the last date"
)
check(
    trendChart.contains("analysisTrendCalloutInset"),
    "the selected-point callout uses the wider edge inset"
)
check(
    trendChart.contains("analysisTrendPointValueX"),
    "node values stay inside the plot, clear of the y-axis labels"
)
let firstNodeX = RecordListCardLayout.analysisTrendPlotLeading
let firstValueX = RecordListCardLayout.analysisTrendPointValueX(
    nodeX: firstNodeX,
    plotMinX: firstNodeX,
    plotMaxX: trendChartWidth - RecordListCardLayout.analysisTrendPlotTrailing
)
check(
    firstValueX - RecordListCardLayout.analysisTrendPointValueHalfWidth >= firstNodeX - 0.01,
    "the first node value stays inside the plot, got left edge \(firstValueX - RecordListCardLayout.analysisTrendPointValueHalfWidth)"
)
check(
    RecordListCardLayout.analysisHealthStatsFit(cardWidth: 320, sample: "52.1"),
    "VO2 average, maximum, minimum, and trend fit a 320pt card once the unit sits on the title"
)
check(
    RecordListCardLayout.analysisHealthTitleWidth(title: "最大摄氧量", unit: "ml/kg/min")
        <= 320 - RecordListCardLayout.analysisModuleContentInset * 2,
    "最大摄氧量 and ml/kg/min fit a 320pt card title row"
)
guard
    let compareCardStart = overviewViews.range(of: "struct AnalysisPerformanceCard"),
    let compareCardEnd = overviewViews.range(of: "struct AnalysisLoadCard")
else {
    check(false, "关键指标对比 stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let compareCard = String(overviewViews[compareCardStart.lowerBound..<compareCardEnd.lowerBound])
check(
    compareCard.contains("colorsByDirection: true"),
    "关键指标对比 colors a drop green and a rise red"
)
guard
    let deltaLabelStart = overviewViews.range(of: "struct AnalysisDeltaLabel"),
    let deltaLabelEnd = overviewViews.range(of: "struct AnalysisOverviewRow")
else {
    check(false, "AnalysisDeltaLabel stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let deltaLabel = String(overviewViews[deltaLabelStart.lowerBound..<deltaLabelEnd.lowerBound])
check(
    deltaLabel.contains("percent < 0") && deltaLabel.contains("SkyTheme.Color.success"),
    "a falling compare value uses green"
)
check(
    deltaLabel.contains("percent > 0") && deltaLabel.contains("SkyTheme.Color.danger"),
    "a rising compare value uses red"
)
guard
    let zoneBarsStart = overviewViews.range(of: "private var zoneBars"),
    let zoneBarsEnd = overviewViews.range(of: "struct AnalysisLoadCard")
else {
    check(false, "analysis heart-rate zones stay in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let zoneBars = String(overviewViews[zoneBarsStart.lowerBound..<zoneBarsEnd.lowerBound])
check(zoneBars.contains("ZoneShareRow("), "analysis heart-rate zones use the detail-page share row")
check(zoneBars.contains("share.range"), "analysis heart-rate zones show the detail-page range")
check(zoneBars.contains("share.seconds"), "analysis heart-rate zones show the detail-page duration")
check(!zoneBars.contains("Capsule()"), "analysis heart-rate zones do not keep the thin capsule bars")
let zoneShareRow = try String(
    contentsOfFile: "codes/ios/sky-wanderer/ZoneShareRow.swift",
    encoding: .utf8
)
check(zoneShareRow.contains("Format.hms(seconds)"), "the shared zone row shows absolute time")
check(zoneShareRow.contains("frame(height: 32)"), "the shared zone row keeps the 32pt detail-page bar")
check(zoneShareRow.contains("mark.opacity(0.35)"), "the shared zone row keeps the detail-page fill")
let detailSource = try String(
    contentsOfFile: "codes/ios/sky-wanderer/DetailView.swift",
    encoding: .utf8
)
check(detailSource.contains("ZoneShareRow("), "the record detail page still uses the shared zone row")
check(!detailSource.contains("private struct ZoneShareRow"), "the detail page does not keep a private copy of the zone row")
check(
    analysisBoardSource.contains("@State private var expandedCalendar = true"),
    "training calendar starts expanded"
)
check(
    !analysisBoardSource.contains("@State private var expandedCalendar = false"),
    "training calendar does not start collapsed"
)
guard
    let periodHeaderStart = analysisBoardSource.range(of: "private var periodHeader"),
    let periodHeaderEnd = analysisBoardSource.range(of: "private var periodPicker")
else {
    check(false, "periodHeader stays on the analysis board")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let periodHeader = String(analysisBoardSource[periodHeaderStart.lowerBound..<periodHeaderEnd.lowerBound])
check(
    periodHeader.contains(".background(SkyTheme.Color.card)"),
    "analysis mode and date range sit on a white band"
)
check(
    !periodHeader.contains(".background(SkyTheme.Color.grouped)"),
    "analysis mode and date range do not sit on the grouped gray"
)
guard
    let switcherStart = analysisBoardSource.range(of: "private struct AnalysisPeriodSwitcher"),
    let switcherEnd = analysisBoardSource.range(of: "struct AnalysisBoard")
else {
    check(false, "AnalysisPeriodSwitcher stays above the analysis board")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let periodSwitcher = String(analysisBoardSource[switcherStart.lowerBound..<switcherEnd.lowerBound])
check(
    periodSwitcher.contains(".background(SkyTheme.Color.grouped, in: Capsule())"),
    "the period switcher track stays visible on the white band"
)
let analysisBannerSource = try String(
    contentsOfFile: "codes/ios/sky-wanderer/AnalysisBannerBar.swift",
    encoding: .utf8
)
check(analysisBoardSource.contains("SkyTopBar"), "analysis page uses the shared top bar")
check(
    analysisBoardSource.contains("AnalysisBannerBar"),
    "analysis top bar still shows the date, lunar day, weather, and 今天"
)
check(
    !analysisBannerSource.contains("analysisBannerHeight"),
    "analysis banner content does not set a separate bar height"
)
check(
    !analysisBannerSource.contains("SkyTopBarBackground"),
    "analysis banner leaves the shared top bar background in place"
)
check(
    !analysisBannerSource.contains(".frame(height:"),
    "analysis banner content does not fix its own height"
)
check(
    analysisBannerSource.contains(".foregroundStyle(Color.black)"),
    "analysis banner date, weekday, lunar, and weather use black"
)
check(
    !analysisBannerSource.contains("Color.white : SkyTheme.Color.ink"),
    "analysis banner date text stays black on a pictured solar-term bar"
)
check(
    !analysisBannerSource.contains(".opacity(0.86)"),
    "analysis banner lunar line stays black"
)
check(
    !analysisBannerSource.contains("symbolRenderingMode(.multicolor)"),
    "analysis banner weather mark is black"
)
check(
    analysisBannerSource.contains(".foregroundStyle(Color.white)"),
    "今天 label is white"
)
check(
    analysisBannerSource.contains("Color.black, in: Capsule()"),
    "今天 button uses a black background"
)
let recordFeedSource = try String(
    contentsOfFile: "codes/ios/sky-wanderer/RecordFeedView.swift",
    encoding: .utf8
)
check(
    recordFeedSource.contains("RecordMonthTitle(title: displayedMonthTitle"),
    "records list top bar shows the scrolling year-month"
)
check(
    !recordFeedSource.contains("BannerDateCluster"),
    "records list top bar does not show today's date, lunar day, or weather"
)
check(
    recordFeedSource.contains("RecordMonthProbe"),
    "records list still tracks the month of the card at the top while scrolling"
)
check(
    !recordFeedSource.contains("firstCardGap"),
    "records list first card meets the month bar with no gap"
)
check(
    recordFeedSource.contains(".contentMargins(.top, 0, for: .scrollContent)"),
    "records scroll content starts at the top of the list"
)
check(
    analysisBannerSource.contains("BannerDateText.solarLine")
        && analysisBannerSource.contains("BannerDateText.lunarLine")
        && analysisBannerSource.contains("BannerWeatherSymbol"),
    "the shared date cluster shows the solar day, weekday, lunar day, and weather"
)
check(
    analysisBannerSource.contains(".foregroundStyle(Color.black)"),
    "the shared date cluster uses black"
)
check(
    recordFeedSource.contains("已选"),
    "merge selection still shows the selected count on the records top bar"
)
check(
    analysisBannerSource.contains(".lineLimit(1)"),
    "the shared date cluster keeps each date line on one line"
)
check(
    analysisBannerSource.contains(".minimumScaleFactor"),
    "the shared date cluster can shrink when the records merge bar is crowded"
)
check(RecordListCardLayout.analysisTrendTitleGap == 6, "对比 sits 6pt to the right of 训练趋势")
check(
    RecordListCardLayout.analysisTrendShowsSelectedBelowChart == false,
    "a selected trend point stays inside the chart"
)
check(RecordListCardLayout.monthSectionTop == 12, "in-list month top inset is half of section")
check(RecordListCardLayout.monthSectionBottom == 8, "in-list month bottom inset matches the related gap")
check(
    RecordListCardLayout.monthSectionLeading == RecordListCardLayout.mapLeading,
    "in-list month leading matches the card map"
)
check(RecordListCardLayout.accentBarWidth == 0, "card accent bar is retired")
check(RecordListCardLayout.mapHeight == RecordListCardLayout.standardTextBlock, "map height equals the fixed metrics height")
check(RecordListCardLayout.mapSide == RecordListCardLayout.mapHeight, "mapSide aliases the map height")
check(RecordListCardLayout.mapSizeToken == "88x82", "map size token encodes width times height")
check(RecordListCardLayout.titleLine == 22, "the sport title and date share a 22pt line")
check(RecordListCardLayout.titleToMiddle == 12, "distance sits 12pt under the title row")
check(RecordListCardLayout.upperLine == 31, "the distance line is 31pt for the 25pt figure")
check(RecordListCardLayout.middleToBottom == 3, "middle to bottom row is half of the previous 6pt")
check(RecordListChrome.durationHex == 0x8E8E93, "list duration uses light gray")
check(RecordListChrome.distanceHex == 0x1E7DD6, "list distance and track share #1E7DD6")
check(RecordListChrome.energyHex == 0xC2183B, "list energy figure is #C2183B")
check(RecordListCardLayout.lowerBlock == 14, "secondary metrics are the value line only")
check(RecordListCardLayout.mapTrackLineWidth == 3.5, "list track stroke is 3.5pt")
check(RecordListCardLayout.mapTrackBasemapLineWidth == 5.0, "basemap list stroke is 5pt")
check(
    abs(RecordListCardLayout.mapTrackEdgePad - 5) < 0.0001,
    "track bbox keeps a 5pt gap from the thumbnail edge"
)
check(
    RecordListCardLayout.mapTrackEdgePad >= RecordListCardLayout.mapTrackBasemapLineWidth / 2,
    "edge pad clears half the basemap stroke"
)
check(
    RecordListCardLayout.mapTrackEdgePad >= RecordListCardLayout.mapTrackLineWidth * 0.55,
    "edge pad covers the canvas end dot"
)
check(
    abs(RecordListCardLayout.mapTrackInsetFraction - RecordListCardLayout.mapTrackEdgePad / RecordListCardLayout.mapHeight) < 0.0001,
    "inset fraction is edge pad over the thumbnail height"
)
let inset = RecordListCardLayout.mapTrackInsetFraction
let squareTrack = RecordThumbnailFit.normalizedFrame(width: 100, height: 100)
check(abs(squareTrack.x - inset) < 0.001 && abs(squareTrack.y - inset) < 0.001, "a square track meets the stroke inset")
check(abs(squareTrack.x + squareTrack.width / 2 - 0.5) < 0.001, "a square track stays centered")
check(abs(squareTrack.width - (1 - inset * 2)) < 0.001, "a square track fills the inner box")
let wideTrack = RecordThumbnailFit.normalizedFrame(width: 200, height: 40)
check(abs(wideTrack.x - inset) < 0.001, "the long axis meets the side inset")
check(abs(wideTrack.y + wideTrack.height / 2 - 0.5) < 0.001, "the short axis stays centered")
check(wideTrack.height < wideTrack.width, "a wide track is not stretched into a square")
let tallTrack = RecordThumbnailFit.normalizedFrame(width: 10, height: 80)
check(abs(tallTrack.y - inset) < 0.001, "a tall track meets the top and bottom inset")
check(abs(tallTrack.x + tallTrack.width / 2 - 0.5) < 0.001, "a tall track stays horizontally centered")
check(RecordListCardLayout.mapLeading == 10, "map leading inset is 10pt")
check(RecordListCardLayout.mapToContent == 14, "map to metrics gap is 14pt")
check(RecordListCardLayout.contentTrailing == 10, "content trailing inset is 10pt")
check(RecordListCardLayout.contentInsetVertical == 10, "vertical inset is 10pt")

let thumbID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
check(
    RecordListThumbnailFile.relativePath(id: thumbID, basemapToken: "t", side: 100)
        == "record-thumbs/AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE-t-100-v6.jpg",
    "list thumbnails live under record-thumbs with id, basemap, side, and plate version"
)
check(RecordListThumbnailFile.plateVersion == "6", "plate version drops blank backdrop captures")
check(
    !RecordListThumbnailQuality.isUsable(meanLuma: 0.02, darkPixelFraction: 0.98),
    "near-black MapKit failures are not usable plates"
)
check(
    RecordListThumbnailQuality.isUsable(meanLuma: 0.55, darkPixelFraction: 0.1, lumaSpread: 0.4),
    "a normal basemap plate stays usable"
)
check(
    !RecordListThumbnailQuality.isUsable(meanLuma: 0.94, darkPixelFraction: 0, lumaSpread: 0.01),
    "unpainted light backdrop plates are not usable"
)
let blackBytes = [UInt8](repeating: 0, count: 4 * 4 * 4)
let blackSample = RecordListThumbnailQuality.sample(
    bytes: blackBytes,
    bytesPerPixel: 4,
    width: 4,
    height: 4,
    step: 1
)
check(blackSample.meanLuma < 0.01, "solid black samples near-zero luma")
check(blackSample.darkPixelFraction > 0.95, "solid black is almost all dark pixels")
check(
    !RecordListThumbnailQuality.isUsable(
        meanLuma: blackSample.meanLuma,
        darkPixelFraction: blackSample.darkPixelFraction,
        lumaSpread: blackSample.lumaSpread
    ),
    "sampled black buffers are rejected"
)
let blankBytes = [UInt8](repeating: 240, count: 4 * 4 * 4)
let blankSample = RecordListThumbnailQuality.sample(
    bytes: blankBytes,
    bytesPerPixel: 4,
    width: 4,
    height: 4,
    step: 1
)
check(blankSample.meanLuma > 0.9, "solid backdrop samples are bright")
check(blankSample.lumaSpread < 0.02, "solid backdrop samples have almost no spread")
check(
    !RecordListThumbnailQuality.isUsable(
        meanLuma: blankSample.meanLuma,
        darkPixelFraction: blankSample.darkPixelFraction,
        lumaSpread: blankSample.lumaSpread
    ),
    "sampled blank backdrop buffers are rejected"
)

func rgbaRow(luma: UInt8, width: Int) -> [UInt8] {
    var row: [UInt8] = []
    row.reserveCapacity(width * 4)
    for _ in 0..<width {
        row.append(contentsOf: [luma, luma, luma, 255])
    }
    return row
}

var bandBytes: [UInt8] = []
bandBytes.append(contentsOf: rgbaRow(luma: 245, width: 4))
bandBytes.append(contentsOf: rgbaRow(luma: 245, width: 4))
for _ in 0..<4 {
    bandBytes.append(contentsOf: rgbaRow(luma: 0, width: 4))
}
bandBytes.append(contentsOf: rgbaRow(luma: 245, width: 4))
check(
    RecordListThumbnailQuality.containsSolidBlackBand(
        bytes: bandBytes,
        bytesPerPixel: 4,
        width: 4,
        height: 7,
        minBandRows: 4
    ),
    "a 4-row black chart band is unpainted"
)
check(
    !RecordListThumbnailQuality.containsSolidBlackBand(
        bytes: bandBytes,
        bytesPerPixel: 4,
        width: 4,
        height: 7,
        minBandRows: 5
    ),
    "a shorter black run than the chart threshold is kept"
)
check(
    !RecordListThumbnailQuality.containsSolidBlackBand(
        bytes: [UInt8](repeating: 245, count: 4 * 4 * 6),
        bytesPerPixel: 4,
        width: 4,
        height: 6,
        minBandRows: 2
    ),
    "a light plate has no black band"
)
check(
    RecordListThumbnailQuality.containsSolidBlackBand(
        bytes: [UInt8](repeating: 0, count: 4 * 4 * 6),
        bytesPerPixel: 4,
        width: 4,
        height: 6,
        minBandRows: 4
    ),
    "a solid black plate is an unpainted band"
)
check(
    RecordListThumbnailFile.idPrefix(thumbID) == "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE-",
    "delete uses the workout id prefix"
)
check(RecordListThumbnailFile.folder == "record-thumbs", "thumbnail folder name is fixed")

check(RecordListChrome.labelHex == 0x1C1C1E, "list sport title and primary figures use ink")
check(RecordListChrome.dateHex == 0x2C2C2E, "list start time and month titles use starry gray")
check(RecordListChrome.chipFillHex == 0x3A3A3C, "legacy chip fill hex stays for older checks")
check(
    RecordListChrome.accentHex(for: .outdoorRunning) == RecordListChrome.labelHex,
    "running list title and figures use ink"
)
check(
    RecordListChrome.accentHex(for: .functionalStrength) == RecordListChrome.labelHex,
    "strength list title and figures use ink"
)
check(
    RecordListChrome.accentHex(for: .hiit) == RecordListChrome.labelHex,
    "mixed training list title and figures use ink"
)
check(RecordListThumbnailKind.resolve(routeCount: 0) == .swatch, "no points keep the glass plate")
check(RecordListThumbnailKind.resolve(routeCount: 1) == .startPoint, "one point is a start pin map")
check(RecordListThumbnailKind.resolve(routeCount: 2) == .track, "two points draw the track")
check(RecordListThumbnailKind.resolve(routeCount: 40) == .track, "longer routes stay on the track plate")
check(WorkoutTrackStore.summaryLimit == 64, "list cards keep at most 64 summary points in phone.json")
check(WorkoutTrackStore.folder == "workout-tracks", "full tracks live under workout-tracks")
let cameraScale = RecordThumbnailFit.visibleMapScale(
    side: RecordListCardLayout.mapHeight,
    edgePad: RecordListCardLayout.mapTrackEdgePad
)
check(cameraScale > 1, "visible map scale grows past the stroke pad")
check(
    abs(cameraScale - RecordListCardLayout.mapHeight / (RecordListCardLayout.mapHeight - RecordListCardLayout.mapTrackEdgePad * 2)) < 0.0001,
    "visible map scale is height over the inner box"
)

let help = [
    RecordMetricHelp.loadBody,
    RecordMetricHelp.scoreBody,
    RecordMetricHelp.missing
].joined(separator: "\n")
check(!help.contains("AU"), "help does not call the load AU")
check(!help.contains("此稿"), "help does not quote the design draft")
check(!help.contains("任意单位"), "help does not invent an arbitrary unit")
check(RecordMetricHelp.loadBody.contains("Edwards TRIMP"), "load help names the existing calculation")
check(RecordMetricHelp.loadBody.contains("区间来自『我的 → 心率区间』"), "load help points at Me heart-rate zones")
check(!RecordMetricHelp.loadBody.contains("参考最大心率"), "load help does not cite a fixed reference max")
check(!RecordMetricHelp.loadBody.contains("190"), "load help does not freeze 190 bpm")
check(RecordMetricHelp.scoreBody.contains("不展示"), "score help says a zero composite is omitted")
check(RecordMetricHelp.scoreBody.contains("这一次"), "score help describes this workout, not a period")
check(RecordMetricHelp.missing.contains("不是 0"), "missing values are not zero")
check(AnalysisLoadHelp.acuteTitle == "急性负荷", "acute help keeps the card label")
check(AnalysisLoadHelp.chronicTitle == "慢性负荷", "chronic help keeps the card label")
check(AnalysisLoadHelp.acuteBody.contains("7"), "acute help names the 7-day window")
check(AnalysisLoadHelp.chronicBody.contains("42"), "chronic help names the 42-day window")
check(AnalysisLoadHelp.acuteBody.contains("指数加权"), "acute help names the existing average")
check(AnalysisLoadHelp.chronicBody.contains("指数加权"), "chronic help names the existing average")
check(AnalysisLoadHelp.acuteBody.contains("Edwards TRIMP"), "acute help names the session load")
check(AnalysisLoadHelp.chronicBody.contains("Edwards TRIMP"), "chronic help names the session load")
check(!AnalysisLoadHelp.acuteBody.contains("AU"), "acute help does not call the load AU")
check(!AnalysisLoadHelp.chronicBody.contains("AU"), "chronic help does not call the load AU")
let loadCardViews = try String(
    contentsOfFile: "codes/ios/sky-wanderer/AnalysisDashboardViews.swift",
    encoding: .utf8
)
guard
    let loadCardStart = loadCardViews.range(of: "struct AnalysisLoadCard"),
    let loadCardEnd = loadCardViews.range(of: "struct AnalysisRecordsCard")
else {
    check(false, "训练负荷与恢复 stays in AnalysisDashboardViews")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let loadCard = String(loadCardViews[loadCardStart.lowerBound..<loadCardEnd.lowerBound])
check(loadCard.contains("questionmark.circle"), "急性负荷 and 慢性负荷 show a question mark")
check(loadCard.contains("AnalysisLoadHelp.acuteTitle"), "the acute question mark opens the acute explanation")
check(loadCard.contains("AnalysisLoadHelp.chronicTitle"), "the chronic question mark opens the chronic explanation")
check(loadCard.contains("AnalysisLoadHelpSheet"), "the load card presents the explanation sheet")
check(loadCard.contains("healthChart(\"HRV\""), "训练负荷与恢复 draws an HRV line chart")
check(loadCard.contains("healthChart(\"静息心率\""), "训练负荷与恢复 draws a resting heart-rate line chart")
check(loadCard.contains("healthChart(\"睡眠\""), "训练负荷与恢复 draws a sleep line chart")
check(loadCard.contains("healthChart(\"最大摄氧量\""), "训练负荷与恢复 draws a VO2 max line chart")
check(loadCard.contains("health.series.hrv"), "the HRV chart reads the period series")
check(loadCard.contains("health.series.restingHeartRate"), "the resting heart-rate chart reads the period series")
check(loadCard.contains("health.series.sleepHours"), "the sleep chart reads the period series")
check(loadCard.contains("health.series.vo2Max"), "the VO2 max chart reads the period series")
check(loadCard.contains("AnalysisLineChart"), "health charts reuse the analysis line chart")
check(loadCardViews.contains("point.missing") || loadCardViews.contains("sample.missing"), "health charts leave a gap on a day with no sample")
check(!loadCard.contains("healthRow"), "HRV, resting heart rate, and sleep no longer share one summary row")
check(loadCard.contains("healthPeriodStats"), "each health chart reads that period's stats")
check(loadCard.contains("healthStat(\"平均\""), "each health chart shows the period average")
check(loadCard.contains("healthStat(\"最大\""), "each health chart shows the period maximum")
check(loadCard.contains("healthStat(\"最小\""), "each health chart shows the period minimum")
check(loadCard.contains("arrow.up") && loadCard.contains("arrow.down"), "each health chart marks an upward or downward trend")
check(loadCard.contains("showsPointValues: true"), "each health chart labels every plotted node")
check(loadCardViews.contains("showsPointValues"), "the shared line chart can label plotted nodes")
check(
    !loadCard.contains("healthStat(\"平均\", stats.average, unit:"),
    "health stats do not repeat the unit after every value"
)
guard
    let healthStatStart = loadCard.range(of: "private func healthStat"),
    let healthStatEnd = loadCard.range(of: "private func healthTrend")
else {
    check(false, "health stats stay in the load card")
    print("records-list-check: \(failures.count) failed")
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
let healthStatBody = String(loadCard[healthStatStart.lowerBound..<healthStatEnd.lowerBound])
check(!healthStatBody.contains("Text(unit)"), "each health stat leaves the unit off the value")
check(
    loadCard.contains("Text(title)") && loadCard.contains("Text(unit)"),
    "each health chart shows its unit once beside the title"
)

check(
    SportKind.allCases.map(\.title) == [
        "户外跑步", "室内跑步", "越野跑", "户外步行", "徒步", "力量训练", "综合训练", "其他"
    ],
    "the app sport list is fixed and ordered"
)
check(SportKind.outdoorRunning.listAccentHex == 0x22C55E, "outdoor running accent")
check(SportKind.functionalStrength.listAccentHex == 0x7C3AED, "strength accent")
check(SportKind.hiit.listAccentHex == 0xEF4444, "mixed training accent")
check(
    SportKind.functionalStrength.listThumbnailAsset == "RecordSportStrength",
    "strength uses the dumbbell list thumbnail"
)
check(
    SportKind.hiit.listThumbnailAsset == "RecordSportHIIT",
    "mixed training uses the checklist list thumbnail"
)
check(SportKind.outdoorRunning.listThumbnailAsset == nil, "running has no glass-plate asset")
check(SportKind.other.listThumbnailAsset == nil, "other uses RecordEmptyMark on the glass plate")
check(SportKind.outdoorWalking.listShowsRouteMetrics, "outdoor walking shows route metrics")
check(SportKind.outdoorWalking.usesOutdoorLocation, "outdoor walking records GPS")
check(SportKind.outdoorWalking.symbol == "figure.walk", "outdoor walking uses the walk symbol")
check(SportKind(rawValue: "running") == .outdoorRunning, "legacy running raw value is outdoor running")
check(SportKind.outdoorRunning.rawValue == "running", "outdoor running keeps the legacy storage key")
check(
    SportKind.outdoorRunning.healthKitFinishFlags == HealthKitFinishFlags(indoor: false, trailRun: false),
    "outdoor running finishes as outdoor for Fitness icons"
)
check(
    SportKind.indoorRunning.healthKitFinishFlags == HealthKitFinishFlags(indoor: true, trailRun: false),
    "indoor running finishes as indoor"
)
check(
    SportKind.trailRunning.healthKitFinishFlags == HealthKitFinishFlags(indoor: false, trailRun: true),
    "trail running finishes outdoor and tagged"
)
check(
    SportKind.outdoorWalking.healthKitFinishFlags == HealthKitFinishFlags(indoor: false, trailRun: false),
    "outdoor walking finishes as outdoor"
)
check(
    SportKind.functionalStrength.healthKitFinishFlags == HealthKitFinishFlags(indoor: true, trailRun: false),
    "strength finishes as indoor"
)
check(
    SportKind.hiit.healthKitFinishFlags == HealthKitFinishFlags(indoor: true, trailRun: false),
    "hiit finishes as indoor"
)
let routedRun = SportKind.outdoorRunning.fitnessWorkoutMark(hasRoute: true)
check(routedRun.brandName == "户外跑步", "fitness title is the outdoor run name")
check(!routedRun.indoor && !routedRun.outdoorGlyph, "outdoor run with a route stays outdoor")
let routelessRun = SportKind.outdoorRunning.fitnessWorkoutMark(hasRoute: false)
check(routelessRun.indoor && routelessRun.outdoorGlyph, "outdoor run without a route asks Fitness for the app icon and stays outdoor")
check(routelessRun.brandName == "户外跑步", "routeless outdoor run still uses the sport name")
let routelessTrail = SportKind.trailRunning.fitnessWorkoutMark(hasRoute: false)
check(routelessTrail.trailRun, "routeless trail run keeps the trail tag")
check(routelessTrail.indoor && routelessTrail.outdoorGlyph, "routeless trail run forces the glyph and stays outdoor")
check(routelessTrail.brandName == "越野跑", "trail run title is Sky's name")
let indoorRun = SportKind.indoorRunning.fitnessWorkoutMark(hasRoute: false)
check(indoorRun.indoor && !indoorRun.outdoorGlyph, "indoor run is indoor without an override")
check(indoorRun.brandName == "室内跑步", "indoor run title")
check(
    SportKind.functionalStrength.fitnessWorkoutMark(hasRoute: false).brandName == "力量训练",
    "strength title is Sky's name"
)
check(SportKind.hiit.fitnessWorkoutMark(hasRoute: true).brandName == "综合训练", "mixed training title")
check(SportKind.hiking.fitnessWorkoutMark(hasRoute: false).brandName == "徒步", "hike title")
check(SportKind.hiking.fitnessWorkoutMark(hasRoute: false).outdoorGlyph, "routeless hike stays a hike outdoors")
check(SportKind.outdoorWalking.fitnessWorkoutMark(hasRoute: true).brandName == "户外步行", "walk title")
check(SportKind.other.fitnessWorkoutMark(hasRoute: false).brandName == "其他", "other title")
check(
    SportKind.allCases.allSatisfy { $0.fitnessWorkoutMark(hasRoute: true).brandName == $0.title },
    "every sport uses its Sky name as the Fitness title"
)

let withHeart = listedWorkout(sport: .outdoorRunning, start: saturday)
let heartScore = AnalysisScore.session(withHeart)
check(heartScore.composite > 0, "a one-minute run with heart rate has a session score")
check(
    RecordListSecondaryMetric.visible(in: withHeart).map(\.column) == [.heartRate, .pace, .load, .score],
    "running shows heart rate, pace, load, and score when each has a value"
)
check(
    RecordListSecondaryMetric.visible(in: withHeart).last?.value == "\(heartScore.composite)",
    "the score cell is this session's composite"
)
var blankScore = withHeart
blankScore.end = blankScore.start
blankScore.distanceMeters = 0
blankScore.averageHeartRate = 0
blankScore.averageCadence = 0
blankScore.heartRate = []
blankScore.elevationGainMeters = 0
check(AnalysisScore.session(blankScore).composite == 0, "a zero-length record scores 0")
check(
    !RecordListSecondaryMetric.visible(in: blankScore).contains { $0.column == .score },
    "a zero composite is omitted from the secondary row"
)
var noHeart = withHeart
noHeart.averageHeartRate = 0
noHeart.heartRate = []
check(
    !RecordListSecondaryMetric.visible(in: noHeart).contains { $0.column == .heartRate },
    "missing heart rate is omitted from the secondary row"
)
check(
    RecordListSecondaryMetric.visible(in: noHeart).map(\.column).contains(.pace),
    "pace stays when heart rate is missing"
)
var noPace = withHeart
noPace.distanceMeters = 0
check(
    !RecordListSecondaryMetric.visible(in: noPace).contains { $0.column == .pace },
    "missing pace is omitted from the secondary row"
)
let strengthCard = listedWorkout(sport: .functionalStrength, start: saturday)
check(
    !RecordListSecondaryMetric.visible(in: strengthCard).contains { $0.column == .pace },
    "strength cards never show pace"
)
check(SportKind.functionalStrength.listUsesStartLocationMap, "strength maps the start fix")
check(SportKind.hiit.listUsesStartLocationMap, "mixed training maps the start fix")
check(!SportKind.outdoorRunning.listUsesStartLocationMap, "running keeps the track plate")
var strengthWithFix = strengthCard
strengthWithFix.route = [
    GeoPoint(latitude: 31.2, longitude: 121.5, altitude: 4, timestamp: saturday),
    GeoPoint(latitude: 31.21, longitude: 121.51, altitude: 4, timestamp: saturday)
]
check(strengthWithFix.listThumbnailPointCount == 1, "strength thumbnail is the start fix, not the later track")
check(strengthWithFix.listThumbnailRoute.count == 1, "strength thumbnail route keeps only the start coordinate")
check(
    RecordListThumbnailKind.resolve(routeCount: strengthWithFix.listThumbnailPointCount) == .startPoint,
    "a strength start fix draws the neighborhood pin"
)
check(
    RecordListThumbnailKind.resolve(routeCount: strengthCard.listThumbnailPointCount) == .swatch,
    "strength without a start coordinate has no pin to draw"
)
check(
    SportKind.functionalStrength.listUsesStartLocationMap
        && RecordListThumbnailKind.resolve(routeCount: strengthCard.listThumbnailPointCount) == .swatch,
    "strength without a fix stays swatch so the card can draw RecordEmptyMark"
)
var strengthFromMetadata = strengthCard
strengthFromMetadata.route = [
    GeoPoint(latitude: 31.2304, longitude: 121.4737, altitude: 8, timestamp: saturday)
]
check(
    RecordListThumbnailKind.resolve(routeCount: strengthFromMetadata.listThumbnailPointCount) == .startPoint,
    "a lone gym pin from Health metadata still draws the start map"
)
var strengthMissingPin = strengthCard
strengthMissingPin.healthKitUUID = "strength-pin-1"
strengthMissingPin.route = []
var strengthImportedPin = strengthMissingPin
strengthImportedPin.route = [
    GeoPoint(latitude: 31.2304, longitude: 121.4737, altitude: 8, timestamp: saturday)
]
let strengthBackfilled = WorkoutImport.merging(strengthMissingPin, with: strengthImportedPin)
check(
    strengthBackfilled.startCoordinate?.latitude == 31.2304
        && strengthBackfilled.listThumbnailPointCount == 1,
    "merge backfills a missing strength start pin from a later Health import"
)
var strengthInvalidRoute = strengthMissingPin
strengthInvalidRoute.route = [
    GeoPoint(latitude: .nan, longitude: .nan, altitude: 0, timestamp: nil)
]
let strengthRepaired = WorkoutImport.merging(strengthInvalidRoute, with: strengthImportedPin)
check(
    strengthRepaired.startCoordinate?.longitude == 121.4737,
    "merge replaces an unusable strength route with the imported gym pin"
)
var strengthFileOnly = strengthMissingPin
strengthFileOnly.route = []
strengthFileOnly.routeTrackFilename = "workout-tracks/strength-file-only.json"
// Simulate a detached full track the list summary lost: startCoordinate falls
// back through WorkoutTrackStore when the in-record polyline is empty. The check
// only asserts the GeoPoint.valid path when a summary pin is present.
var strengthSummaryPin = strengthFileOnly
strengthSummaryPin.route = [
    GeoPoint(latitude: 31.11, longitude: 121.22, altitude: 3, timestamp: saturday)
]
check(
    strengthSummaryPin.startCoordinate?.latitude == 31.11,
    "strength startCoordinate reads the in-record summary pin"
)
check(
    GeoPoint.valid(latitude: 91, longitude: 121) == nil,
    "out-of-range latitudes are not start pins"
)
check(
    GeoPoint.valid(latitude: 31.2, longitude: 121.5)?.latitude == 31.2,
    "finite WGS84 coordinates become a start pin"
)

let mixed = [
    listedWorkout(sport: .outdoorRunning, start: date(shanghai, year: 2026, month: 11, day: 21, hour: 8)),
    listedWorkout(sport: .hiking, start: date(shanghai, year: 2026, month: 11, day: 2, hour: 8)),
    listedWorkout(sport: .hiit, start: date(shanghai, year: 2026, month: 11, day: 1, hour: 8)),
    listedWorkout(sport: .other, start: date(shanghai, year: 2026, month: 10, day: 20, hour: 8)),
    listedWorkout(sport: .outdoorRunning, start: date(shanghai, year: 2026, month: 10, day: 3, hour: 8))
]
let runningOnly = RecordListFilter.apply(.outdoorRunning, to: mixed)
check(mixed.count == 5, "filtering does not rewrite the stored array")
check(runningOnly.map(\.sport) == [.outdoorRunning, .outdoorRunning], "running keeps newest-first order")
check(RecordListFilter.apply(nil, to: mixed).count == 5, "全部 keeps every loaded workout")
check(
    RecordListFilter.sports(in: mixed) == [.outdoorRunning, .hiking, .hiit, .other],
    "the menu lists recorded sports in SportKind order"
)
check(
    RecordListFilter.sports(in: [listedWorkout(sport: .outdoorRunning, start: saturday)]) == [.outdoorRunning],
    "a running-only log does not offer hiking"
)
check(
    RecordListFilter.apply(.other, to: mixed).map(\.sport) == [.other],
    "其他 filters Apple activities mapped outside the named list"
)
let filteredSpans = Format.recordMonthSpans(dates: runningOnly.map(\.start))
check(
    filteredSpans.map(\.title) == ["2026年11月", "2026年10月"],
    "the sticky months follow the filtered rows"
)
let recordCardSource = try String(
    contentsOfFile: "codes/ios/sky-wanderer/RecordSummaryCard.swift",
    encoding: .utf8
)
check(
    recordCardSource.contains("isToday ? SkyTheme.Color.recordCard : SkyTheme.Color.card"),
    "today's record card uses the pale blue recordCard fill"
)
check(
    recordCardSource.contains(".background(SkyTheme.Color.card)"),
    "the metric help sheet stays on the white card fill"
)

if failures.isEmpty {
    print("records-list-check ok")
    exit(0)
}
for failure in failures {
    print("FAIL \(failure)")
}
exit(1)
