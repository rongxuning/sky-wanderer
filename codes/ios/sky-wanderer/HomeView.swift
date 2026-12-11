import SwiftUI

enum HomeRoute: Hashable {
    case settings
    case scan
    case records
    case routes
    case social
    case me
}

private enum SkyTab: Hashable {
    case records
    case analysis
    case training
    case routes
    case community
}

struct SkyHome: View {
    @EnvironmentObject private var app: PhoneAppState
    @StateObject private var permissionGate = AppPermissionGate()
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: SkyTab = .records
    @State private var recordsPath = NavigationPath()
    @State private var analysisPath = NavigationPath()
    @State private var trainingPath = NavigationPath()
    @State private var routesPath = NavigationPath()
    @State private var communityPath = NavigationPath()
    @State private var showLogin = false
    @State private var tabBarAnchor: SkyTabBarAnchor = .unmeasured
    /// Training map hides companions / 开始 / this bar together while the sport roulette is open.
    @State private var trainingPeripheralChromeVisible = true
    /// Records filter roulette hides this bar while open (same handoff as training).
    @State private var recordsPeripheralChromeVisible = true
    /// Routes search hides the avatar and this bar while the field is open.
    @State private var routesPeripheralChromeVisible = true
    /// Community search and the add-friend field hide this bar while the keyboard is up.
    @State private var communityPeripheralChromeVisible = true

    private var showsTabBar: Bool {
        switch tab {
        case .records: recordsPath.isEmpty
        case .analysis: analysisPath.isEmpty
        case .training: trainingPath.isEmpty
        case .routes: routesPath.isEmpty
        case .community: communityPath.isEmpty
        }
    }

    private var peripheralChromeVisible: Bool {
        trainingPeripheralChromeVisible
            && recordsPeripheralChromeVisible
            && routesPeripheralChromeVisible
            && communityPeripheralChromeVisible
    }

    /// Records and routes headers are light under the status bar, so the clock and battery stay dark.
    private var darkHeaderShowing: Bool {
        switch tab {
        case .records, .routes, .analysis, .training, .community:
            return false
        }
    }

