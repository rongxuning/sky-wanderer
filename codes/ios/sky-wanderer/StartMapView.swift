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

private struct OpenCommunityKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct PresentLoginKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openCommunity: () -> Void {
        get { self[OpenCommunityKey.self] }
        set { self[OpenCommunityKey.self] = newValue }
    }

    var presentLogin: () -> Void {
        get { self[PresentLoginKey.self] }
        set { self[PresentLoginKey.self] = newValue }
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
    @StateObject private var location = LocationPermission(showsCachedFix: true)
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
    /// Opening the page shows the user until a pan or pinch. A selected course is framed with the user.
    @State private var autoLocate = true
    @State private var locateToken = 0
    @State private var animatesLocate = false
    @State private var foregroundReturn = StartMapLocate.ForegroundReturn()
    @Environment(\.scenePhase) private var scenePhase
    @State private var joiningInvite: LiveInvite?
    /// Global minY of the glass pill. `.unmeasured` until HomeView reads the bar.
    @Environment(\.skyTabBarAnchor) private var tabBarAnchor

    var body: some View {
        // Full-bleed map. The reader ignores the safe area so the icon column
        // centers on the screen, not on the band above the pill.
        GeometryReader { geo in
            ZStack {
                let course = startCourse
                let following = StartMapLocate.followsUser(
                    manual: followUser,
                    automatic: autoLocate,
                    coursePointCount: course.points.count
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
                    refitsOnChange: !following,
                    suspendRefitAfterGesture: true,
                    followsUser: following,
                    locateToken: locateToken,
                    resetsSpanOnLocate: true,
                    keepsUserVisible: true,
                    animatesLocate: animatesLocate,
                    onUserCameraChange: {
                        followUser = false
                        autoLocate = false
                    }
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
            .overlay {
                // Absolute layout so「类型」can fly between the column and screen center.
                toolChrome(in: geo)
            }
            .overlay(alignment: .top) {
                if isActive, joiningInvite == nil, showsLiveNotice {
                    inviteStack
                        .padding(.top, geo.safeAreaInsets.top + (showsBackButton ? 52 : 8))
                        .padding(.horizontal, SkyTheme.Spacing.related)
                }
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
            // Last overlay so the glass circle wins over the map and tool chrome.
            .overlay(alignment: .topLeading) {
                if showsBackButton {
                    SkyMapBackButton {
                        cancelArming()
                        path = NavigationPath()
                    }
                    .padding(.leading, SkyTheme.Spacing.related)
                    .padding(.top, geo.safeAreaInsets.top)
                }
            }
        }
        .ignoresSafeArea()
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .background {
            locateOnReturn
            // Tab-root training map stays under the live screen. Re-enabling pop
            // there would undo LivePopLock and let an active workout swipe away.
            if showsBackButton {
                InteractivePopGestureEnabler()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
        .tint(SkyTheme.Color.primary)
        .task(id: isActive && path.isEmpty) {
            guard isActive, path.isEmpty, app.isLoggedIn, !SkyAuthConfig.usesLocalDirectory else { return }
            // Silent: solo training does not need the account service.
            while !Task.isCancelled {
                if await app.refreshInbox() {
                    adoptCurrentRoom()
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .sheet(item: $joiningInvite) { invite in
            joinSheet(invite)
        }
        .onAppear {
            if isActive {
                locateOnOpen()
            } else {
                // Mounted under another tab at launch. Warm up so the first open has a fix.
                location.request()
            }
            launching = false
            if !isActive { cancelArming() }
            publishPeripheralChrome()
        }
        .onChange(of: companionToolsVisible) { _, _ in
            publishPeripheralChrome()
        }
        .onChange(of: isActive) { _, active in
            if active {
                // Tabs stay mounted, so switching here does not run onAppear.
                locateOnOpen()
            } else {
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
            draft.routeChanged = true
        }
        .onChange(of: draft.routeID) { _, _ in
            cancelArming()
            showUserAutomatically()
            draft.routeChanged = true
        }
        .onChange(of: app.liveInbox) { _, _ in
            adoptCurrentRoom()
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
        let flying = typeToolFlight > 0.01 || showSportRoulette
        return ZStack(alignment: .topLeading) {
            if !flying {
                SkyLeftNavigation(
                    expanded: true,
                    collapses: false,
                    screenSize: geo.size,
                    toolCount: StartMapChrome.toolCount,
                    onExpand: {}
                ) {
                    startMapTool(draft.sport.symbol, StartMapChrome.typeTool.label)
                    ForEach(StartMapChrome.companionTools, id: \.label) { tool in
                        startMapTool(tool.symbol, tool.label)
                    }
                }
            } else {
                companionToolColumn
                    .offset(
                        x: CGFloat(StartMapChrome.toolLeading),
                        y: toolColumnOrigin(in: geo)
                    )
                    .opacity(companionToolsVisible ? 1 : 0)
                    .allowsHitTesting(companionToolsVisible && !showSportRoulette)
                    .accessibilityHidden(!companionToolsVisible || showSportRoulette)

                startMapTool(draft.sport.symbol, StartMapChrome.typeTool.label)
                    // Match the roulette midline scale so the handoff does not pop.
                    .scaleEffect(1 + CGFloat(SportRouletteGeometry.centerScale - 1) * typeToolFlight)
                    .opacity(showSportRoulette ? 0 : 1)
                    .allowsHitTesting(!showSportRoulette)
                    .accessibilityHidden(showSportRoulette)
                    .position(x: CGFloat(typePoint.x), y: CGFloat(typePoint.y))
            }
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
                startMapTool(tool.symbol, tool.label)
            }
        }
    }

    private func startMapTool(_ symbol: String, _ label: String) -> some View {
        SkyLeftToolButton(
            surface: .map,
            glyph: .symbol(symbol),
            label: label
        ) {
            performTool(label)
        }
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

    private var startCourse: StartMapCourse {
        if let points = draft.sharedRoutePoints, points.count >= 2 {
            return StartMapCourse(points: points, checkpoints: [], showsEndpoints: true, paintsElevation: true)
        }
        return TrainingRouteDraft.startMapCourse(
            routeID: draft.routeID,
            saved: app.savedRoutes,
            workouts: app.workouts
        )
    }

    private var showsLiveNotice: Bool {
        if !app.liveInbox.invites.isEmpty { return true }
        return app.liveInbox.current != nil && app.activeSession?.phase != .running
    }

    private var inviteStack: some View {
        VStack(spacing: 8) {
            if let room = app.liveInbox.current, app.activeSession?.phase != .running {
                HStack(spacing: 8) {
                    Text("\((SportKind(rawValue: room.sport)?.title ?? room.sport))还在进行")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                    Spacer(minLength: 8)
                    Button("结束") {
                        Task { await leaveCurrentRoom() }
                    }
                    .buttonStyle(.plain)
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.primary)
                }
                .padding(SkyTheme.Spacing.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous))
            }
            ForEach(app.liveInbox.invites) { invite in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(invite.hostName) 邀请你 \(invite.sportTitle)")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                    if invite.hasRoute {
                        Text(invite.routeName)
                            .font(SkyTheme.Font.subheadline)
                            .foregroundStyle(SkyTheme.Color.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("加入") { joiningInvite = invite }
                            .buttonStyle(.plain)
                            .font(SkyTheme.Font.subheadline)
                            .foregroundStyle(SkyTheme.Color.primary)
                        Button("不参加") {
                            Task { await app.declineLiveSession(id: invite.sessionId) }
                        }
                        .buttonStyle(.plain)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                    }
                }
                .padding(SkyTheme.Spacing.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous))
            }
        }
    }

    private func joinSheet(_ invite: LiveInvite) -> some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            Text("加入 \(invite.hostName) 的 \(invite.sportTitle)")
                .font(SkyTheme.Font.title2)
                .foregroundStyle(SkyTheme.Color.ink)
            if invite.hasRoute {
                Button {
                    Task { await join(invite, acceptRoute: true) }
                } label: {
                    Text("使用对方路线")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button {
                Task { await join(invite, acceptRoute: false) }
            } label: {
                Text(invite.hasRoute ? "自己选路线" : "加入")
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(invite.hasRoute ? SkyTheme.Color.primary : SkyTheme.Color.onPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: SkyTheme.Spacing.touchMin)
                    .background(
                        invite.hasRoute ? AnyShapeStyle(SkyTheme.Color.card) : AnyShapeStyle(SkyTheme.Color.primary),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(SkyTheme.Spacing.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .presentationDetents([.medium])
    }

    private func join(_ invite: LiveInvite, acceptRoute: Bool) async {
        do {
            let room = try await app.joinLiveSession(id: invite.sessionId, acceptRoute: acceptRoute)
            draft.liveSessionID = room.id
            let mine = app.account?.id.uuidString.lowercased()
            draft.memberIDs = invitedLiveMemberIDs(in: room, mine: mine)
            if let kind = SportKind(rawValue: room.sport) {
                draft.sport = kind
            }
            if acceptRoute, room.sharedPoints.count >= 2 {
                draft.sharedRoutePoints = room.sharedPoints
                draft.sharedRouteName = room.routeName
            } else {
                draft.sharedRoutePoints = nil
                draft.sharedRouteName = ""
            }
            joiningInvite = nil
        } catch let error as SkyAPIError {
            SkyTip.show(SkyAPIError.socialMessage(for: error.code))
        } catch {
            if SkyRequestFailure.isCancellation(error) { return }
            SkyTip.show("没有加入这场同训")
        }
    }

    private func adoptCurrentRoom() {
        guard let room = app.liveInbox.current else { return }
        let mine = app.account?.id.uuidString.lowercased()
        if draft.liveSessionID == nil {
            draft.liveSessionID = room.id
            draft.memberIDs = invitedLiveMemberIDs(in: room, mine: mine)
            if room.hostUserId.lowercased() != mine, room.sharedPoints.count >= 2 {
                draft.sharedRoutePoints = room.sharedPoints
                draft.sharedRouteName = room.routeName
                if let kind = SportKind(rawValue: room.sport) {
                    draft.sport = kind
                }
            }
            return
        }
        guard draft.liveSessionID == room.id else { return }
        let declined = Set(room.members.filter { $0.inviteStatus == "declined" }.map(\.userId))
        draft.memberIDs.removeAll { declined.contains($0) }
    }

    private func leaveCurrentRoom() async {
        guard let id = app.liveInbox.current?.id ?? draft.liveSessionID else { return }
        await app.finishLiveSession(id: id)
        draft.liveSessionID = nil
        draft.memberIDs = []
        draft.sharedRoutePoints = nil
        draft.sharedRouteName = ""
        draft.routeChanged = false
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
            location.locate()
            followUser = true
            animatesLocate = true
            locateToken += 1
        default:
            break
        }
    }

    /// Locates again when the app comes back from the background onto this page.
    private var locateOnReturn: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: scenePhase) { _, phase in
                guard foregroundReturn.returned(active: phase == .active, background: phase == .background),
                      isActive else { return }
                locateOnOpen()
            }
    }

    /// What the 定位 tool does, without the tap.
    private func locateOnOpen() {
        location.refresh()
        showUserAutomatically()
    }

    private func showUserAutomatically() {
        followUser = false
        autoLocate = true
        animatesLocate = false
        locateToken += 1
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
            SkyTip.show("上一趟还在写入健康，请稍等再开始")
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
                teammates: draft.members(in: app.friendBook),
                sensorSource: source,
                liveSessionID: draft.liveSessionID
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
        // GO sets `launching` then pushes live. A watch resume can also open live
        // while this page is still up. Either way, keep the watch workout.
        if StartArmingCancelPolicy.shouldEndWatchPrewarm(
            launching: launching,
            liveSessionRunning: app.activeSession?.phase == .running
        ) {
            gps.cancel()
        } else {
            gps.cancel(notifyWatch: false)
            WatchLink.shared.endGPSWarmup()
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

                SkyMapBackButton {
                    if !path.isEmpty {
                        path.removeLast()
                    }
                }
                .padding(.leading, SkyTheme.Spacing.related)
                .padding(.top, geo.safeAreaInsets.top)
            }
        }
        .ignoresSafeArea()
        .navigationBarHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .background {
            InteractivePopGestureEnabler()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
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

private func invitedLiveMemberIDs(in room: LiveRoom, mine: String?) -> [String] {
    room.members.compactMap { member in
        if member.userId.lowercased() == mine { return nil }
        if member.inviteStatus == "declined" { return nil }
        return member.userId
    }
}

struct TeamPickerView: View {
    @EnvironmentObject private var app: PhoneAppState
    @EnvironmentObject private var draft: WorkoutDraft
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openCommunity) private var openCommunity
    @Environment(\.presentLogin) private var presentLogin
    @Environment(\.skyTabVisible) private var tabVisible
    @State private var sending = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                Text("组队")
                    .font(SkyTheme.Font.largeTitle)
                    .foregroundStyle(SkyTheme.Color.ink)
                if !app.isLoggedIn || SkyAuthConfig.usesLocalDirectory {
                    Text(app.isLoggedIn ? "好友需要连接账号服务。" : "请先登录")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                    if !app.isLoggedIn {
                        loginButton
                    }
                } else if app.friendBook.friends.isEmpty {
                    Text("还没有好友")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                    Button {
                        openCommunity()
                    } label: {
                        Text("去社区添加")
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.onPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: SkyTheme.Spacing.touchMin)
                            .background(SkyTheme.Color.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(app.friendBook.friends) { person in
                        Button {
                            toggle(person.userId)
                        } label: {
                            HStack {
                                Text(person.displayName.isEmpty ? "好友" : person.displayName)
                                    .font(SkyTheme.Font.title3)
                                Spacer()
                                Image(systemName: draft.memberIDs.contains(person.userId) ? "checkmark.circle.fill" : "circle")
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
                }
                Button {
                    Task { await finish() }
                } label: {
                    Text(sending ? "发起中" : "完成")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(sending)
                .padding(.top, SkyTheme.Spacing.related)
            }
            .padding(SkyTheme.Spacing.section)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .skyPushedNavigationBar(title: "")
        .tint(SkyTheme.Color.primary)
        .task {
            if let room = app.liveInbox.current, room.id == draft.liveSessionID {
                let mine = app.account?.id.uuidString.lowercased()
                draft.memberIDs = invitedLiveMemberIDs(in: room, mine: mine)
            }
        }
        // 「去社区添加」 leaves this page on the hidden tab; coming back is a new visit.
        .task(id: tabVisible) {
            guard tabVisible else { return }
            await app.openSocial(.team)
        }
    }

    private var loginButton: some View {
        Button {
            presentLogin()
        } label: {
            Text("登录")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.onPrimary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: SkyTheme.Spacing.touchMin)
                .background(SkyTheme.Color.primary, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ id: String) {
        if let index = draft.memberIDs.firstIndex(of: id) {
            draft.memberIDs.remove(at: index)
        } else if draft.memberIDs.count < 7 {
            draft.memberIDs.append(id)
        }
    }

    private func finish() async {
        let selected = draft.memberIDs.filter { id in
            app.friendBook.friends.contains { $0.userId == id }
        }
        draft.memberIDs = selected
        guard !selected.isEmpty else {
            if let id = draft.liveSessionID {
                await app.finishLiveSession(id: id)
            }
            draft.liveSessionID = nil
            dismiss()
            return
        }
        guard app.isLoggedIn, !SkyAuthConfig.usesLocalDirectory else {
            SkyTip.show(app.isLoggedIn ? "好友需要连接账号服务。" : "请先登录")
            return
        }
        sending = true
        let planned = draft.plannedRoute(saved: app.savedRoutes, workouts: app.workouts)
        let routeName = planned.id == PlannedRoute.free.id ? "" : planned.name
        if let id = draft.liveSessionID {
            let mine = app.account?.id.uuidString.lowercased()
            let hostID = app.liveInbox.current?.hostUserId.lowercased()
            if let hostID, hostID != mine {
                dismiss()
                sending = false
                return
            }
            do {
                _ = try await app.reviseLiveSession(
                    id: id,
                    sport: draft.sport,
                    routeName: routeName,
                    route: planned.points,
                    friendIDs: selected,
                    replaceRoute: draft.routeChanged
                )
                draft.routeChanged = false
                dismiss()
                sending = false
                return
            } catch let error as SkyAPIError where error.code == "session_closed" || error.code == "not_found" {
                draft.liveSessionID = nil
            } catch let error as SkyAPIError {
                SkyTip.show(SkyAPIError.socialMessage(for: error.code))
                sending = false
                return
            } catch {
                SkyTip.show("邀请没有发出")
                sending = false
                return
            }
        }
        do {
            let room = try await app.createLiveSession(
                sport: draft.sport,
                routeName: routeName,
                route: planned.points,
                friendIDs: selected
            )
            draft.liveSessionID = room.id
            draft.routeChanged = false
            dismiss()
        } catch let error as SkyAPIError {
            SkyTip.show(SkyAPIError.socialMessage(for: error.code))
        } catch {
            SkyTip.show("邀请没有发出")
        }
        sending = false
    }
}
