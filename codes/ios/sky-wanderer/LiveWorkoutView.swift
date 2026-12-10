import Charts
import SwiftUI
import UIKit

struct LiveWorkoutView: View {
    @EnvironmentObject private var app: PhoneAppState
    @EnvironmentObject private var draft: WorkoutDraft
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: LiveSession?
    /// Bumps so `LiveBody` scrolls to the map top before the end sheet appears.
    @State private var scrollToTopTick = 0
    @State private var showEndReview = false
    @State private var completing = false
    @State private var started = false
    /// Pop the live screen only after the end sheet has left, so UIKit is not
    /// asked to dismiss a sheet whose host was just destroyed.
    @State private var popWhenEndSheetDismisses = false

    var body: some View {
        ZStack {
            SkyTheme.Color.grouped
            if let session {
                LiveBody(
                    session: session,
                    scrollToTopTick: scrollToTopTick,
                    reviewing: showEndReview || completing,
                    onRequestEnd: beginEndReview
                )
            }
        }
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .background(LivePopLock())
        .task {
            guard !started else { return }
            guard !app.isClosingHealthSession else {
                app.banner = "上一趟还在写入健康，请稍等再开始"
                return
            }
            started = true
            let live = app.session(for: draft.sport, route: draft.plannedRoute(saved: app.savedRoutes, workouts: app.workouts).points, teammates: draft.members)
            live.liveActivity = WorkoutLiveActivityCenter.shared
            live.watchMirror = WatchLink.shared
            WatchLink.shared.prepareLiveAvatar(image: app.accountAvatar, name: app.account?.name ?? "")
            session = live
            await live.start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session?.catchUp() }
        }
        .sheet(isPresented: $showEndReview, onDismiss: {
            guard popWhenEndSheetDismisses else { return }
            popWhenEndSheetDismisses = false
            app.noteFinished()
        }) {
            endReviewSheet
        }
    }

    @ViewBuilder
    private var endReviewSheet: some View {
        if let session {
            EndWorkoutSheet(
                sportTitle: session.sport.title,
                duration: session.elapsed,
                distanceMeters: session.distanceMeters,
                averagePaceSecPerKm: averagePaceSecPerKm(session),
                averageHeartRate: TrainingSeriesMath.displayAverage(stored: 0, points: session.heartSeries),
                averageCadence: TrainingSeriesMath.displayAverage(stored: 0, points: session.cadenceSeries),
                elevationGainMeters: session.elevationGainMeters,
                canKeepRoute: session.route.count >= 2,
                isSaving: completing,
                onReturn: returnToTraining,
                onComplete: { keepRoute in
                    guard !completing else { return }
                    completing = true
                    completeWorkout(keepRoute: keepRoute)
                }
            )
            .interactiveDismissDisabled(true)
        }
    }

    /// Pause first (sheet time is paused time), scroll to the map top, then open the half sheet.
    private func beginEndReview() {
        guard let session, session.phase == .running, !showEndReview, !completing, !session.reviewHold else { return }
        session.holdForReview()
        scrollToTopTick += 1
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard session.phase == .running else { return }
            showEndReview = true
        }
    }

    private func returnToTraining() {
        session?.releaseReviewHold()
        showEndReview = false
    }

    private func completeWorkout(keepRoute: Bool) {
        guard let session else {
            completing = false
            return
        }
        // Local row first. Health finish, twin fold, and the full import used to
        // keep this sheet on「保存中」— a mirrored watch alone can wait 12s + 8s.
        let record = session.stopLocal()
        var saved = record
        saved.plannedRouteID = TrainingRouteDraft.libraryRouteID(
            routeID: draft.routeID,
            saved: app.savedRoutes
        )
        app.addWorkout(saved)
        if keepRoute {
            app.saveWorkoutTrackAsRoute(saved)
        }
        app.markPendingHealthWrite(workoutID: saved.id)
        let finishing = session
        let workoutID = saved.id
        // Hold the HealthKit session before the live view goes away, so GO cannot
        // open a second workout while a mirrored finish is still waiting on the watch.
        app.reconcileHealthWrite(session: finishing, workoutID: workoutID)
        popWhenEndSheetDismisses = true
        showEndReview = false
    }

    private func averagePaceSecPerKm(_ session: LiveSession) -> Double {
        guard session.distanceMeters > 1, session.elapsed > 0 else { return 0 }
        return session.elapsed / (session.distanceMeters / 1000)
    }
}

private enum LiveScrollID {
    static let top = "live-top"
}

