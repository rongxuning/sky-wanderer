import Foundation

/// Shanghai gregorian calendar with Monday as the first weekday (表头周一).
enum AnalysisPeriodCalendar {
    static var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }
}

/// Builds a `periodAnchor` for drill-down: 总 → 年, 年 → 月.
/// Also pages the week/month calendar and jumps from the header year-month picker.
enum AnalysisPeriodAnchor {
    /// First day of `year` in Shanghai (year mode / year stats follow this year).
    static func year(
        _ year: Int,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: 1, day: 1))
            ?? Date()
    }

    /// First day of `year`/`month` in Shanghai (month mode / month stats follow this month).
    static func month(
        year: Int,
        month: Int,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 1))
            ?? Date()
    }

    /// Header picker. Keeps the source day-of-month when that day exists,
    /// otherwise the last day of the target month (Jan 31 → Feb 28/29).
    static func anchored(
        year: Int,
        month: Int,
        preservingDayFrom source: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date {
        let desiredDay = calendar.component(.day, from: source)
        let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? source
        let length = calendar.range(of: .day, in: .month, for: start)?.count ?? desiredDay
        let day = min(max(desiredDay, 1), length)
        return calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? start
    }

    /// Years the header picker offers: earliest workout through today, widened
    /// so a week or month already on screen stays reachable.
    static func selectableYears(
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> ClosedRange<Int> {
        let anchorYear = calendar.component(.year, from: anchor)
        let nowYear = calendar.component(.year, from: now)
        let earliestYear = earliestWorkout.map { calendar.component(.year, from: $0) } ?? nowYear
        let lower = min(anchorYear, earliestYear, nowYear)
        let upper = max(anchorYear, nowYear)
        return lower...upper
    }

    /// Adjacent week or month. `delta` +1 is later. Year and total do not page here.
    /// Header arrows use `page`, which also moves 年.
    static func shift(
        anchor: Date,
        window: StatsWindow,
        by delta: Int,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date? {
        guard delta != 0 else { return nil }
        switch window {
        case .week:
            return calendar.date(byAdding: .day, value: delta * 7, to: anchor)
        case .month:
            return calendar.date(byAdding: .month, value: delta, to: anchor)
        case .year, .all:
            return nil
        }
    }

    /// True when `date` falls inside the period shown for `window` and `anchor`.
    /// 总 runs from the earliest workout, or `anchor` when there is none, through the end of `now`.
    static func contains(
        window: StatsWindow,
        anchor: Date,
        date: Date,
        earliestWorkout: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Bool {
        switch window {
        case .week:
            let start = AnalysisCalendarLayout.startOfWeek(containing: anchor, calendar: calendar)
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            return date >= start && date < end
        case .month:
            return calendar.isDate(anchor, equalTo: date, toGranularity: .month)
        case .year:
            return calendar.isDate(anchor, equalTo: date, toGranularity: .year)
        case .all:
            let start = calendar.startOfDay(for: earliestWorkout ?? anchor)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return date >= start && date < end
        }
    }

    /// 今天 appears only when the visible period does not already contain today.
    /// 总 always runs through today, so the button stays hidden there.
    static func showsTodayButton(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Bool {
        if window == .all { return false }
        return !contains(
            window: window,
            anchor: anchor,
            date: now,
            earliestWorkout: earliestWorkout,
            now: now,
            calendar: calendar
        )
    }

    /// Header chevrons. Week / month match `shift`. Year moves one calendar year.
    /// 总 has no neighbor period.
    static func page(
        anchor: Date,
        window: StatsWindow,
        by delta: Int,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date? {
        guard delta != 0 else { return nil }
        switch window {
        case .week, .month:
            return shift(anchor: anchor, window: window, by: delta, calendar: calendar)
        case .year:
            return calendar.date(byAdding: .year, value: delta, to: anchor)
        case .all:
            return nil
        }
    }

    /// Horizontal calendar swipe. Finger left (`translationWidth` < 0) moves later.
    static func shift(
        anchor: Date,
        window: StatsWindow,
        translationWidth: Double,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date? {
        let threshold = 60.0
        if translationWidth <= -threshold {
            return shift(anchor: anchor, window: window, by: 1, calendar: calendar)
        }
        if translationWidth >= threshold {
            return shift(anchor: anchor, window: window, by: -1, calendar: calendar)
        }
        return nil
    }
}

/// Swipe / control paging across 周 → 月 → 年 → 总.
enum AnalysisPeriodPaging {
    /// `delta` +1 is next (周→月), −1 is previous. Returns nil at either end.
    static func shift(_ window: StatsWindow, by delta: Int) -> StatsWindow? {
        let all = StatsWindow.allCases
        guard let index = all.firstIndex(of: window) else { return nil }
        let next = index + delta
        guard all.indices.contains(next) else { return nil }
        return all[next]
    }

    /// Horizontal swipe: finger left (`translationWidth` < 0) → next period.
    static func shift(from window: StatsWindow, translationWidth: Double) -> StatsWindow? {
        let threshold = 60.0
        if translationWidth <= -threshold {
            return shift(window, by: 1)
        }
        if translationWidth >= threshold {
            return shift(window, by: -1)
        }
        return nil
    }
}

/// Top-leading date copy beside the period switcher.
enum AnalysisPeriodTitle {
    /// Week: `yyyy年M月d日 – d日` (same month) or expands the end when the week crosses months.
    /// Month: `yyyy年M月`. Year: `yyyy年`. Total: `yyyy年M月d日 – 至今` from the earliest workout.
    static func make(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> String {
        switch window {
        case .week:
            return weekTitle(anchor: anchor, calendar: calendar)
        case .month:
            return monthTitle(anchor: anchor, calendar: calendar)
        case .year:
            return yearTitle(anchor: anchor, calendar: calendar)
        case .all:
            return allTitle(earliestWorkout: earliestWorkout, now: now, calendar: calendar)
        }
    }

    private static func weekTitle(anchor: Date, calendar: Calendar) -> String {
        let days = AnalysisCalendarLayout.weekDates(anchor: anchor, calendar: calendar)
        guard let start = days.first, let end = days.last else { return "" }
        let startParts = calendar.dateComponents([.year, .month, .day], from: start)
        let endParts = calendar.dateComponents([.year, .month, .day], from: end)
        guard let sy = startParts.year, let sm = startParts.month, let sd = startParts.day,
              let ey = endParts.year, let em = endParts.month, let ed = endParts.day
        else { return "" }
        if sy == ey, sm == em {
            return "\(sy)年\(sm)月\(sd)日 – \(ed)日"
        }
        if sy == ey {
            return "\(sy)年\(sm)月\(sd)日 – \(em)月\(ed)日"
        }
        return "\(sy)年\(sm)月\(sd)日 – \(ey)年\(em)月\(ed)日"
    }

    private static func monthTitle(anchor: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: anchor)
        guard let year = parts.year, let month = parts.month else { return "" }
        return "\(year)年\(month)月"
    }

    private static func yearTitle(anchor: Date, calendar: Calendar) -> String {
        let year = calendar.component(.year, from: anchor)
        return "\(year)年"
    }

    private static func allTitle(earliestWorkout: Date?, now: Date, calendar: Calendar) -> String {
        guard let earliest = earliestWorkout else {
            let parts = calendar.dateComponents([.year, .month, .day], from: now)
            guard let y = parts.year, let m = parts.month, let d = parts.day else { return "至今" }
            return "\(y)年\(m)月\(d)日 – 至今"
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: earliest)
        guard let y = parts.year, let m = parts.month, let d = parts.day else { return "至今" }
        return "\(y)年\(m)月\(d)日 – 至今"
    }
}

struct AnalysisCalendarDay: Identifiable, Equatable {
    var date: Date
    var dayNumber: Int
    /// False for padding cells outside the selected month.
    var inPeriod: Bool
    var hasTraining: Bool

    var id: TimeInterval { date.timeIntervalSince1970 }
}

enum AnalysisCalendarLayout {
    static let weekdayTitles = ["一", "二", "三", "四", "五", "六", "日"]

    static func weekDates(anchor: Date, calendar: Calendar = AnalysisPeriodCalendar.shanghai) -> [Date] {
        let start = startOfWeek(containing: anchor, calendar: calendar)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    static func weekDays(
        anchor: Date,
        trainingDays: Set<DateComponents>,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> [AnalysisCalendarDay] {
        weekDates(anchor: anchor, calendar: calendar).map { date in
            let day = calendar.component(.day, from: date)
            return AnalysisCalendarDay(
                date: date,
                dayNumber: day,
                inPeriod: true,
                hasTraining: trainingDays.contains(dayKey(date, calendar: calendar))
            )
        }
    }

    /// Full month grid, Monday-aligned, including leading/trailing padding days.
    static func monthDays(
        anchor: Date,
        trainingDays: Set<DateComponents>,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> [AnalysisCalendarDay] {
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart)
        else { return [] }
        let gridStart = startOfWeek(containing: monthStart, calendar: calendar)
        let monthEnd = calendar.date(byAdding: .day, value: dayRange.count - 1, to: monthStart) ?? monthStart
        let gridEndWeek = startOfWeek(containing: monthEnd, calendar: calendar)
        let gridEnd = calendar.date(byAdding: .day, value: 6, to: gridEndWeek) ?? monthEnd
        var days: [AnalysisCalendarDay] = []
        var cursor = gridStart
        while cursor <= gridEnd {
            let inMonth = calendar.isDate(cursor, equalTo: monthStart, toGranularity: .month)
            days.append(
                AnalysisCalendarDay(
                    date: cursor,
                    dayNumber: calendar.component(.day, from: cursor),
                    inPeriod: inMonth,
                    hasTraining: inMonth && trainingDays.contains(dayKey(cursor, calendar: calendar))
                )
            )
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return days
    }

    /// Twelve months. `trainingMonths` should already be filtered to `anchor`'s year.
    static func yearMonths(
        anchor: Date,
        trainingMonths: Set<Int>,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> [(month: Int, hasTraining: Bool)] {
        // `anchor` / `calendar` document the year scope at the call site.
        _ = (anchor, calendar)
        return (1...12).map { month in
            (month: month, hasTraining: trainingMonths.contains(month))
        }
    }

    static func trainingDayKeys(
        workouts: [WorkoutRecord],
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Set<DateComponents> {
        Set(workouts.map { dayKey($0.start, calendar: calendar) })
    }

    static func trainingMonths(
        workouts: [WorkoutRecord],
        year: Int,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Set<Int> {
        var months = Set<Int>()
        for workout in workouts {
            let parts = calendar.dateComponents([.year, .month], from: workout.start)
            if parts.year == year, let month = parts.month {
                months.insert(month)
            }
        }
        return months
    }

    static func startOfWeek(containing date: Date, calendar: Calendar) -> Date {
        let weekday = calendar.component(.weekday, from: date)
        // Gregorian: Sunday = 1 … Saturday = 7. firstWeekday = 2 (Monday).
        let daysFromMonday = (weekday + 5) % 7
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: start) ?? start
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }
}

struct AnalysisYearSummary: Identifiable, Equatable {
    var year: Int
    var distanceMeters: Double
    var durationSeconds: TimeInterval
    var energyKilocalories: Double

    var id: Int { year }
}

enum AnalysisYearSummaries {
    /// Newest year first (本年度 leftmost in the horizontal year-card row).
    /// One card per calendar year that has at least one workout; older years
    /// follow to the right.
    static func make(
        workouts: [WorkoutRecord],
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> [AnalysisYearSummary] {
        var buckets: [Int: (distance: Double, duration: TimeInterval, energy: Double)] = [:]
        for workout in workouts {
            let year = calendar.component(.year, from: workout.start)
            var bucket = buckets[year] ?? (0, 0, 0)
            bucket.distance += workout.distanceMeters
            bucket.duration += workout.trainingDuration
            bucket.energy += workout.energyKilocalories
            buckets[year] = bucket
        }
        return buckets.keys.sorted(by: >).map { year in
            let bucket = buckets[year]!
            return AnalysisYearSummary(
                year: year,
                distanceMeters: bucket.distance,
                durationSeconds: bucket.duration,
                energyKilocalories: bucket.energy
            )
        }
    }
}