    var body: some View {
        ZStack {
            stack(path: $recordsPath) {
                tabScreen {
                    RecordFeedView(
                        isActive: tab == .records,
                        peripheralChromeVisible: $recordsPeripheralChromeVisible
                    )
                }
            }
            .opacity(tab == .records ? 1 : 0)
            .zIndex(tab == .records ? 1 : 0)
            .allowsHitTesting(tab == .records)
            .accessibilityHidden(tab != .records)

            stack(path: $analysisPath) {
                tabScreen {
                    AnalysisPage()
                }
            }
            .opacity(tab == .analysis ? 1 : 0)
            .zIndex(tab == .analysis ? 1 : 0)
            .allowsHitTesting(tab == .analysis)
            .accessibilityHidden(tab != .analysis)

            stack(path: $trainingPath) {
                tabScreen {
                    StartMapView(
                        path: $trainingPath,
                        showsBackButton: false,
                        isActive: tab == .training,
                        peripheralChromeVisible: $trainingPeripheralChromeVisible
                    )
                }
            }
            .opacity(tab == .training ? 1 : 0)
            .zIndex(tab == .training ? 1 : 0)
            .allowsHitTesting(tab == .training)
            .accessibilityHidden(tab != .training)

            stack(path: $routesPath) {
                tabScreen {
                    RoutesLibraryView(
                        embeddedInHome: true,
                        isActive: tab == .routes,
                        peripheralChromeVisible: $routesPeripheralChromeVisible
                    )
                }
            }
            .opacity(tab == .routes ? 1 : 0)
            .zIndex(tab == .routes ? 1 : 0)
            .allowsHitTesting(tab == .routes)
            .accessibilityHidden(tab != .routes)

            stack(path: $communityPath) {
                tabScreen {
                    CommunityView(
                        isActive: tab == .community,
                        peripheralChromeVisible: $communityPeripheralChromeVisible
                    )
                }
            }
            .opacity(tab == .community ? 1 : 0)
            .zIndex(tab == .community ? 1 : 0)
            .allowsHitTesting(tab == .community)
            .accessibilityHidden(tab != .community)
        }
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .preferredColorScheme(darkHeaderShowing ? .dark : .light)
        .environment(\.skyTabBarAnchor, showsTabBar ? tabBarAnchor : .hidden)
        .safeAreaInset(edge: .bottom, spacing: showsTabBar ? 8 : 0) {
            if showsTabBar {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: SkyTheme.Spacing.controlGap) {
                        AccountAvatarButton {
                            openAccount()
                        }
                        SkyGlassTabBar(selection: $tab, incomingCount: app.friendBook.incoming.count)
                            .containerRelativeFrame(.horizontal) { length, _ in
                                SkyTabBarMetrics.width(in: length)
                            }
                    }
                    .background {
                        // Pill top in global space. StartMapView places 开始 16pt above this,
                        // because the map's safeAreaInsets.bottom does not include this custom bar.
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: SkyTabBarTopPreference.self,
                                value: proxy.frame(in: .global).minY
                            )
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, StartMapChrome.tabBarBottomPadding)
                // Stay on the screen bottom when a keyboard opens. Hiding is opacity on the
                // page that owns the field; lifting this inset used to park the pill above the keys.
                .ignoresSafeArea(.keyboard)
                // Same fade as companion tools / 开始; keep layout so Start padding does not jump.
                .opacity(peripheralChromeVisible ? 1 : 0)
                .allowsHitTesting(peripheralChromeVisible)
                .accessibilityHidden(!peripheralChromeVisible)
                .animation(
                    .easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade)),
                    value: peripheralChromeVisible
                )
            }
        }
        .onPreferenceChange(SkyTabBarTopPreference.self) { top in
            tabBarAnchor = top.map { SkyTabBarAnchor.measured($0) } ?? .unmeasured
        }
        .onAppear {
            presentLiveWorkoutIfNeeded()
            permissionGate.refresh(presentIfNeeded: true)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Keep the sheet in sync after Settings; do not re-pop after「稍后再说」.
            permissionGate.refresh(presentIfNeeded: permissionGate.showsPrompt)
            Task { await app.refreshSocial() }
        }
        .onChange(of: workoutRunning) { _, _ in
            presentLiveWorkoutIfNeeded()
        }
        .onChange(of: app.finishedToken) { _, token in
            guard token > 0 else { return }
            returnToRecords()
        }
        .onChange(of: app.resumeWorkoutToken) { _, token in
            guard token > 0 else { return }
            tab = .training
            trainingPath = NavigationPath()
            trainingPath.append(TrainRoute.live)
        }
        .onChange(of: app.isLoggedIn) { _, loggedIn in
            showLogin = false
            if loggedIn {
                Task { await app.refreshSocial() }
                return
            }
            returnToRecords()
        }
        .environment(\.openCommunity, { tab = .community })
        .environment(\.presentLogin, { showLogin = true })
        .fullScreenCover(isPresented: $showLogin) {
            AuthFlow()
        }
        .sheet(isPresented: $permissionGate.showsPrompt) {
            StartupPermissionSheet(gate: permissionGate)
        }
    }

    private func stack<Content: View>(
        path: Binding<NavigationPath>,
        @ViewBuilder root: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            root()
                .navigationDestination(for: HomeRoute.self) { route in
                    SkyDestinations.home(route, presentLogin: { showLogin = true })
                }
                .navigationDestination(for: TrainRoute.self) { route in
                    SkyDestinations.train(route, path: path)
                }
                .navigationDestination(for: RecordRoute.self) { route in
                    SkyDestinations.record(route)
                }
                .navigationDestination(for: MapRoute.self) { route in
                    SkyDestinations.map(route)
                }
                .navigationDestination(for: MeRoute.self) { route in
                    SkyDestinations.me(route)
                }
        }
    }

    private func tabScreen<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SkyTheme.Color.grouped)
            .navigationBarHidden(true)
            .toolbar(.hidden, for: .navigationBar)
    }

    private func openAccount() {
        if app.isLoggedIn {
            switch tab {
            case .records:
                recordsPath.append(HomeRoute.me)
            case .analysis:
                analysisPath.append(HomeRoute.me)
            case .training:
                trainingPath.append(HomeRoute.me)
            case .routes:
                routesPath.append(HomeRoute.me)
            case .community:
                communityPath.append(HomeRoute.me)
            }
        } else {
            showLogin = true
        }
    }

    private var workoutRunning: Bool {
        app.activeSession?.phase == .running
    }

    /// Opening 训练 during a workout goes straight to the live screen.
    /// The live route stays on the path, so the glass tab bar stays hidden.
    /// An empty path is the only case that needs a push: starting from the map already appends it.
    private func presentLiveWorkoutIfNeeded() {
        guard workoutRunning, trainingPath.isEmpty else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            trainingPath.append(TrainRoute.live)
        }
    }

    /// Finished workouts and logout both land on an empty records stack.
    private func returnToRecords() {
        recordsPath = NavigationPath()
        analysisPath = NavigationPath()
        trainingPath = NavigationPath()
        routesPath = NavigationPath()
        communityPath = NavigationPath()
        tab = .records
    }
}

