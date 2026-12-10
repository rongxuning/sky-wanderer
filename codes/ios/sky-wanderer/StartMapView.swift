import CoreLocation
import SwiftUI

/// Where the glass pill is, in global coordinates. HomeView publishes this.
enum SkyTabBarAnchor: Equatable {
    /// The pill is on screen, but its frame has not been read yet.
    case unmeasured
    /// This stack is pushed, so the pill is not on screen.
    case hidden
    /// Global minY of the pill's top edge.
    case measured(CGFloat)
}

private struct SkyTabBarAnchorKey: EnvironmentKey {
    static let defaultValue = SkyTabBarAnchor.unmeasured
}

extension EnvironmentValues {
    var skyTabBarAnchor: SkyTabBarAnchor {
        get { self[SkyTabBarAnchorKey.self] }
        set { self[SkyTabBarAnchorKey.self] = newValue }
    }
}

struct StartMapView: View {
    @EnvironmentObject private var app: PhoneAppState
    @EnvironmentObject private var draft: WorkoutDraft
    @Binding var path: NavigationPath
    /// The training tab uses this as its root. There is nothing to pop; the glass bar leaves the tab.
    var showsBackButton = false
    /// False while another home tab is showing. The view stays mounted, so this resets GPS arming.
    var isActive = true
    /// Home glass tab bar follows companion tools / 开始. Binding — PreferenceKey does not leave NavigationStack.
    var peripheralChromeVisible: Binding<Bool> = .constant(true)
    @StateObject private var location = LocationPermission()
    @StateObject private var gps = StartGPSController()
    @ObservedObject private var basemap = SkyBasemapCenter.shared
    @State private var showSportRoulette = false
    /// 0 =「类型」docked in the column, 1 = screen center.
    @State private var typeToolFlight: CGFloat = 0
    @State private var companionToolsVisible = true
    @State private var rouletteTransitionTask: Task<Void, Never>?
    @State private var pickingRoute = false
    /// Set while the route sheet is up; push create-route after the sheet finishes dismissing.
    @State private var pendingCreateRoute = false
    @State private var launching = false
    /// 0…1 counterclockwise red ring while holding GPS/GO to return to 开始.
    @State private var cancelProgress: Double = 0
    @State private var cancelHoldTask: Task<Void, Never>?
    /// Finger is down on Start; release handling owns tap vs cancel.
    @State private var startPressActive = false
    /// Phase captured at press-down so a completed cancel cannot look like a new idle tap.
    @State private var startPressPhase: StartGPSGate.Phase?
    /// Set when the 1.5s red ring finishes; release must not re-arm GPS.
    @State private var startPressCancelCompleted = false
    /// Bumps on each press so a stale hold task cannot cancel after the gesture dies.
    @State private var startPressGeneration = 0
    /// Tracks the live DragGesture; resets automatically if the system cancels it.
    @GestureState private var startFingerDown = false
    /// Locate pins the camera on the user until a pan/pinch or a new route selection.
    @State private var followUser = false
    @State private var locateToken = 0
    /// Global minY of the glass pill. `.unmeasured` until HomeView reads the bar.
    @Environment(\.skyTabBarAnchor) private var tabBarAnchor

