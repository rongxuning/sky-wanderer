import Charts
import SwiftUI
import UIKit

/// Map-first live page. Collapsed sheet shows time, distance, pace.
/// Pull up for heart rate, cadence, pace, altitude, and climb with charts.
struct WatchLiveSessionPage: View {
    var sportTitle: String
    var elapsed: TimeInterval
    /// Watch-started clock. Nil when the phone snapshot already carries elapsed.
    var localClockStart: Date? = nil
    var distanceMeters: Double
    var paceSecPerKm: Double
    var heartRate: Double
    var cadence: Double
    var altitudeMeters: Double
    var paused: Bool
    var status: String? = nil
    var route: [GeoPoint]
    var kilometers: [KilometerMarker]
    var showsUser: Bool
    var userFix: GeoPoint?
    var courseDegrees: Double? = nil
    var accuracyMeters: Double? = nil
    var userName: String = ""
    var userAvatar: UIImage? = nil
    var onEnd: (() -> Void)? = nil

    @ObservedObject private var history = WatchLiveHistory.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let shownElapsed = displayedElapsed(at: context.date)
            ZStack(alignment: .bottom) {
                WatchLiveMapPage(
                    route: route,
                    kilometers: kilometers,
                    showsUser: showsUser,
                    userFix: userFix,
                    courseDegrees: courseDegrees,
                    accuracyMeters: accuracyMeters,
                    userName: userName,
                    userAvatar: userAvatar
                )
                sheet(elapsed: shownElapsed)
            }
            .background(WatchRecordChrome.canvas.ignoresSafeArea())
            .onAppear { noteSample(elapsed: shownElapsed) }
            .onChange(of: shownElapsed) { _, next in noteSample(elapsed: next) }
        }
    }

    private func displayedElapsed(at date: Date) -> TimeInterval {
        guard let localClockStart else { return elapsed }
        return max(elapsed, date.timeIntervalSince(localClockStart))
    }

    private func sheet(elapsed: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 28, height: 3)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .contentShape(Rectangle())
                .onTapGesture { history.expanded.toggle() }
                .gesture(sheetDrag)
            header
            heroes(elapsed: elapsed)
                .contentShape(Rectangle())
                .onTapGesture { history.expanded.toggle() }
                .gesture(sheetDrag)
            if history.expanded {
                ScrollView {
                    VStack(spacing: 6) {
                        chartCard(
                            title: "心率",
                            value: Format.integer(heartRate),
                            color: WatchRecordChrome.solar,
                            points: history.samples.map(\.heartRate),
                            emphasized: true
                        )
                        chartCard(
                            title: "步频",
                            value: Format.integer(cadence),
                            color: WatchRecordChrome.accent,
                            points: history.samples.map(\.cadence),
                            emphasized: false
                        )
                        chartCard(
                            title: "配速",
                            value: Format.pace(paceSecPerKm),
                            color: WatchRecordChrome.accent,
                            points: history.samples.map(\.paceSecPerKm),
                            emphasized: false
                        )
                        chartCard(
                            title: "海拔 / 爬升",
                            value: "\(altitudeText) · \(climbText)",
                            color: Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255),
                            points: history.samples.map(\.altitudeMeters),
                            emphasized: false,
                            plotMissingAltitude: true
                        )
                    }
                    .padding(.bottom, 8)
                }
            } else {
                Text(collapsedLine)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { history.expanded.toggle() }
                    .gesture(sheetDrag)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: history.expanded ? .infinity : nil, alignment: .top)
        .background(WatchRecordChrome.canvas)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(sportTitle)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
                .lineLimit(1)
            if paused {
                Text("暂停")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.solar)
            }
            if let status, !status.isEmpty {
                Text(status)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let onEnd {
                Button(action: onEnd) {
                    Text("结束")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.omniCoral, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func heroes(elapsed: TimeInterval) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            hero(Format.clock(elapsed), caption: "时间")
            hero(Format.kilometers(distanceMeters), caption: "公里")
            hero(Format.pace(paceSecPerKm), caption: "配速")
        }
    }

    private var collapsedLine: String {
        "心率 \(Format.integer(heartRate)) · 步频 \(Format.integer(cadence)) · 海拔 \(altitudeText)"
    }

    private var altitudeText: String {
        guard altitudeMeters.isFinite, abs(altitudeMeters) > 0.05 else { return "—" }
        return String(Int(altitudeMeters.rounded()))
    }

    private var climbText: String {
        let climb = history.displayedClimbMeters
        guard climb > 0.5 else { return "—" }
        return String(Int(climb.rounded()))
    }

    private var sheetDrag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onEnded { value in
                if value.translation.height < -20 {
                    history.expanded = true
                } else if value.translation.height > 20 {
                    history.expanded = false
                }
            }
    }

    private func hero(_ value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WatchRecordChrome.ink)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(caption)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chartCard(
        title: String,
        value: String,
        color: Color,
        points: [Double],
        emphasized: Bool,
        skipNonPositive: Bool = true,
        plotMissingAltitude: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color == WatchRecordChrome.solar ? color : WatchRecordChrome.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            WatchLiveSparkline(
                values: points,
                color: color,
                skipNonPositive: skipNonPositive,
                plotMissingAltitude: plotMissingAltitude
            )
                .frame(height: 22)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(emphasized ? WatchRecordChrome.accent : WatchRecordChrome.cardBorder, lineWidth: emphasized ? 1.5 : 1)
        )
    }

    private func noteSample(elapsed: TimeInterval) {
        history.note(
            WatchLiveSample(
                elapsed: elapsed,
                heartRate: heartRate,
                cadence: cadence,
                paceSecPerKm: paceSecPerKm,
                altitudeMeters: altitudeMeters
            )
        )
    }
}