private enum SkyDestinations {
    @ViewBuilder
    static func home(
        _ route: HomeRoute,
        presentLogin: @escaping () -> Void
    ) -> some View {
        switch route {
        case .settings:
            SkySettingsView(onLogin: presentLogin)
        case .scan:
            ScanQRView()
        case .records:
            RecordFeedView()
        case .routes:
            RoutesLibraryView()
        case .social:
            SocialFeedView()
        case .me:
            MeView()
        }
    }

    @ViewBuilder
    static func train(_ route: TrainRoute, path: Binding<NavigationPath>) -> some View {
        switch route {
        case .start:
            StartMapView(path: path, showsBackButton: true)
        case .team:
            TeamPickerView()
        case .live:
            LiveWorkoutView()
        case .layout:
            LayoutEditor()
        case .createRoute:
            CreateRouteMapView(path: path)
        }
    }

    @ViewBuilder
    static func record(_ route: RecordRoute) -> some View {
        if case .detail(let id) = route {
            WorkoutDetailView(workoutID: id)
        }
    }

    @ViewBuilder
    static func map(_ route: MapRoute) -> some View {
        switch route {
        case .editor:
            PresetRouteEditor()
        case .detail(let id):
            RouteDetailView(routeID: id)
        }
    }

    @ViewBuilder
    static func me(_ route: MeRoute) -> some View {
        switch route {
        case .avatar:
            MeAvatarScreen()
        case .username:
            MeUsernameScreen()
        case .password:
            MePasswordScreen()
        case .health:
            MeHealthScreen()
        case .heartRateZones:
            MeHeartRateZonesScreen()
        case .trainingAuthorization:
            MeTrainingAuthorizationScreen()
        case .notifications:
            MeNotificationScreen()
        case .sdkList:
            MeSDKListScreen()
        }
    }
}

private struct AccountAvatarButton: View {
    @EnvironmentObject private var app: PhoneAppState
    var action: () -> Void

    /// Glass plate matches the tab bar: a 44pt control plus the bar's 2pt padding on each edge.
    private static let plate = SkyTheme.Spacing.touchMin + 4
    private static let artwork: CGFloat = 40