    var body: some View {
        // Full-bleed map. The reader ignores the safe area so the icon column
        // centers on the screen, not on the band above the pill.
        GeometryReader { geo in
            ZStack {
                let course = TrainingRouteDraft.startMapCourse(
                    routeID: draft.routeID,
                    saved: app.savedRoutes,
                    workouts: app.workouts
                )
                SkyTrackMap(
                    route: course.points,
                    checkpoints: course.checkpoints,
                    showsUser: true,
                    userCoordinate: location.coordinate,
                    userAccuracyMeters: location.horizontalAccuracyMeters,
                    // Same avatar + 60° signal fan as the live workout map.
                    liveUserMarker: true,
                    userCourseDegrees: location.headingDegrees,
                    userName: app.account?.name ?? "",
                    userAvatar: app.accountAvatar,
                    showsEndpoints: course.showsEndpoints,
                    paintsElevation: course.paintsElevation,
                    basemapMode: basemap.mode,
                    creditPlacement: .topCenter,
                    refitsOnChange: !followUser,
                    suspendRefitAfterGesture: true,
                    followsUser: followUser,
                    locateToken: locateToken,
                    resetsSpanOnLocate: true,
                    onUserCameraChange: { followUser = false }
                )
                .ignoresSafeArea()
            }
            .overlay {
                if showSportRoulette {
                    SportRouletteOverlay(
                        selection: $draft.sport,
                        screenWidth: geo.size.width,
                        screenHeight: geo.size.height,
                        onDismiss: { closeSportRoulette(animated: true) }
                    )
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                if showsBackButton {
                    Button {
                        cancelArming()
                        path = NavigationPath()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(SkyTheme.Color.ink)
                            .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                    .padding(.leading, SkyTheme.Spacing.related)
                    .padding(.top, geo.safeAreaInsets.top)
                }
            }
            .overlay {
                // Absolute layout so「类型」can fly between the column and screen center.
                toolChrome(in: geo)
            }
            .overlay(alignment: .bottom) {
                // Move the bottom guide down by the clearance. The circle's bottom
                // edge then sits 16pt above the pill, and taps stay on the circle.
                startButton
                    .opacity(companionToolsVisible ? 1 : 0)
                    .allowsHitTesting(companionToolsVisible)
                    .accessibilityHidden(!companionToolsVisible)
                    .alignmentGuide(.bottom) { dimensions in
                        dimensions[.bottom] + startBottomPadding(in: geo)
                    }
            }
        }
        .ignoresSafeArea()
        .navigationBarHidden(true)
        .tint(SkyTheme.Color.primary)
        .onAppear {
            location.request()
            launching = false
            if !isActive { cancelArming() }
            publishPeripheralChrome()
        }
        .onChange(of: companionToolsVisible) { _, _ in
            publishPeripheralChrome()
        }
        .onChange(of: isActive) { _, active in
            if !active {
                cancelArming()
                closeSportRoulette(animated: false)
            }
            publishPeripheralChrome()
        }
        .onDisappear {
            cancelArming()
            rouletteTransitionTask?.cancel()
            rouletteTransitionTask = nil
            showSportRoulette = false
            typeToolFlight = 0
            companionToolsVisible = true
            publishPeripheralChrome()
        }
        .onChange(of: location.coordinate?.latitude) { _, _ in
            if let coordinate = location.coordinate {
                draft.origin = GeoPoint(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    altitude: 0,
                    timestamp: nil
                )
            }
        }
        .onChange(of: location.horizontalAccuracyMeters) { _, meters in
            gps.notePhoneAccuracy(meters)
        }
        .onChange(of: draft.sport) { _, _ in
            cancelArming()
        }
        .onChange(of: draft.routeID) { _, _ in
            cancelArming()
            followUser = false
        }
        .sheet(isPresented: $pickingRoute, onDismiss: {
            guard pendingCreateRoute else { return }
            pendingCreateRoute = false
            path.append(TrainRoute.createRoute)
        }) {
            TrainingRoutePicker {
                pendingCreateRoute = true
            }
        }
    }

    private func toolChrome(in geo: GeometryProxy) -> some View {
        let typePoint = StartMapChrome.typeToolPosition(
            progress: ChromeLength(typeToolFlight),
            screenWidth: ChromeLength(geo.size.width),
            screenHeight: ChromeLength(geo.size.height)
        )
        return ZStack(alignment: .topLeading) {
            companionToolColumn
                .offset(
                    x: CGFloat(StartMapChrome.toolLeading),
                    y: toolColumnOrigin(in: geo)
                )
                .opacity(companionToolsVisible ? 1 : 0)
                .allowsHitTesting(companionToolsVisible && !showSportRoulette)
                .accessibilityHidden(!companionToolsVisible || showSportRoulette)

            toolButton(draft.sport.symbol, StartMapChrome.typeTool.label) {
                performTool("类型")
            }
            // Match the roulette midline scale so the handoff does not pop.
            .scaleEffect(1 + CGFloat(SportRouletteGeometry.centerScale - 1) * typeToolFlight)
            .opacity(showSportRoulette ? 0 : 1)
            .allowsHitTesting(!showSportRoulette)
            .accessibilityHidden(showSportRoulette)
            .position(x: CGFloat(typePoint.x), y: CGFloat(typePoint.y))
        }
        // Full-bleed so `.position` uses screen coordinates; empty areas pass hits through.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var companionToolColumn: some View {
        VStack(spacing: CGFloat(StartMapChrome.toolGap)) {
            Color.clear
                .frame(
                    width: CGFloat(StartMapChrome.toolDiameter),
                    height: CGFloat(StartMapChrome.toolDiameter)
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ForEach(StartMapChrome.companionTools, id: \.label) { tool in
                toolButton(tool.symbol, tool.label) {
                    performTool(tool.label)
                }
            }
        }
    }

    private func toolButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onStarryGray)
                .frame(width: CGFloat(StartMapChrome.toolDiameter), height: CGFloat(StartMapChrome.toolDiameter))
                .background(SkyTheme.Color.starryGray, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(label)
    }

    private var startButton: some View {
        let side = CGFloat(StartMapChrome.startDiameter)
        let gpsRingSide = CGFloat(StartMapChrome.gpsRingDiameter)
        let cancelRingSide = CGFloat(StartMapChrome.cancelRingDiameter)
        return ZStack {
            Circle()
                .fill(SkyTheme.Color.primary)
                .frame(width: side, height: side)
                .shadow(
                    color: SkyTheme.Shadow.card.color.opacity(SkyTheme.Shadow.card.opacity),
                    radius: SkyTheme.Shadow.card.radius,
                    y: SkyTheme.Shadow.card.y
                )
            Text(gps.label)
                .font(.system(size: gps.phase == .acquiring ? 18 : 20, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onPrimary)
            if gps.phase != .idle {
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.001, gps.progress)))
                    .stroke(
                        SkyTheme.Color.success,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: gpsRingSide, height: gpsRingSide)
                    .animation(.easeInOut(duration: 0.25), value: gps.progress)
            }
        }
        .frame(width: gpsRingSide, height: gpsRingSide)
        .overlay {
            if cancelProgress > 0 {
                // Outside the green ring; mirrored so it advances counterclockwise.
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.001, cancelProgress)))
                    .stroke(
                        SkyTheme.Color.danger,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: -1, y: 1)
                    .frame(width: cancelRingSide, height: cancelRingSide)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Circle())
        .gesture(startPressGesture(hitDiameter: gpsRingSide))
        .onChange(of: startFingerDown) { _, down in
            // Cancelled gestures skip onEnded; reclaim after onEnded has had a chance to run.
            guard !down else { return }
            Task { @MainActor in
                guard startPressActive else { return }
                endStartPress(inside: false)
            }
        }
        .allowsHitTesting(!launching)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gps.label)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(gps.phase == .idle ? "" : "长按三秒取消")
        .accessibilityAction { activateStartFromAccessibility() }
        .accessibilityAction(named: Text("取消")) {
            guard gps.phase != .idle else { return }
            cancelArming()
        }
    }

    private func startPressGesture(hitDiameter: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($startFingerDown) { _, state, _ in
                state = true
            }
            .onChanged { _ in
                if !startPressActive {
                    beginStartPress()
                }
            }
            .onEnded { value in
                let radius = hitDiameter / 2
                let dx = value.location.x - radius
                let dy = value.location.y - radius
                let inside = (dx * dx + dy * dy) <= (radius * radius)
                endStartPress(inside: inside)
            }
    }

    private func beginStartPress() {
        guard !launching else { return }
        // A cancelled DragGesture can skip onEnded; drop any stale press before starting again.
        if startPressActive {
            endStartPress(inside: false)
        }
        startPressGeneration += 1
        let generation = startPressGeneration
        startPressActive = true
        startPressPhase = gps.phase
        startPressCancelCompleted = false
        cancelProgress = 0
        guard gps.phase == .acquiring || gps.phase == .ready else { return }
        cancelHoldTask?.cancel()
        cancelHoldTask = Task { @MainActor in
            let started = Date()
            let duration = StartMapChrome.cancelHoldSeconds
            while !Task.isCancelled {
                guard generation == startPressGeneration, startPressActive else { return }
                let elapsed = Date().timeIntervalSince(started)
                let next = StartMapChrome.cancelHoldProgress(elapsed: elapsed, duration: duration)
                cancelProgress = next
                if next >= 1 {
                    guard generation == startPressGeneration, startPressActive else { return }
                    startPressCancelCompleted = true
                    cancelHoldTask = nil
                    cancelProgress = 0
                    // Keep startPressActive until finger-up so release cannot re-arm.
                    gps.cancel()
                    launching = false
                    return
                }
                try? await Task.sleep(nanoseconds: 16_666_667)
            }
        }
    }

    private func endStartPress(inside: Bool) {
        guard startPressActive else { return }
        let phase = startPressPhase
        let progress = cancelProgress
        let completedCancel = startPressCancelCompleted
        startPressActive = false
        startPressPhase = nil
        startPressCancelCompleted = false
        cancelHoldTask?.cancel()
        cancelHoldTask = nil
        withAnimation(.easeOut(duration: 0.15)) {
            cancelProgress = 0
        }
        // Completed cancel, slide-off, gesture cancel, or mid-hold abandon: do not start / re-arm.
        guard !completedCancel, inside, !launching else { return }
        switch phase {
        case .idle:
            start()
        case .ready where StartMapChrome.isCancelHoldTap(progress: progress):
            start()
        case .acquiring, .ready, .none:
            break
        }
    }

    private func activateStartFromAccessibility() {
        guard !launching else { return }
        switch gps.phase {
        case .idle, .ready:
            start()
        case .acquiring:
            break
        }
    }

    /// Distance from the bottom of this full-bleed reader to the bottom of Start.
    /// The glass pill is not a system tab bar, and `safeAreaInsets.bottom` does not
    /// include it, so the padding is measured from the pill's top.
    private func startBottomPadding(in geo: GeometryProxy) -> CGFloat {
        let safe = ChromeLength(geo.safeAreaInsets.bottom)
        switch tabBarAnchor {
        case .hidden:
            return CGFloat(safe + StartMapChrome.gapAboveTabBar)
        case .unmeasured:
            return CGFloat(StartMapChrome.fallbackStartBottomPadding(safeAreaBottom: safe))
        case .measured(let tabBarTop):
            let resolved = StartMapChrome.startBottomPadding(
                mapMaxY: ChromeLength(geo.frame(in: .global).maxY),
                tabBarMinY: ChromeLength(tabBarTop)
            )
            return CGFloat(resolved ?? StartMapChrome.fallbackStartBottomPadding(safeAreaBottom: safe))
        }
    }

    private func toolColumnOrigin(in geo: GeometryProxy) -> CGFloat {
        CGFloat(StartMapChrome.toolColumnOriginY(screenHeight: ChromeLength(geo.size.height)))
    }

    /// Other tabs stay mounted; only tuck the home bar while this tab is active and chrome is hidden.
    private func publishPeripheralChrome() {
        let next = !isActive || companionToolsVisible
        if peripheralChromeVisible.wrappedValue != next {
            peripheralChromeVisible.wrappedValue = next
        }
    }

    private func performTool(_ label: String) {
        switch label {
        case "类型":
            if showSportRoulette || typeToolFlight > 0.01 {
                closeSportRoulette(animated: true)
            } else {
                openSportRoulette()
            }
        case "路线":
            closeSportRoulette(animated: false)
            cancelArming()
            pickingRoute = true
        case "组队":
            closeSportRoulette(animated: false)
            cancelArming()
            path.append(TrainRoute.team)
        case "定位":
            closeSportRoulette(animated: false)
            location.request()
            followUser = true
            locateToken += 1
        default:
            break
        }
    }

    private func openSportRoulette() {
        rouletteTransitionTask?.cancel()
        rouletteTransitionTask = Task { @MainActor in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                companionToolsVisible = false
            }
            withAnimation(.spring(
                response: Double(StartMapChrome.rouletteOpenFly),
                dampingFraction: 0.86
            )) {
                typeToolFlight = 1
            }
            let flyNs = UInt64(Double(StartMapChrome.rouletteOpenFly) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: flyNs)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                showSportRoulette = true
            }
        }
    }

    private func closeSportRoulette(animated: Bool) {
        rouletteTransitionTask?.cancel()
        if !animated {
            showSportRoulette = false
            typeToolFlight = 0
            companionToolsVisible = true
            return
        }
        rouletteTransitionTask = Task { @MainActor in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteCloseFade))) {
                showSportRoulette = false
            }
            // Let the flying type button reappear under the fading roulette.
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(
                response: Double(StartMapChrome.rouletteCloseFly),
                dampingFraction: 0.86
            )) {
                typeToolFlight = 0
                companionToolsVisible = true
            }
        }
    }

    private func start() {
        guard !launching else { return }
        if app.isClosingHealthSession {
            app.banner = "上一趟还在写入健康，请稍等再开始"
            return
        }
        closeSportRoulette(animated: false)
        if app.activeSession?.phase == .running {
            launching = true
            gps.cancel()
            path.append(TrainRoute.live)
            return
        }
        switch gps.phase {
        case .idle:
            gps.begin(
                outdoor: draft.sport.usesOutdoorLocation,
                sport: draft.sport,
                phoneAccuracyMeters: location.horizontalAccuracyMeters
            )
            // Map puck only — notePhoneAccuracy ignores non-phone armedSource.
            location.request()
        case .acquiring:
            break
        case .ready:
            launching = true
            let source = gps.armedSource ?? .phone
            if source == .watch {
                // Reuse GPS-phase prewarm when present; otherwise launch now.
                WatchWorkoutBridge.kickoffTraining(for: draft.sport)
            }
            // Keep parked mirror + recognized BPM for LiveSession recording after GO.
            gps.cancel(notifyWatch: false)
            WatchLink.shared.endGPSWarmup()
            let live = app.session(
                for: draft.sport,
                route: draft.plannedRoute(saved: app.savedRoutes, workouts: app.workouts).points,
                teammates: draft.members,
                sensorSource: source
            )
            if live.phase == .idle {
                live.adoptOpeningFix(location.latestFix)
            }
            path.append(TrainRoute.live)
        }
    }

    private func cancelArming() {
        cancelHoldTask?.cancel()
        cancelHoldTask = nil
        startPressGeneration += 1
        startPressActive = false
        startPressPhase = nil
        startPressCancelCompleted = false
        cancelProgress = 0
        // GO sets `launching` then pushes live. onDisappear / isActive then call
        // here — keep the parked mirror and recognized BPM for LiveSession.
        if launching {
            gps.cancel(notifyWatch: false)
            WatchLink.shared.endGPSWarmup()
        } else {
            gps.cancel()
        }
        launching = false
    }
}