/// Shared across the watch-started page and the phone live cover, so a handoff keeps charts and climb.
@MainActor
final class WatchLiveHistory: ObservableObject {
    static let shared = WatchLiveHistory()

    @Published private(set) var samples: [WatchLiveSample] = []
    @Published var expanded = false

    /// Climb from seconds that have already closed. The open second is added only for display.
    private var committedClimbMeters: Double = 0
    private var climbAnchor: Double?

    /// Closed-second climb plus the current retained altitude, so a spike that is later replaced does not stick.
    var displayedClimbMeters: Double {
        previewClimb(samples.last?.altitudeMeters ?? 0).gain
    }

    func reset() {
        samples = []
        committedClimbMeters = 0
        expanded = false
        climbAnchor = nil
    }

    func note(_ next: WatchLiveSample) {
        // Bucket by whole seconds. Replacing on every subsecond update would
        // keep moving the last timestamp forward and never append a new point.
        let bucket = floor(next.elapsed)
        if let last = samples.last, floor(last.elapsed) == bucket {
            samples[samples.count - 1] = next
            return
        }
        if let last = samples.last {
            commitClimb(last.altitudeMeters)
        }
        samples.append(next)
        if samples.count > 240 {
            samples.removeFirst(samples.count - 240)
        }
    }

    /// Climb stays cumulative after the chart buffer drops older samples.
    private func commitClimb(_ altitude: Double) {
        let next = previewClimb(altitude)
        committedClimbMeters = next.gain
        climbAnchor = next.anchor
    }

    private func previewClimb(_ altitude: Double) -> (gain: Double, anchor: Double?) {
        guard altitude.isFinite, abs(altitude) > 0.05 else {
            return (committedClimbMeters, climbAnchor)
        }
        guard let previous = climbAnchor else {
            return (committedClimbMeters, altitude)
        }
        let delta = altitude - previous
        if delta >= 1 {
            return (committedClimbMeters + delta, altitude)
        }
        if delta <= -1 {
            return (committedClimbMeters, altitude)
        }
        return (committedClimbMeters, climbAnchor)
    }
}

struct WatchLiveSample: Equatable {
    var elapsed: TimeInterval
    var heartRate: Double
    var cadence: Double
    var paceSecPerKm: Double
    var altitudeMeters: Double
}

private struct WatchLiveSparkline: View {
    var values: [Double]
    var color: Color
    var skipNonPositive: Bool = true
    /// Live altitude is stored as 0 when there is no reading. Near-zero is missing, not a drop to sea level.
    var plotMissingAltitude: Bool = false

    private var plot: [(offset: Int, value: Double)] {
        let usable = values.enumerated().compactMap { index, value -> (Int, Double)? in
            guard value.isFinite else { return nil }
            if plotMissingAltitude {
                guard abs(value) > 0.05 else { return nil }
            } else if skipNonPositive, value <= 0 {
                return nil
            }
            return (index, value)
        }
        guard usable.count >= 2 else { return [] }
        if usable.count <= 40 { return usable.map { (offset: $0.0, value: $0.1) } }
        let last = usable.count - 1
        return (0..<40).map { slot in
            let index = Int((Double(slot) * Double(last) / 39).rounded())
            return (offset: slot, value: usable[index].1)
        }
    }

    var body: some View {
        if plot.count >= 2 {
            Chart(plot, id: \.offset) { point in
                LineMark(
                    x: .value("t", point.offset),
                    y: .value("v", point.value)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: yDomain)
        } else {
            Color.clear
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = plot.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.18, 1)
        return (low - pad)...(high + pad)
    }
}

struct WatchLiveMapPage: View {
    var route: [GeoPoint]
    var kilometers: [KilometerMarker]
    var showsUser: Bool
    var userFix: GeoPoint?
    var courseDegrees: Double? = nil
    var accuracyMeters: Double? = nil
    var userName: String = ""
    var userAvatar: UIImage? = nil

    var body: some View {
        RouteMap(
            route: route,
            kilometers: kilometers,
            showsUser: showsUser,
            userCoordinate: userFix?.coordinate,
            liveUserMarker: true,
            userCourseDegrees: courseDegrees,
            userAccuracyMeters: accuracyMeters,
            userName: userName,
            userAvatar: userAvatar,
            cornerRadius: 0,
            routeColor: WatchRecordChrome.accent,
            routeLineWidth: 3,
            hidesMapControls: true,
            // Fit once, then let the crown / finger pan and zoom freely.
            refitsOnChange: false,
            suspendRefitAfterGesture: true
        )
        .ignoresSafeArea()
    }
}

struct WatchPhoneLiveView: View {
    @ObservedObject var mirror: WatchCompanionMirror

    var body: some View {
        let snap = mirror.snapshot
        WatchLiveSessionPage(
            sportTitle: snap.sport.title,
            elapsed: snap.elapsed,
            distanceMeters: snap.distanceMeters,
            paceSecPerKm: snap.paceSecPerKm,
            heartRate: snap.heartRate,
            cadence: snap.cadence,
            altitudeMeters: snap.altitudeMeters,
            paused: snap.paused,
            status: "手机同步",
            route: snap.routePoints,
            kilometers: snap.kilometerMarks,
            showsUser: snap.userFix != nil,
            userFix: snap.userFix,
            courseDegrees: snap.courseDegrees,
            accuracyMeters: snap.accuracyMeters,
            userName: mirror.userName,
            userAvatar: mirror.userAvatar,
            onEnd: {
                Task {
                    await WatchMirroredWorkout.shared.finishFromWatch()
                }
            }
        )
    }
}