    var body: some View {
        Button(action: action) {
            avatar
                .frame(width: Self.artwork, height: Self.artwork)
                .frame(width: Self.plate, height: Self.plate)
                .skyFloatingGlass(in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(app.isLoggedIn ? "我的" : "登录")
    }

    @ViewBuilder
    private var avatar: some View {
        if app.isLoggedIn {
            AccountAvatarFace(name: app.account?.name ?? "", image: app.accountAvatar, diameter: Self.artwork)
        } else {
            ScenicAvatar()
        }
    }
}

/// Circular landscape stand-in for the logged-out avatar. Home tab bar and workout detail share it.
struct ScenicAvatar: View {
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            ZStack {
                LinearGradient(
                    colors: [SkyTheme.Color.primary, SkyTheme.Color.cardBorder],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Ellipse()
                    .fill(SkyTheme.Color.card.opacity(0.88))
                    .frame(width: width * 0.36, height: height * 0.16)
                    .position(x: width * 0.64, y: height * 0.28)
                hill(width: width, height: height, crest: 0.58, controlY: 0.36, color: SkyTheme.Color.primary.opacity(0.45))
                hill(width: width, height: height, crest: 0.74, controlY: 0.9, color: SkyTheme.Color.success)
                hill(width: width, height: height, crest: 0.86, controlY: 0.78, color: SkyTheme.Color.success.opacity(0.72))
            }
        }
        .clipShape(Circle())
        .overlay {
            Circle().stroke(SkyTheme.Color.card, lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }

    private func hill(width: CGFloat, height: CGFloat, crest: CGFloat, controlY: CGFloat, color: Color) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: height * crest))
            path.addQuadCurve(
                to: CGPoint(x: width, y: height * (crest - 0.06)),
                control: CGPoint(x: width * 0.48, y: height * controlY)
            )
            path.addLine(to: CGPoint(x: width, y: height))
            path.addLine(to: CGPoint(x: 0, y: height))
            path.closeSubpath()
        }
        .fill(color)
    }
}

private extension View {
    /// Starry-gray plate shared by the home tab capsule and the avatar button.
    func skyFloatingGlass<S: InsettableShape>(in shape: S) -> some View {
        background(SkyTheme.Color.starryGray, in: shape)
            .overlay {
                shape.strokeBorder(SkyTheme.Color.onPrimary.opacity(0.12), lineWidth: 0.5)
            }
            .shadow(
                color: SkyTheme.Shadow.card.color.opacity(0.18),
                radius: 16,
                y: 4
            )
    }
}

/// Capsule width inside the centered avatar + tabs cluster.
/// Five tabs keep 80% of the slack above one touch target per tab, so icon
/// gaps are 20% tighter than the full width left after the avatar, the gap,
/// and the screen insets. Four tabs keep the older half-slack width.
/// Never thinner than one touch target per tab.
private enum SkyTabBarMetrics {
    static let tabCount: CGFloat = 5
    /// Share of the five-tab slack above the touch-target floor. 0.8 is a 20% tighter icon gap.
    static let iconSpacingScale: CGFloat = 0.8
    /// Keeps half of the former gap above the touch-target floor.
    static let spacingScale: CGFloat = 0.5
    /// Selected white circle inset from the 44pt item. 3pt → radius 19pt
    /// (1pt larger than the previous 4pt inset / 18pt radius).
    static let selectedCircleInset: CGFloat = 3
    /// Icon and label are two points smaller than the prior 18 / 12 sizes.
    static let iconSize: CGFloat = 16
    static let iconFrameHeight: CGFloat = 18
    static let labelSize: CGFloat = 10
    /// Left/right end radius of the glass pill — same as the selected circle’s radius.
    static var pillCornerRadius: CGFloat {
        (StartMapChrome.tabBarItemMinHeight - selectedCircleInset * 2) / 2
    }

    static func width(in containerWidth: CGFloat) -> CGFloat {
        let avatar = SkyTheme.Spacing.touchMin + 4
        let besideCluster = containerWidth
            - SkyTheme.Spacing.screenInset * 2
            - avatar
            - SkyTheme.Spacing.controlGap
        let minimum = SkyTheme.Spacing.touchMin * tabCount
        if tabCount >= 5 {
            let slack = max(besideCluster - minimum, 0)
            return minimum + slack * iconSpacingScale
        }
        let fraction = min(0.7 * tabCount / 3, 1)
        let previous = besideCluster * fraction
        let slack = max(previous - minimum, 0)
        return minimum + slack * spacingScale
    }
}

/// Global minY of the glass pill. Nil when the bar is not in the tree.
private struct SkyTabBarTopPreference: PreferenceKey {
    static var defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() {
            value = next
        }
    }
}

private struct SkyGlassTabBar: View {
    @Binding var selection: SkyTab
    var incomingCount = 0