/// Picks a planned route for the upcoming run or hike. The 路线 tab is unchanged.
struct TrainingRoutePicker: View {
    @EnvironmentObject private var app: PhoneAppState
    @EnvironmentObject private var draft: WorkoutDraft
    @Environment(\.dismiss) private var dismiss
    /// Dismisses the sheet, then opens the create-route map (tab bar hides with the push).
    var onCreateRoute: () -> Void = {}

    private var plannedID: String {
        draft.plannedRoute(saved: app.savedRoutes, workouts: app.workouts).id
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: SkyTheme.Spacing.related) {
                HStack(spacing: SkyTheme.Spacing.related) {
                    Button {
                        draft.selectFreeRun()
                        dismiss()
                    } label: {
                        TrainingRouteChoiceCard(
                            title: "自由跑",
                            subtitle: "无固定路线",
                            selected: plannedID == PlannedRoute.free.id
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        plannedID == PlannedRoute.free.id
                            ? "自由跑，无固定路线，已用于训练"
                            : "自由跑，无固定路线"
                    )

                    Button {
                        onCreateRoute()
                        dismiss()
                    } label: {
                        TrainingRouteChoiceCard(
                            title: "创建路线",
                            subtitle: "支持手绘路线",
                            selected: false
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("创建路线，支持手绘路线")
                }

                if app.importedRoutes.isEmpty {
                    Text("还没有导入的路线")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, SkyTheme.Spacing.related)
                } else {
                    ForEach(app.importedRoutes) { route in
                        Button {
                            draft.select(route: route)
                            dismiss()
                        } label: {
                            RouteSummaryCard(route: route, selected: draft.routeID == route.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.screenInset - 8)
            .padding(.top, SkyTheme.Spacing.related + 6)
            .padding(.bottom, SkyTheme.Spacing.screenInset)
        }
        .background(SkyTheme.Color.grouped)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(SkyTheme.Color.grouped)
        .tint(SkyTheme.Color.primary)
    }
}

/// Half-width action tile on the training route sheet (自由跑 / 创建路线).
struct TrainingRouteChoiceCard: View {
    var title: String
    var subtitle: String
    var selected: Bool

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RouteCardLayout.rowSpacing) {
            Text(title)
                .font(SkyTheme.Font.headline)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(subtitle)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(SkyTheme.Color.card, in: cardShape)
        .overlay {
            if selected {
                cardShape.strokeBorder(SkyTheme.Color.primary, lineWidth: 1.5)
            }
        }
        .shadow(
            color: SkyTheme.Shadow.card.color.opacity(SkyTheme.Shadow.card.opacity),
            radius: SkyTheme.Shadow.card.radius,
            y: SkyTheme.Shadow.card.y
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
    }
}

/// Training → 创建路线. Full-bleed map, back only; drawing tools TBD.
struct CreateRouteMapView: View {
    @Binding var path: NavigationPath
    @EnvironmentObject private var draft: WorkoutDraft
    @ObservedObject private var basemap = SkyBasemapCenter.shared
    @StateObject private var location = LocationPermission()
    /// Pins the camera until the first live fix (or a pan) so we do not lock onto Shanghai fallback.
    @State private var followUser = true
    @State private var locateToken = 0
    @State private var didLocateLiveFix = false

    /// Live fix when ready; otherwise a real training-map fix (never `MapOrigin.fallback`).
    private var userCoordinate: CLLocationCoordinate2D? {
        if let live = location.coordinate { return live }
        let origin = draft.origin
        guard origin != MapOrigin.fallback else { return nil }
        return origin.coordinate
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                SkyTrackMap(
                    route: [],
                    showsUser: true,
                    userCoordinate: userCoordinate,
                    userHeadingDegrees: location.headingDegrees,
                    userAccuracyMeters: location.horizontalAccuracyMeters,
                    basemapMode: basemap.mode,
                    creditPlacement: .topCenter,
                    suspendRefitAfterGesture: true,
                    followsUser: followUser,
                    locateToken: locateToken,
                    resetsSpanOnLocate: true,
                    onUserCameraChange: { followUser = false }
                )
                .ignoresSafeArea()

                Button {
                    if !path.isEmpty {
                        path.removeLast()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.ink)
                        .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .padding(.leading, SkyTheme.Spacing.related)
                .padding(.top, geo.safeAreaInsets.top)
            }
        }
        .ignoresSafeArea()
        .navigationBarHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            location.request()
            // Seeded non-fallback origin: street-level frame once while waiting for a live fix.
            if location.coordinate == nil, draft.origin != MapOrigin.fallback {
                followUser = true
                locateToken += 1
            }
        }
        .onChange(of: location.coordinate?.latitude) { _, _ in
            guard let coordinate = location.coordinate else { return }
            draft.origin = GeoPoint(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                altitude: 0,
                timestamp: nil
            )
            guard !didLocateLiveFix else { return }
            didLocateLiveFix = true
            followUser = true
            locateToken += 1
        }
    }
}

struct TeamPickerView: View {
    @EnvironmentObject private var draft: WorkoutDraft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                Text("组队")
                    .font(SkyTheme.Font.largeTitle)
                    .foregroundStyle(SkyTheme.Color.ink)
                Text("选好队友后开始运动，可以看到他们的位置、配速和心率。这些位置由本机模拟，没有服务器。")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                ForEach(SampleLibrary.teammates) { person in
                    Button {
                        toggle(person.id)
                    } label: {
                        HStack {
                            Text(person.name)
                                .font(SkyTheme.Font.title3)
                            Spacer()
                            Image(systemName: draft.memberIDs.contains(person.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22))
                                .foregroundStyle(SkyTheme.Color.primary)
                        }
                        .foregroundStyle(SkyTheme.Color.ink)
                        .padding(SkyTheme.Spacing.cardPadding)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(
                            SkyTheme.Color.card,
                            in: RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous)
                                .stroke(SkyTheme.Color.cardBorder, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, SkyTheme.Spacing.related)
            }
            .padding(SkyTheme.Spacing.section)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tint(SkyTheme.Color.primary)
    }

    private func toggle(_ id: String) {
        if let index = draft.memberIDs.firstIndex(of: id) {
            draft.memberIDs.remove(at: index)
        } else {
            draft.memberIDs.append(id)
        }
    }
}