private struct LiveBody: View {
    @ObservedObject var session: LiveSession
    var scrollToTopTick: Int
    var reviewing: Bool
    var onRequestEnd: () -> Void
    @EnvironmentObject private var app: PhoneAppState
    @State private var stripHeight: CGFloat = PlannedRouteStrip.occupiedHeight
    @State private var summaryHeight: CGFloat = 0
    @State private var leftToolsExpanded = true
    /// Live training keeps the blue dot in the middle of the map above the sheet.
    @State private var followUser = true
    @State private var userMovedCamera = false
    @State private var locateToken = 0
    @ObservedObject private var basemap = SkyBasemapCenter.shared

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.height
            let safeBottom = geo.safeAreaInsets.bottom
            let hasPlan = session.plannedRoute.count >= 2
            let plate = summaryHeight > 1 ? summaryHeight : LiveSheetMetrics.summaryFallback
            // Map fills the first screen; the dark plate sits flush on the bottom
            // (same seating as workout / route detail — no float gap under the card).
            let mapBody = max(LiveSheetMetrics.mapFloor, total - plate)
            let firstScreen = mapBody + plate
            let strip = hasPlan ? stripHeight : 0
            // Preference height is after `-Radius.sheet` padding; add the radius so
            // credits / obscured band clear the drawn card top.
            let covered = plate + SkyTheme.Radius.sheet + strip
            let fraction = min(0.72, Double(covered / max(firstScreen, 1)))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ZStack(alignment: .bottom) {
                            SkyTrackMap(
                                route: session.route,
                                planned: session.plannedRoute,
                                teammates: session.teammates,
                                kilometers: session.kilometerMarks,
                                showsUser: !session.simulating,
                                userCoordinate: session.userFix?.coordinate,
                                userAccuracyMeters: session.accuracyMeters,
                                liveUserMarker: true,
                                userCourseDegrees: session.courseDegrees,
                                userName: app.account?.name ?? "",
                                userAvatar: app.accountAvatar,
                                basemapMode: basemap.mode,
                                bottomInset: 8,
                                obscuredBottomFraction: fraction,
                                creditBottomInset: covered,
                                refitsOnChange: !followUser && !userMovedCamera,
                                suspendRefitAfterGesture: true,
                                followsUser: followUser,
                                locateToken: locateToken,
                                onUserCameraChange: {
                                    followUser = false
                                    userMovedCamera = true
                                    // Same as finger-scroll: tuck the left tools into the rail
                                    // so a map pan is not covered by the pause / stop column.
                                    if leftToolsExpanded {
                                        withAnimation(.easeInOut(duration: 0.22)) {
                                            leftToolsExpanded = false
                                        }
                                    }
                                }
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            VStack(spacing: 0) {
                                Color.clear
                                    .frame(height: mapBody)
                                    .allowsHitTesting(false)
                                LiveSummarySheet(session: session)
                                    .padding(.top, -SkyTheme.Radius.sheet)
                                    .background {
                                        GeometryReader { proxy in
                                            Color.clear.preference(key: LiveSummaryHeightKey.self, value: proxy.size.height)
                                        }
                                    }
                            }
                            if hasPlan {
                                PlannedRouteStrip(session: session)
                                    .background {
                                        GeometryReader { proxy in
                                            Color.clear.preference(key: PlannedStripHeightKey.self, value: proxy.size.height)
                                        }
                                    }
                                    // Sit just above the drawn card top (layout plate +
                                    // sheet overlap).
                                    .padding(.bottom, plate + SkyTheme.Radius.sheet)
                            }
                        }
                        .frame(height: firstScreen)
                        .frame(maxWidth: .infinity)
                        .id(LiveScrollID.top)

                        LiveDetailModules(session: session, safeBottom: safeBottom)
                    }
                }
                .scrollIndicators(.hidden)
                .skyCollapseLeftTools(expanded: $leftToolsExpanded)
                .overlay {
                    // Tip → physical bottom = bottomPad, no safe-area inset.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        DetailScrollHintChevron()
                            .padding(.bottom, DetailScrollHintChevron.bottomPad)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .allowsHitTesting(false)
                }
                .onChange(of: scrollToTopTick) { _, tick in
                    guard tick > 0 else { return }
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(LiveScrollID.top, anchor: .top)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                mapToolColumn(in: geo)
                    .disabled(reviewing)
            }
            .onPreferenceChange(PlannedStripHeightKey.self) { height in
                guard height > 1, height < 360, abs(height - stripHeight) > 0.5 else { return }
                stripHeight = height
            }
            .onPreferenceChange(LiveSummaryHeightKey.self) { height in
                guard height > 1, abs(height - summaryHeight) > 0.5 else { return }
                summaryHeight = height
            }
            .onAppear {
                leftToolsExpanded = true
            }
        }
        .ignoresSafeArea()
        .background(SkyTheme.Color.grouped)
    }

    private func mapToolColumn(in geo: GeometryProxy) -> some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let gap = CGFloat(StartMapChrome.toolGap)
        let count = 3
        let columnHeight = CGFloat(count) * diameter + CGFloat(max(0, count - 1)) * gap
        let plate = summaryHeight > 1 ? summaryHeight : LiveSheetMetrics.summaryFallback
        // Clear the drawn card top (layout plate + sheet overlap).
        let cardTop = geo.size.height - plate - SkyTheme.Radius.sheet
        let idealTop = CGFloat(StartMapChrome.toolColumnOriginY(screenHeight: ChromeLength(geo.size.height)))
        // Keep at least `related` (8pt) between the tool column and the summary card.
        let top = min(idealTop, max(0, cardTop - columnHeight - SkyTheme.Spacing.related))
        let midY = top + columnHeight / 2
        return SkyCollapsibleLeftTools(
            expanded: leftToolsExpanded,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            VStack(spacing: gap) {
                locateButton
                pauseButton
                endButton
            }
        }
        .position(
            x: leftToolsExpanded
                ? CGFloat(StartMapChrome.toolLeading) + diameter / 2
                : CGFloat(StartMapChrome.collapsedRailCenterX),
            y: midY
        )
    }

    private var locateButton: some View {
        let following = followUser && !userMovedCamera
        return Button {
            userMovedCamera = false
            followUser = true
            locateToken += 1
            withAnimation(.easeInOut(duration: 0.22)) {
                leftToolsExpanded = true
            }
        } label: {
            Image(systemName: "location.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(following ? SkyTheme.Color.onPrimary : SkyTheme.Color.onStarryGray)
                .frame(width: CGFloat(StartMapChrome.toolDiameter), height: CGFloat(StartMapChrome.toolDiameter))
                .background(following ? SkyTheme.Color.primary : SkyTheme.Color.starryGray, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel("回到当前位置")
    }

    private var pauseButton: some View {
        Button {
            session.paused ? session.resume() : session.pause()
        } label: {
            Image(systemName: session.paused ? "play.fill" : "pause.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onStarryGray)
                .frame(width: CGFloat(StartMapChrome.toolDiameter), height: CGFloat(StartMapChrome.toolDiameter))
                .background(SkyTheme.Color.starryGray, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(session.paused ? "继续" : "暂停")
    }

    private var endButton: some View {
        Button(action: onRequestEnd) {
            Image(systemName: "stop.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onPrimary)
                .frame(width: CGFloat(StartMapChrome.toolDiameter), height: CGFloat(StartMapChrome.toolDiameter))
                .background(SkyTheme.Color.danger, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel("结束")
    }
}

/// Dark summary plate only — time, distance, live/avg grid.
/// Scroll hint is a fixed ScrollView overlay (matching 记录详情 / 返回).
private struct LiveSummarySheet: View {
    @ObservedObject var session: LiveSession

    var body: some View {
        sheetHeader
            .padding(.horizontal, SkyTheme.Spacing.screenInset)
            .padding(.bottom, LiveSheetMetrics.metricsBottomPad)
            .frame(maxWidth: .infinity, alignment: .center)
            .background {
                LiveSheetShape()
                    .fill(SkyTheme.Color.detailSummary)
                    .shadow(color: SkyTheme.Shadow.card.color.opacity(0.12), radius: 18, y: -6)
            }
    }

    private var sheetHeader: some View {
        VStack(spacing: LiveSheetMetrics.blockGap) {
            primaryMetrics
                .padding(.top, 12)
            HStack(spacing: 8) {
                Text(session.sensorSource.displayLabel)
                    .font(SkyTheme.Font.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.primary)
                    .accessibilityLabel("数据源 \(session.sensorSource.displayLabel)")
                if session.sensorSource == .watch, session.watchSyncStale {
                    Text("暂时无法同步")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                }
            }
            if !session.statusText.isEmpty {
                Text(session.statusText)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity)
            }
            Rectangle()
                .fill(Color.white.opacity(0.92))
                .frame(height: 1)
                .accessibilityHidden(true)
            metricsGrid
        }
    }

    /// Time + distance as one centered group (28pt title).
    private var primaryMetrics: some View {
        HStack(alignment: .bottom, spacing: 28) {
            Text(Format.hms(session.elapsed))
                .font(SkyTheme.Font.title)
                .monospacedDigit()
                .foregroundStyle(SkyTheme.Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityLabel("总时间 \(Format.hms(session.elapsed))")
            HStack(alignment: .bottom, spacing: 4) {
                Text(Format.kilometers(session.distanceMeters))
                    .font(SkyTheme.Font.title)
                    .monospacedDigit()
                    .foregroundStyle(SkyTheme.Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("公里")
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                    .padding(.bottom, 3)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("总距离 \(Format.kilometers(session.distanceMeters)) 公里")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    /// Header + 实时 / 平均 rows in a white-bordered grid.
    /// Equal-width HStack columns; every cell shares one outer frame so border
    /// overlays span the full row height (no floating mid-cell strokes).
    private var metricsGrid: some View {
        let livePace = Format.pace(session.paceSecPerKm)
        let liveHeart = Format.integer(session.heartRate)
        let liveCadence = Format.integer(session.cadence)
        let avgPace = Format.pace(averagePaceSecPerKm)
        let avgHeart = Format.integer(averageHeartRate)
        let avgCadence = Format.integer(averageCadence)
        let heartNote = heartUnavailable ? "无来源" : nil

        return VStack(spacing: 0) {
            metricsHeaderRow
            metricDataRow(
                kind: "实时",
                pace: livePace,
                heart: liveHeart,
                heartNote: heartNote,
                cadence: liveCadence,
                drawsBottom: true
            )
            metricDataRow(
                kind: "平均",
                pace: avgPace,
                heart: avgHeart,
                heartNote: nil,
                cadence: avgCadence,
                drawsBottom: false
            )
        }
        .overlay {
            Rectangle()
                .strokeBorder(LiveSheetMetrics.gridLine, lineWidth: 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var metricsHeaderRow: some View {
        // fixedSize: hug the header min height; do not expand into the measured plate.
        HStack(alignment: .center, spacing: 0) {
            metricsLabelCell("", drawsTrailing: true, drawsBottom: true, minHeight: LiveSheetMetrics.gridHeaderMinHeight)
            metricsLabelCell("配速", drawsTrailing: true, drawsBottom: true, minHeight: LiveSheetMetrics.gridHeaderMinHeight)
            metricsLabelCell("心率", drawsTrailing: true, drawsBottom: true, minHeight: LiveSheetMetrics.gridHeaderMinHeight)
            metricsLabelCell("步频", drawsTrailing: false, drawsBottom: true, minHeight: LiveSheetMetrics.gridHeaderMinHeight)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }

    private func metricDataRow(
        kind: String,
        pace: String,
        heart: String,
        heartNote: String?,
        cadence: String,
        drawsBottom: Bool
    ) -> some View {
        // Cells use maxHeight infinity only inside this hugged row so a taller
        // note (e.g. 无来源) equalizes borders without stretching the plate.
        HStack(alignment: .center, spacing: 0) {
            metricsLabelCell(
                kind,
                drawsTrailing: true,
                drawsBottom: drawsBottom,
                minHeight: LiveSheetMetrics.gridCellMinHeight
            )
            .accessibilityHidden(true)
            metricsValueCell(
                value: pace,
                note: nil,
                drawsTrailing: true,
                drawsBottom: drawsBottom,
                accessibilityLabel: "\(kind)配速 \(pace)"
            )
            metricsValueCell(
                value: heart,
                note: heartNote,
                drawsTrailing: true,
                drawsBottom: drawsBottom,
                accessibilityLabel: heartNote.map { "\(kind)心率 \($0)" } ?? "\(kind)心率 \(heart)"
            )
            metricsValueCell(
                value: cadence,
                note: nil,
                drawsTrailing: false,
                drawsBottom: drawsBottom,
                accessibilityLabel: "\(kind)步频 \(cadence)"
            )
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private func metricsLabelCell(
        _ title: String,
        drawsTrailing: Bool,
        drawsBottom: Bool,
        minHeight: CGFloat
    ) -> some View {
        Text(title)
            .font(SkyTheme.Font.caption)
            .fontWeight(.medium)
            .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if drawsTrailing { LiveSheetMetrics.gridEdge }
            }
            .overlay(alignment: .bottom) {
                if drawsBottom { LiveSheetMetrics.gridFloor }
            }
    }

    private func metricsValueCell(
        value: String,
        note: String?,
        drawsTrailing: Bool,
        drawsBottom: Bool,
        accessibilityLabel: String
    ) -> some View {
        LiveMetricValue(value: value, note: note)
            .frame(maxWidth: .infinity, minHeight: LiveSheetMetrics.gridCellMinHeight, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if drawsTrailing { LiveSheetMetrics.gridEdge }
            }
            .overlay(alignment: .bottom) {
                if drawsBottom { LiveSheetMetrics.gridFloor }
            }
            .accessibilityLabel(accessibilityLabel)
    }

    /// Same formula as `WorkoutRecord.averagePaceSecPerKm`: moving time ÷ kilometres.
    private var averagePaceSecPerKm: Double {
        guard session.distanceMeters > 1, session.elapsed > 0 else { return 0 }
        return session.elapsed / (session.distanceMeters / 1000)
    }

    private var averageHeartRate: Double {
        TrainingSeriesMath.displayAverage(stored: 0, points: session.heartSeries)
    }

    private var averageCadence: Double {
        TrainingSeriesMath.displayAverage(stored: 0, points: session.cadenceSeries)
    }

    /// Phone has no heart-rate sensor. Wait for the watch / strap / HealthKit probe
    /// before labeling the dash as 「无来源」.
    private var heartUnavailable: Bool {
        guard !session.simulating, session.heartRate <= 0 else { return false }
        if session.heartSource == .none { return true }
        return session.elapsed > 35
    }
}

/// Full-bleed white modules below the dark summary — same pattern as 记录详情.
private struct LiveDetailModules: View {
    @ObservedObject var session: LiveSession
    var safeBottom: CGFloat

    private var moduleGap: CGFloat { SkyTheme.Spacing.section / 2 }
    private var contentInset: CGFloat { SkyTheme.Spacing.cardPadding }

    var body: some View {
        VStack(spacing: moduleGap) {
            splitsCard
            paceCard
            heartCard
            cadenceCard
            if session.teammates.isEmpty {
                elevationCard
                    .liveModuleBottomBleed(safeBottom)
            } else {
                elevationCard
                Text(teammateNote)
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, contentInset)
                    .liveCard()
                    .liveModuleBottomBleed(safeBottom)
            }
        }
        .padding(.top, moduleGap)
        .frame(maxWidth: .infinity)
        .background(SkyTheme.Color.grouped)
    }

    private var displayedSplits: [KilometerSplit] {
        guard session.phase == .running else { return session.splits }
        return session.splits + [session.currentSplit]
    }

    private var teammateNote: String {
        let count = session.teammates.count
        let names = session.teammates.prefix(3).map(\.name).joined(separator: "、")
        if count > 3 {
            return "队友 \(names) 等 \(count) 人，本地模拟，位置在地图上"
        }
        return "队友 \(names)，本地模拟，位置在地图上"
    }

    private var heartUnavailable: Bool {
        guard !session.simulating, session.heartRate <= 0 else { return false }
        if session.heartSource == .none { return true }
        return session.elapsed > 35
    }

    private var splitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "分段信息", trailing: displayedSplits.isEmpty ? nil : "每公里")
            if displayedSplits.isEmpty {
                Text("分段还在采集")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, contentInset)
                    .padding(.vertical, SkyTheme.Spacing.related)
            } else {
                VStack(spacing: 0) {
                    splitRow(index: "公里", pace: "配速", heart: "心率", cadence: "步频", energy: "千卡", header: true, partial: false)
                    ForEach(displayedSplits) { split in
                        splitRow(
                            index: "\(split.index)",
                            pace: Format.pace(split.paceSecPerKm),
                            heart: Format.integer(split.heartRate),
                            cadence: Format.integer(split.cadence),
                            energy: energyText(split.energyKilocalories),
                            header: false,
                            partial: split.partial
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(splitLabel(split))
                    }
                }
            }
        }
        .liveCard()
    }

    /// Same row chrome as the record-detail split table. Columns stay the live set:
    /// kilometer, pace, heart rate, cadence, and active calories, plus 进行中.
    private func splitRow(
        index: String,
        pace: String,
        heart: String,
        cadence: String,
        energy: String,
        header: Bool,
        partial: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                splitText(index, header: header, pace: false)
                if partial {
                    Text("进行中")
                        .font(SkyTheme.Font.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .lineLimit(1)
                }
            }
            .frame(width: 56, alignment: .leading)
            splitText(pace, header: header, pace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            splitText(heart, header: header, pace: false)
                .frame(width: 48, alignment: .leading)
            splitText(cadence, header: header, pace: false)
                .frame(width: 48, alignment: .leading)
            splitText(energy, header: header, pace: false)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, contentInset)
        .frame(minHeight: 36)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func splitText(_ text: String, header: Bool, pace: Bool) -> some View {
        Text(text)
            .font(SkyTheme.Font.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(splitColor(header: header, pace: pace, text: text))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func splitColor(header: Bool, pace: Bool, text: String) -> Color {
        if header || text == "—" { return SkyTheme.Color.secondary }
        if pace { return SkyTheme.Color.primary }
        return SkyTheme.Color.ink
    }

    private func splitLabel(_ split: KilometerSplit) -> String {
        let state = split.partial ? "进行中" : "已完成"
        return "第 \(split.index) 公里，\(state)，配速 \(Format.pace(split.paceSecPerKm))，心率 \(Format.integer(split.heartRate))，步频 \(Format.integer(split.cadence))，活动消耗 \(energyText(split.energyKilocalories)) 千卡"
    }

    private var paceCard: some View {
        let realtime = session.paceSeries.filter { $0.value.isFinite && $0.value > 0 && $0.value < 3_600 }
        let averaged = session.averagePaceSeries.filter { $0.value.isFinite && $0.value > 0 && $0.value < 3_600 }
        let current = session.paceSecPerKm
        let average = averagePaceSecPerKm
        let elapsed = max(session.elapsed, 0)
        let realtimeLine = LivePaceZones.holdTail(realtime, to: elapsed)
        let averageLine = LivePaceZones.span(averaged, from: 0, to: elapsed, tail: average)
        let realtimePlot = LiveSeriesPlot.paced(realtimeLine)
        let averagePlot = LiveSeriesPlot.paced(averageLine)
        let zonePoints = LivePaceZones.merged(realtime: realtimeLine, average: averageLine)
        let showRealtime = realtimePlot.count >= 2
        let showAverage = averagePlot.count >= 2
        return VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "配速区间（分钟/公里）")
            Group {
                if showRealtime || showAverage {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 8) {
                            LiveMetricHeadline(
                                value: Format.pace(current),
                                label: "当前",
                                color: paceHeadlineColor(current)
                            )
                            LiveMetricHeadline(
                                value: Format.pace(average),
                                label: "平均",
                                color: paceHeadlineColor(average)
                            )
                        }
                        LiveTimeChart(
                            samples: showRealtime ? realtimePlot : [],
                            accent: SkyTheme.Color.Metric.pace,
                            average: showAverage ? averagePlot : [],
                            averageColor: SkyTheme.Color.chartTrack,
                            bands: LivePaceZones.bands,
                            invert: true,
                            yDomainOverride: WorkoutChartMath.paceScale(realtimeLine + averageLine).domain,
                            xDomainOverride: 0...max(elapsed, 1)
                        )
                        .frame(height: 168)
                        .accessibilityHidden(true)
                        LivePaceZoneList(points: zonePoints, coverSeconds: elapsed)
                    }
                } else {
                    Text("配速还在采集")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .liveCard()
    }

    /// Same formula as the summary grid and `WorkoutRecord.averagePaceSecPerKm`.
    private var averagePaceSecPerKm: Double {
        guard session.distanceMeters > 1, session.elapsed > 0 else { return 0 }
        return session.elapsed / (session.distanceMeters / 1000)
    }

    private func paceHeadlineColor(_ pace: Double) -> Color {
        let colors = SkyTheme.Color.Zone.Label.ordered
        let index = LivePaceZones.index(of: pace)
        guard pace > 0, pace < 3_600, colors.indices.contains(index) else { return SkyTheme.Color.Metric.pace }
        return colors[index]
    }

    private var heartCard: some View {
        let samples = LiveSeriesPlot.samples(session.heartSeries)
        let average = TrainingSeriesMath.displayAverage(stored: 0, points: session.heartSeries)
        return VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "心率（次/分）")
            Group {
                if samples.count >= 2 {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 8) {
                            LiveMetricHeadline(
                                value: Format.integer(session.heartRate),
                                label: "当前",
                                color: SkyTheme.Color.Metric.heartRate
                            )
                            LiveMetricHeadline(
                                value: Format.integer(average),
                                label: "平均",
                                color: SkyTheme.Color.chartTrack
                            )
                        }
                        LiveTimeChart(
                            samples: samples,
                            accent: SkyTheme.Color.Metric.heartRate,
                            average: LiveSeriesPlot.samples(TrainingSeriesMath.runningAverage(session.heartSeries)),
                            averageColor: SkyTheme.Color.chartTrack
                        )
                        .frame(height: 188)
                        .accessibilityHidden(true)
                        LiveHeartZoneList(points: session.heartSeries)
                    }
                } else {
                    Text(heartUnavailable ? "没有心率来源" : "心率还在采集")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .liveCard()
        .accessibilityElement(children: .contain)
    }

    private var cadenceCard: some View {
        let samples = LiveSeriesPlot.samples(session.cadenceSeries)
        let average = TrainingSeriesMath.displayAverage(stored: 0, points: session.cadenceSeries)
        return VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "步频（步/分）")
            Group {
                if samples.count >= 2 {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 8) {
                            LiveMetricHeadline(
                                value: Format.integer(session.cadence),
                                label: "当前",
                                color: SkyTheme.Color.chartTrack
                            )
                            LiveMetricHeadline(
                                value: Format.integer(average),
                                label: "平均",
                                color: SkyTheme.Color.nickname
                            )
                        }
                        LiveTimeChart(
                            samples: samples,
                            accent: SkyTheme.Color.chartTrack,
                            average: LiveSeriesPlot.samples(TrainingSeriesMath.runningAverage(session.cadenceSeries)),
                            averageColor: SkyTheme.Color.nickname
                        )
                        .frame(height: 188)
                        .accessibilityHidden(true)
                    }
                } else {
                    Text("步频还在采集")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .liveCard()
    }

    @ViewBuilder
    private var elevationCard: some View {
        if session.plannedRoute.count >= 2 {
            plannedElevationCard
        } else {
            trackedElevationCard
        }
    }

    private var plannedElevationCard: some View {
        let samples = PlannedRouteProgress.profileSamples(session.plannedRoute)
        let fix = PlannedRouteProgress.locate(athlete: session.route.last, on: session.plannedRoute)
        let climb = Int(session.elevationGainMeters.rounded())
        let drop = Int(session.elevationLossMeters.rounded())
        return VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "爬升下降（米）")
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    LiveMetricHeadline(value: "\(climb)", label: "爬升", color: SkyTheme.Color.chartNeutral)
                    LiveMetricHeadline(value: "\(drop)", label: "下降", color: SkyTheme.Color.chartNeutral)
                }
                if samples.count >= 2 {
                    LiveElevationChart(
                        samples: samples,
                        markerKilometers: fix.progressedKilometers,
                        lineColor: SkyTheme.Color.chartNeutral,
                        detailChrome: true
                    )
                    .frame(height: 168)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .liveCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("爬升 \(climb) 米，下降 \(drop) 米，已跑 \(Format.kilometers(fix.progressedMeters)) 公里")
    }

    private var trackedElevationCard: some View {
        let samples = RouteStats.profile(session.route)
        let summary = climbSummary
        return VStack(alignment: .leading, spacing: 12) {
            LiveSectionTitle(title: "爬升下降（米）")
            VStack(alignment: .leading, spacing: 12) {
                if let summary {
                    HStack(alignment: .top, spacing: 8) {
                        LiveMetricHeadline(
                            value: "\(summary.climb)",
                            label: "爬升",
                            color: SkyTheme.Color.Metric.elevation
                        )
                        LiveMetricHeadline(
                            value: "\(summary.drop)",
                            label: "下降",
                            color: SkyTheme.Color.Metric.elevation
                        )
                    }
                }
                if showsElevation(samples) {
                    LiveElevationChart(
                        samples: samples,
                        lineColor: SkyTheme.Color.Metric.elevation,
                        gradientFill: true,
                        detailChrome: true
                    )
                        .frame(height: 168)
                        .accessibilityHidden(true)
                } else {
                    Text(summary == nil ? "海拔还在采集" : "曲线还不明显")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .liveCard()
    }

    private var climbSummary: (climb: Int, drop: Int)? {
        let climb = Int(session.elevationGainMeters.rounded())
        let drop = Int(session.elevationLossMeters.rounded())
        if climb >= 1 || drop >= 1 { return (climb, drop) }
        // A flat road is a result. Don't keep saying the altitude is still loading.
        let settled = session.distanceMeters >= 50 || session.route.count >= 4
        guard settled else { return nil }
        return (0, 0)
    }

    private func showsElevation(_ samples: [ElevationSample]) -> Bool {
        guard samples.count >= 2 else { return false }
        guard (samples.last?.distanceKilometers ?? 0) > 0.05 else { return false }
        let values = samples.map(\.changeMeters)
        guard let high = values.max(), let low = values.min() else { return false }
        return high - low >= ElevationNoise.gpsStepMeters
    }

    private func energyText(_ kcal: Double) -> String {
        guard kcal.isFinite, kcal >= 0.5 else { return "—" }
        return String(Int(kcal.rounded()))
    }
}

private enum LiveSheetMetrics {
    /// Gap between time/distance, divider, and the metrics grid.
    static let blockGap: CGFloat = 14
    /// Last metrics row → card bottom edge (same as workout detail).
    static let metricsBottomPad: CGFloat = 16
    static let mapFloor: CGFloat = 240
    /// Plate only before the first height measurement lands (header row adds height).
    static let summaryFallback: CGFloat = 236
    static let gridHeaderMinHeight: CGFloat = 36
    static let gridCellMinHeight: CGFloat = 48
    static let gridLine = Color.white.opacity(0.9)

    /// Full-height column rule. Overlay proposes the cell size; stretch to that height.
    static var gridEdge: some View {
        Rectangle()
            .fill(gridLine)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    /// Full-width row rule under the cell.
    static var gridFloor: some View {
        Rectangle()
            .fill(gridLine)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

private struct LiveMetricValue: View {
    var value: String
    var note: String? = nil

    private var missing: Bool { value == "—" }

    var body: some View {
        VStack(alignment: .center, spacing: 1) {
            Text(value)
                .font(SkyTheme.Font.title3)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(missing ? SkyTheme.Color.onRecordTrackMuted : SkyTheme.Color.onRecordTrack)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
            if let note {
                Text(note)
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }
}

private struct LiveSectionTitle: View {
    var title: String
    var trailing: String? = nil

    var body: some View {
        // Leading mark sits on the screen edge; title and trailing keep card padding.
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
            if let trailing {
                Text(trailing)
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.trailing, SkyTheme.Spacing.cardPadding)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Live summary plate. Bottom corners are square so the card covers the
/// physical screen edge (same seating as workout / route detail).
private struct LiveSheetShape: Shape {
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: SkyTheme.Radius.sheet,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: SkyTheme.Radius.sheet,
            style: .continuous
        ).path(in: rect)
    }
}

private struct LivePlotPoint: Identifiable {
    var id: Int
    var x: Double
    var y: Double
}

private enum LiveSeriesPlot {
    /// Keep enough points that a ~30–40 min session still reads as a dense curve.
    /// Longer sessions thin evenly; the live sheet is a glance, not the detail chart.
    static func samples(_ points: [SeriesPoint], limit: Int = 360) -> [LivePlotPoint] {
        let ordered = unique(points)
        guard ordered.count >= 2 else { return [] }
        let step = max(1, ordered.count / max(limit, 2))
        var picked: [SeriesPoint] = []
        picked.reserveCapacity(min(ordered.count, limit + 1))
        for index in stride(from: 0, to: ordered.count, by: step) {
            picked.append(ordered[index])
        }
        if let last = ordered.last, picked.last?.second != last.second {
            picked.append(last)
        }
        return picked.enumerated().map { offset, point in
            LivePlotPoint(id: offset, x: point.second, y: point.value)
        }
    }

    /// Pace axis comes from every usable sample. Keep the fastest and slowest
    /// on the thinned line so a spike that sets the scale is also drawn.
    static func paced(_ points: [SeriesPoint], limit: Int = 360) -> [LivePlotPoint] {
        WorkoutChartMath.plotSamples(points, limit: limit).enumerated().map { offset, point in
            LivePlotPoint(id: offset, x: point.second, y: point.value)
        }
    }

    private static func unique(_ points: [SeriesPoint]) -> [SeriesPoint] {
        var result: [SeriesPoint] = []
        var last = -Double.greatestFiniteMagnitude
        for point in points.sorted(by: { $0.second < $1.second }) {
            guard point.second.isFinite, point.value.isFinite, point.value > 0, point.second > last else { continue }
            result.append(point)
            last = point.second
        }
        return result
    }
}

private struct LiveTimeChart: View {
    var samples: [LivePlotPoint]
    var accent: Color = SkyTheme.Color.chartTrack
    /// Cumulative training average. Drawn with `averageColor` and named in the legend.
    var average: [LivePlotPoint] = []
    var averageColor: Color = SkyTheme.Color.chartNeutral
    /// When set, the stroke changes color where it crosses a cutoff, matching the detail zone chart.
    var bands: [ZoneBand]? = nil
    /// Pace plots faster (smaller seconds) toward the top, same as the detail pace card.
    var invert: Bool = false
    /// Inverted pace domain from `WorkoutChartMath.paceScale`. Nil keeps a padded min–max.
    var yDomainOverride: ClosedRange<Double>? = nil
    /// Training clock. Nil keeps the domain on the first and last sample.
    var xDomainOverride: ClosedRange<Double>? = nil

    private var showsAverage: Bool { average.count >= 2 }

    var body: some View {
        if showsAverage && samples.count >= 2 {
            chart
                .chartLegend(position: .top, alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        LiveChartKey(title: "实时", color: accent)
                        LiveChartKey(title: "平均", color: averageColor)
                    }
                }
        } else {
            chart.chartLegend(.hidden)
        }
    }

    private var chart: some View {
        Chart {
            if showsAverage {
                ForEach(averageMarks) { point in
                    LineMark(
                        x: .value("秒", point.x),
                        y: .value("值", plotted(point.y)),
                        series: .value("曲线", "平均")
                    )
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(averageColor)
                }
                if let bands, !bands.isEmpty, samples.count >= 2 {
                    ForEach(Self.segments(samples, bands: bands)) { segment in
                        ForEach(segment.points) { point in
                            LineMark(
                                x: .value("秒", point.x),
                                y: .value("值", plotted(point.y)),
                                series: .value("段", segment.id)
                            )
                            .interpolationMethod(.linear)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(Self.zoneColor(segment.zone, fallback: accent))
                        }
                    }
                } else {
                    ForEach(samples) { sample in
                        LineMark(
                            x: .value("秒", sample.x),
                            y: .value("值", plotted(sample.y)),
                            series: .value("曲线", "实时")
                        )
                        .interpolationMethod(.linear)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(accent)
                    }
                }
            } else if let bands, !bands.isEmpty {
                ForEach(Self.segments(samples, bands: bands)) { segment in
                    ForEach(segment.points) { point in
                        LineMark(
                            x: .value("秒", point.x),
                            y: .value("值", plotted(point.y)),
                            series: .value("段", segment.id)
                        )
                        .interpolationMethod(.linear)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Self.zoneColor(segment.zone, fallback: accent))
                    }
                }
            } else {
                ForEach(samples) { sample in
                    LineMark(
                        x: .value("秒", sample.x),
                        y: .value("值", plotted(sample.y))
                    )
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(accent)
                }
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: resolvedYDomain)
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .chartXAxis { timeAxis }
        .chartYAxis { valueAxis }
    }

    /// Offset ids so the average line does not collide with the live samples in one chart.
    private var averageMarks: [LivePlotPoint] {
        average.enumerated().map { offset, point in
            LivePlotPoint(id: offset + 10_000_000, x: point.x, y: point.y)
        }
    }

    private struct Segment: Identifiable {
        var id: Int
        var zone: Int
        var points: [LivePlotPoint]
    }

    /// Splits each span where the straight line crosses a cutoff, same as the detail chart.
    /// One segment between two samples can pass through several bands.
    private static func segments(_ samples: [LivePlotPoint], bands: [ZoneBand]) -> [Segment] {
        guard samples.count >= 2, !bands.isEmpty else { return [] }
        var nextID = (samples.map(\.id).max() ?? 0) + 1
        func mint(_ x: Double, _ y: Double) -> LivePlotPoint {
            defer { nextID += 1 }
            return LivePlotPoint(id: nextID, x: x, y: y)
        }
        func zone(of value: Double) -> Int {
            bands.firstIndex { $0.contains(value) } ?? 0
        }
        var segments: [Segment] = []
        for index in 1..<samples.count {
            let start = samples[index - 1]
            let end = samples[index]
            var knots: [(x: Double, y: Double)] = [(start.x, start.y)]
            let deltaValue = end.y - start.y
            let deltaTime = end.x - start.x
            if deltaValue != 0 {
                for edge in ZoneDwell.edges(between: start.y, and: end.y, bands: bands) {
                    let t = (edge - start.y) / deltaValue
                    knots.append((start.x + deltaTime * t, edge))
                }
            }
            knots.append((end.x, end.y))
            for knot in 1..<knots.count {
                let left = knots[knot - 1]
                let right = knots[knot]
                let probe = left.y + (right.y - left.y) * 0.5
                let band = zone(of: probe)
                let endPoint = mint(right.x, right.y)
                if let last = segments.indices.last, segments[last].zone == band {
                    segments[last].points.append(endPoint)
                } else {
                    segments.append(Segment(
                        id: segments.count,
                        zone: band,
                        points: [mint(left.x, left.y), endPoint]
                    ))
                }
            }
        }
        return segments
    }

    private static func zoneColor(_ index: Int, fallback: Color) -> Color {
        let colors = SkyTheme.Color.Zone.ordered
        guard colors.indices.contains(index) else { return fallback }
        return colors[index]
    }

    private var xDomain: ClosedRange<Double> {
        if let xDomainOverride, xDomainOverride.upperBound > xDomainOverride.lowerBound {
            return xDomainOverride
        }
        let xs = plottedPoints.map(\.x)
        let first = xs.min() ?? 0
        let last = xs.max() ?? 0
        return first...max(first + 1, last)
    }

    private var plottedPoints: [LivePlotPoint] {
        showsAverage ? samples + average : samples
    }

    private var resolvedYDomain: ClosedRange<Double> {
        if let yDomainOverride { return yDomainOverride }
        let values = plottedPoints.map { plotted($0.y) }
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 0.5) : max(abs(high) * 0.08, 1)
        return (low - pad)...(high + pad)
    }

    private func plotted(_ value: Double) -> Double {
        invert ? -value : value
    }

    private var timeAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(SkyTheme.Color.separator.opacity(0.55))
            AxisValueLabel(centered: false, anchor: .top, collisionResolution: .truncate) {
                if let second = value.as(Double.self) {
                    Text(Format.clock(max(0, second)))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private var valueAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.45))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(axisText(number))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private func axisText(_ number: Double) -> String {
        guard invert else { return String(Int(number.rounded())) }
        let label = Format.pace(-number)
        return label == "—" ? "" : label
    }
}

private struct LiveChartKey: View {
    var title: String
    var color: Color

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(color)
                .frame(width: 12, height: 3)
            Text(title)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LiveElevationChart: View {
    var samples: [ElevationSample]
    var markerKilometers: Double? = nil
    var lineColor: Color = SkyTheme.Color.Metric.elevation
    /// Recorded climb uses the detail elevation wash. The planned profile stays a flat tint.
    var gradientFill: Bool = false
    /// Dashed distance axis and a trailing meter axis, matching the detail elevation card.
    /// The map strip leaves this off.
    var detailChrome: Bool = false

    var body: some View {
        Chart {
            ForEach(samples) { sample in
                AreaMark(
                    x: .value("公里", sample.distanceKilometers),
                    yStart: .value("基准", 0),
                    yEnd: .value("升降", sample.changeMeters)
                )
                .foregroundStyle(areaStyle)
                LineMark(
                    x: .value("公里", sample.distanceKilometers),
                    y: .value("升降", sample.changeMeters)
                )
                .interpolationMethod(.linear)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(lineColor)
            }
            if let markerKilometers {
                let height = PlannedRouteProgress.changeMeters(at: markerKilometers, samples: samples)
                RuleMark(x: .value("进度", markerKilometers))
                    .foregroundStyle(SkyTheme.Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                PointMark(
                    x: .value("进度", markerKilometers),
                    y: .value("升降", height)
                )
                .foregroundStyle(SkyTheme.Color.primary)
                .symbolSize(36)
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .chartLegend(.hidden)
        .chartXAxis {
            if detailChrome {
                detailDistanceAxis
            } else {
                distanceAxis
            }
        }
        .chartYAxis {
            if detailChrome {
                detailMeterAxis
            } else {
                meterAxis
            }
        }
    }

    private var areaStyle: AnyShapeStyle {
        if gradientFill {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [lineColor.opacity(0.28), lineColor.opacity(0.04)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        return AnyShapeStyle(lineColor.opacity(0.18))
    }

    private var xDomain: ClosedRange<Double> {
        let last = max(samples.last?.distanceKilometers ?? 0, markerKilometers ?? 0)
        return 0...max(last, 0.05)
    }

    private var yDomain: ClosedRange<Double> {
        var values = samples.map(\.changeMeters)
        if let markerKilometers {
            values.append(PlannedRouteProgress.changeMeters(at: markerKilometers, samples: samples))
        }
        let low = min(0, values.min() ?? 0)
        let high = max(0, values.max() ?? 0)
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 1) : 1
        return (low - pad)...(high + pad)
    }

    private var distanceAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.7))
            AxisValueLabel {
                if let kilometers = value.as(Double.self) {
                    Text(PlannedRouteProgress.axisLabel(distanceKilometers: kilometers))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private var detailDistanceAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(SkyTheme.Color.separator.opacity(0.55))
            AxisValueLabel(centered: false, anchor: .top, collisionResolution: .truncate) {
                if let kilometers = value.as(Double.self) {
                    Text(PlannedRouteProgress.axisLabel(distanceKilometers: kilometers))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private var meterAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.55))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(String(Int(number.rounded())))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private var detailMeterAxis: some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.45))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(String(Int(number.rounded())))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }
}

/// Same draft heart-rate cutoffs as `ZoneScale.heart` and the detail page.
/// The detail page names these five bands 有氧基础 through 冲刺能力.
private enum LiveHeartZones {
    struct Share: Identifiable {
        var name: String
        var range: String
        var seconds: Double
        var fraction: Double
        var id: String { name }
    }

    private static let bands: [(name: String, range: String, lower: Double, upper: Double)] = [
        ("区间 1", "<114", 0.001, 114),
        ("区间 2", "114–132", 114, 133),
        ("区间 3", "133–151", 133, 152),
        ("区间 4", "152–170", 152, 171),
        ("区间 5", "≥171", 171, .infinity)
    ]

    static func shares(_ points: [SeriesPoint]) -> [Share] {
        let ordered = points
            .filter { $0.second.isFinite && $0.value.isFinite && $0.value > 0 }
            .sorted { $0.second < $1.second }
        var seconds = Array(repeating: 0.0, count: bands.count)
        if ordered.count >= 2 {
            for index in 1..<ordered.count {
                let dt = ordered[index].second - ordered[index - 1].second
                guard dt > 0, dt <= TrainingSeriesMath.pauseGapSeconds else { continue }
                let value = ordered[index - 1].value
                guard let band = bands.firstIndex(where: { value >= $0.lower && value < $0.upper }) else { continue }
                seconds[band] += dt
            }
        }
        let total = seconds.reduce(0, +)
        return zip(bands, seconds).map { band, time in
            Share(
                name: band.name,
                range: band.range,
                seconds: time,
                fraction: total > 0 ? time / total : 0
            )
        }
    }
}

/// Same pace bands and order as the record-detail pace card.
private enum LivePaceZones {
    static let bands: [ZoneBand] = [
        ZoneBand(name: "有氧基础", range: "≥7'00\"", lower: 420, upper: .infinity),
        ZoneBand(name: "有氧耐力", range: "6'00\"–6'59\"", lower: 360, upper: 420),
        ZoneBand(name: "乳酸阈值", range: "5'30\"–5'59\"", lower: 330, upper: 360),
        ZoneBand(name: "速度耐力", range: "5'00\"–5'29\"", lower: 300, upper: 330),
        ZoneBand(name: "冲刺能力", range: "<5'00\"", lower: 0.001, upper: 300)
    ]

    static func index(of pace: Double) -> Int {
        bands.firstIndex { $0.contains(pace) } ?? 0
    }

    /// Holds the last sample out to `end` so the line reaches the training clock.
    static func holdTail(_ points: [SeriesPoint], to end: Double) -> [SeriesPoint] {
        guard let last = points.last, end - last.second > 0.05, last.value > 0 else { return points }
        return points + [SeriesPoint(second: end, value: last.value)]
    }

    /// Average line runs the whole workout. The tail is the headline pace.
    static func span(_ points: [SeriesPoint], from start: Double, to end: Double, tail: Double) -> [SeriesPoint] {
        guard end > start else { return points }
        var copy = points
        guard !copy.isEmpty else { return [] }
        if let first = copy.first, first.second > start + 0.05 {
            copy.insert(SeriesPoint(second: start, value: first.value), at: 0)
        }
        let value = tail > 0 && tail < 3_600 ? tail : copy.last?.value ?? 0
        if let last = copy.last, end - last.second > 0.05, value > 0 {
            copy.append(SeriesPoint(second: end, value: value))
        }
        return copy
    }

    /// Realtime pace wins at a shared second. Average fills the minutes before GPS speed.
    static func merged(realtime: [SeriesPoint], average: [SeriesPoint]) -> [SeriesPoint] {
        var values: [Double: Double] = [:]
        for point in average where point.second.isFinite && point.value.isFinite && point.value > 0 {
            values[point.second] = point.value
        }
        for point in realtime where point.second.isFinite && point.value.isFinite && point.value > 0 {
            values[point.second] = point.value
        }
        return values.keys.sorted().map { SeriesPoint(second: $0, value: values[$0] ?? 0) }
    }
}

private struct LivePaceZoneList: View {
    var points: [SeriesPoint]
    var coverSeconds: Double

    var body: some View {
        let shares = ZoneDwell.shares(points: points, bands: LivePaceZones.bands, covering: coverSeconds)
        return VStack(spacing: SkyTheme.Spacing.related) {
            ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                LiveZoneShareRow(
                    name: share.name,
                    range: share.range,
                    time: Format.clock(share.seconds),
                    percent: percentText(share.fraction),
                    fraction: share.fraction,
                    mark: zoneMark(index),
                    label: zoneLabel(index)
                )
            }
        }
    }

    private func zoneMark(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.ordered
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.base }
        return colors[index]
    }

    private func zoneLabel(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.Label.ordered
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.Label.base }
        return colors[index]
    }

    private func percentText(_ fraction: Double) -> String {
        guard fraction > 0 else { return "0%" }
        return String(format: "%.1f%%", fraction * 100)
    }
}

private struct LiveHeartZoneList: View {
    var points: [SeriesPoint]

    private var shares: [LiveHeartZones.Share] {
        LiveHeartZones.shares(points)
    }

    var body: some View {
        VStack(spacing: SkyTheme.Spacing.related) {
            ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                LiveZoneShareRow(
                    name: share.name,
                    range: share.range,
                    time: Format.clock(share.seconds),
                    percent: percentText(share.fraction),
                    fraction: share.fraction,
                    mark: zoneMark(index),
                    label: zoneLabel(index)
                )
            }
        }
    }

    private func zoneMark(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.ordered
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.base }
        return colors[index]
    }

    private func zoneLabel(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.Label.ordered
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.Label.base }
        return colors[index]
    }

    private func percentText(_ fraction: Double) -> String {
        guard fraction > 0 else { return "0%" }
        return String(format: "%.1f%%", fraction * 100)
    }
}

/// Figure, then caption. Same stack as the detail-page zone and elevation headlines.
private struct LiveMetricHeadline: View {
    var value: String
    var label: String
    var color: Color

    private var missing: Bool { value == "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(SkyTheme.Font.title2)
                .fontWeight(.bold)
                .foregroundStyle(missing ? SkyTheme.Color.secondary : color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(SkyTheme.Font.caption)
                .fontWeight(.medium)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Zone time sitting inside the bar, matching the detail-page share row.
/// The name, range, duration, and percent stay the live values.
private struct LiveZoneShareRow: View {
    var name: String
    var range: String
    var time: String
    var percent: String
    var fraction: Double
    var mark: Color
    var label: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .font(SkyTheme.Font.caption)
                .fontWeight(.semibold)
                .foregroundStyle(label)
                .lineLimit(1)
            Text(range)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Text(time)
                    .foregroundStyle(SkyTheme.Color.secondary)
                Text(percent)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            .font(SkyTheme.Font.caption)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background {
            GeometryReader { geo in
                let width = max(0, min(1, fraction.isFinite ? fraction : 0)) * geo.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SkyTheme.Color.separator.opacity(0.28))
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(mark.opacity(0.35))
                        .frame(width: width)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Full-bleed white module, matching 记录详情 `detailCard`.
    func liveCard() -> some View {
        padding(.vertical, SkyTheme.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SkyTheme.Color.card)
    }

    /// Extends the last module’s white fill through the home-indicator band.
    func liveModuleBottomBleed(_ bottomInset: CGFloat) -> some View {
        padding(.bottom, bottomInset)
            .background(SkyTheme.Color.card)
    }
}

/// Full planned elevation profile, pinned to the bottom of the visible map.
/// The marker and the remaining distance use `PlannedRouteProgress.locate`.
private struct PlannedRouteStrip: View {
    /// First-frame height before layout reports the real one. Chart plus the distance row.
    static let occupiedHeight: CGFloat = 148

    @ObservedObject var session: LiveSession

    private var samples: [ElevationSample] {
        PlannedRouteProgress.profileSamples(session.plannedRoute)
    }

    private var fix: PlannedRouteProgress.Fix {
        PlannedRouteProgress.locate(athlete: session.route.last, on: session.plannedRoute)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
                distanceColumn("已跑距离", meters: fix.progressedMeters)
                distanceColumn("路线剩余距离", meters: fix.remainingMeters)
            }
            LiveElevationChart(
                samples: samples,
                markerKilometers: fix.progressedKilometers,
                lineColor: SkyTheme.Color.chartNeutral
            )
            .frame(height: 88)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(SkyTheme.Color.card.opacity(0.96))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("已跑距离 \(Format.kilometers(fix.progressedMeters)) 公里，路线剩余距离 \(Format.kilometers(fix.remainingMeters)) 公里")
    }

    private func distanceColumn(_ title: String, meters: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Format.kilometers(meters))
                    .font(SkyTheme.Font.title3)
                    .monospacedDigit()
                    .foregroundStyle(SkyTheme.Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("公里")
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlannedStripHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct LiveSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The live screen is pushed over the start map. Ending the workout is the way back.
/// SwiftUI can leave the interactive pop enabled after the navigation bar is hidden, so this turns it off.
private struct LivePopLock: UIViewRepresentable {
    func makeUIView(context: Context) -> LivePopLockView {
        let view = LivePopLockView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: LivePopLockView, context: Context) {
        view.lock()
    }
}

private final class LivePopLockView: UIView {
    private weak var pop: UIGestureRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            unlock()
            return
        }
        lock()
        DispatchQueue.main.async { [weak self] in
            self?.lock()
        }
    }

    func lock() {
        guard window != nil, let gesture = enclosingNavigationController()?.interactivePopGestureRecognizer else { return }
        pop = gesture
        gesture.isEnabled = false
    }

    private func unlock() {
        // The next screen manages its own gesture. Leaving this off would stick for 组队.
        pop?.isEnabled = true
        pop = nil
    }

    private func enclosingNavigationController() -> UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController, let navigation = controller.navigationController {
                return navigation
            }
            responder = current.next
        }
        return nil
    }
}

struct LayoutEditor: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss
    @State private var order: [LiveBlock] = []

    var body: some View {
        List {
            Section {
                ForEach(order) { block in
                    Text(block.title)
                        .font(.system(size: 17, design: .rounded))
                        .foregroundStyle(Color.omniInk)
                        .listRowBackground(Color.white.opacity(0.4))
                }
                .onMove { from, to in
                    order.move(fromOffsets: from, toOffset: to)
                }
            } header: {
                Text("拖动调整顺序")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
                    .textCase(nil)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(CanvasBackground())
        .navigationTitle("调整展示位置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tint(Color.omniCobalt)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    app.setMetricOrder(order)
                    dismiss()
                }
                .font(.system(size: 17, weight: .bold, design: .rounded))
            }
        }
        .onAppear {
            if order.isEmpty {
                order = app.metricOrder
            }
        }
    }
}