    var body: some View {
        HStack(spacing: 0) {
            item(.records, symbol: "book", title: "记录")
            item(.analysis, symbol: "chart.bar", title: "分析")
            item(.training, symbol: "figure.run", title: "训练")
            item(.routes, symbol: "map", title: "路线")
            item(.community, symbol: "person.2", title: "社区", badge: incomingCount)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, StartMapChrome.tabBarVerticalPadding)
        .skyFloatingGlass(
            in: RoundedRectangle(
                cornerRadius: SkyTabBarMetrics.pillCornerRadius,
                style: .continuous
            )
        )
        .accessibilityElement(children: .contain)
    }

    private func item(_ tab: SkyTab, symbol: String, title: String, badge: Int = 0) -> some View {
        let selected = selection == tab
        return Button {
            selection = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: selected ? filled(symbol) : symbol)
                    .font(.system(size: SkyTabBarMetrics.iconSize, weight: .semibold))
                    .frame(height: SkyTabBarMetrics.iconFrameHeight)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 9 ? "9+" : "\(badge)")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(SkyTheme.Color.onPrimary)
                                .padding(.horizontal, 3)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(SkyTheme.Color.danger, in: Capsule())
                                .offset(x: 8, y: -4)
                        }
                    }
                Text(title)
                    .font(.system(size: SkyTabBarMetrics.labelSize, weight: .medium))
            }
            // Selected: white circle + ink (matches reference capsule nav).
            .foregroundStyle(selected ? SkyTheme.Color.ink : SkyTheme.Color.onStarryGray)
            .frame(
                minWidth: SkyTheme.Spacing.touchMin,
                maxWidth: .infinity,
                minHeight: SkyTheme.Spacing.touchMin
            )
            .background {
                if selected {
                    GeometryReader { geo in
                        let side = min(geo.size.width, geo.size.height)
                            - SkyTabBarMetrics.selectedCircleInset * 2
                        Circle()
                            .fill(SkyTheme.Color.onPrimary)
                            .frame(width: max(side, 1), height: max(side, 1))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Outline symbols stay outline when a filled twin does not exist.
    private func filled(_ symbol: String) -> String {
        switch symbol {
        case "book": return "book.fill"
        case "chart.bar": return "chart.bar.fill"
        case "map": return "map.fill"
        case "person.2": return "person.2.fill"
        default: return symbol
        }
    }
}

enum SkyHomeColor {
    static let page = Color.white
    static let chip = Color(red: 241 / 255, green: 241 / 255, blue: 244 / 255)
    static let ink = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let secondary = Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255)
    static let train = Color(red: 47 / 255, green: 124 / 255, blue: 246 / 255)
    static let record = Color(red: 140 / 255, green: 90 / 255, blue: 60 / 255)
    static let route = Color(red: 94 / 255, green: 92 / 255, blue: 230 / 255)
    static let social = Color(red: 15 / 255, green: 143 / 255, blue: 122 / 255)
    static let me = Color(red: 90 / 255, green: 98 / 255, blue: 112 / 255)
}

struct SkySettingsView: View {
    @EnvironmentObject private var app: PhoneAppState
    var onLogin: () -> Void = {}

    var body: some View {
        List {
            Section("账号") {
                if let account = app.account {
                    LabeledContent("昵称", value: account.name)
                    Button("退出登录", role: .destructive) {
                        app.logout()
                    }
                } else {
                    Button("登录", action: onLogin)
                }
            }
            Section {
                NavigationLink(value: HomeRoute.social) {
                    Text("社交")
                }
                if app.isLoggedIn {
                    NavigationLink(value: HomeRoute.me) {
                        Text("我的")
                    }
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarHidden(false)
    }
}

struct ScanQRView: View {
    var body: some View {
        VStack(spacing: 18) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(SkyHomeColor.ink.opacity(0.85), lineWidth: 3)
                .frame(width: 220, height: 220)
                .overlay {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 64, weight: .light))
                        .foregroundStyle(SkyHomeColor.secondary)
                }
            Text("扫码稍后接通")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyHomeColor.ink)
            Text("相机扫码会在下一步接上。")
                .font(.system(size: 14))
                .foregroundStyle(SkyHomeColor.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyHomeColor.page.ignoresSafeArea())
        .navigationTitle("扫一扫")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarHidden(false)
    }
}
