import Charts
import PhotosUI
import SwiftUI
import UIKit

/// Record detail. Map fills the first screen; the dark summary plate sits flush
/// on the screen bottom. Weather is a vertical stack on the map, 8pt above the
/// avatar, left edges aligned, on the same `detailSummary` fill as the plate.
/// Share export lays that weather chip above the half-raised avatar in the
/// summary image and overlaps the map by `DetailShareLayout` so the avatar
/// stays circular and the map meets the card with no canvas gap. Missing
/// weather readings hide the stack; missing place / coordinates hide the place
/// row. No usable track replaces the map with `DetailEmptyTrack` without
/// changing the first-screen layout. The card title is distance (or energy for
/// strength / mixed training), 8pt under the card top, bottom-aligned with the
/// nickname. Date and place share the next row. Primary metrics stay under the
/// hairline. Splits and charts sit below the fold; left tools share, save the
/// GPS track as a route, re-fit the track, or replay from the start. Strength /
/// mixed workouts without a usable track omit the route tool. The route paints
/// by pace, including while it is replaying. Series that were never stored stay
/// empty instead of drawing stand-in data. Once the summary mileage scrolls off
/// the top, a fixed chip keeps that figure on screen.
struct WorkoutDetailView: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss
    var workoutID: UUID

    @State private var fitToken = 0
    @State private var showShare = false
    @State private var showCustomPicker = false
    @State private var customPickerItem: PhotosPickerItem?
    @State private var customEditorPhoto: UIImage?
    @State private var showCustomEditor = false
    @ObservedObject private var basemap = SkyBasemapCenter.shared
    @State private var exporting = false
    @State private var saveMessage: String?
    @State private var showSaveRouteConfirm = false
    @State private var viewport = CGSize.zero
    @State private var topInset: CGFloat = 0
    @State private var summaryHeight: CGFloat = 0
    @State private var showsCoordinates = false
    @State private var leftToolsExpanded = true
    @State private var scrollOffsetY: CGFloat = 0
    /// Scroll-hint chevron: visible on the first screen; fades out once the first
    /// module title peeks into view, and back in when that title leaves again.
    @State private var showsScrollHint = true
    /// 回到轨迹 from below the first screen: refit once the scroll settles, so the zoom plays on the visible map.
    @State private var fitPendingAfterScroll = false
    /// True after the summary mileage figure has fully left the top of the scroll view.
    @State private var showsPersistentMileage = false
    /// Nil when idle. Set while the map plays the track back from the start.
    @State private var replayToken: Int? = nil

    private var workout: WorkoutRecord? {
        app.workouts.first { $0.id == workoutID }
    }

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            let bottom = geo.safeAreaInsets.bottom
            // First screen reaches the physical bottom: map + sheet = safe height + home indicator.
            let screenHeight = geo.size.height + bottom
            ScrollViewReader { proxy in
                ScrollView {
                    if let workout {
                        detail(
                            workout,
                            viewportHeight: screenHeight,
                            topInset: top,
                            bottomInset: bottom
                        )
                    } else {
                        missing(viewportHeight: screenHeight)
                    }
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: TrackMileageSpace.name)
                .ignoresSafeArea(.container, edges: .bottom)
                .skyCollapseLeftTools(expanded: $leftToolsExpanded)
                .onPreferenceChange(TrackMileageAnchorKey.self) { maxY in
                    showsPersistentMileage = TrackMileageSpace.shown(anchorMaxY: maxY)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { _, offset in
                    scrollOffsetY = offset
                    updateScrollHintVisibility(offset: offset)
                }
                .onScrollPhaseChange { _, phase in
                    guard phase == .idle, fitPendingAfterScroll else { return }
                    fitPendingAfterScroll = false
                    fitToken += 1
                }
                .background(SkyTheme.Color.grouped)
                .overlay(alignment: .topLeading) {
                    // Fixed above the scroll view so it stays put while the map scrolls away.
                    mapButton(system: "chevron.left", label: "返回") {
                        dismiss()
                    }
                    .padding(.leading, SkyTheme.Spacing.screenInset)
                    .padding(.top, SkyTheme.Spacing.related)
                    .zIndex(3)
                }
                .overlay(alignment: .top) {
                    Group {
                        if let workout, showsPersistentMileage, let kilometers = persistentKilometers(workout) {
                            PersistentTrackMileageChip(kilometers: kilometers)
                                .padding(.top, SkyTheme.Spacing.related)
                                .transition(.opacity)
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: showsPersistentMileage)
                }
                .overlay {
                    // Fixed on screen like 返回: tip → physical bottom = bottomPad, no safe-area inset.
                    if workout != nil {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            DetailScrollHintChevron(visible: showsScrollHint)
                                .padding(.bottom, DetailScrollHintChevron.bottomPad)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(.container, edges: .bottom)
                        .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let workout {
                        detailToolColumn(
                            workout,
                            in: geo,
                            onSaveAsRoute: {
                                showSaveRouteConfirm = true
                            },
                            onFitTrack: {
                                if scrollOffsetY <= 1 {
                                    fitToken += 1
                                } else {
                                    fitPendingAfterScroll = true
                                }
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(DetailScrollID.top, anchor: .top)
                                }
                            },
                            onReplayToggle: {
                                fitPendingAfterScroll = false
                                if replayToken != nil {
                                    stopTrackReplay()
                                } else {
                                    withAnimation(.easeInOut(duration: 0.35)) {
                                        proxy.scrollTo(DetailScrollID.top, anchor: .top)
                                    }
                                    startTrackReplay(for: workout)
                                }
                            }
                        )
                    }
                }
            }
            .onAppear {
                viewport = CGSize(width: geo.size.width, height: screenHeight)
                topInset = top
            }
            .onChange(of: geo.size) { _, size in
                viewport = CGSize(width: size.width, height: size.height + bottom)
            }
            .onChange(of: bottom) { _, inset in
                viewport = CGSize(width: geo.size.width, height: geo.size.height + inset)
            }
            .onChange(of: top) { _, inset in
                topInset = inset
            }
        }
        .background(SkyTheme.Color.grouped)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: workoutID) {
            showsCoordinates = false
            leftToolsExpanded = true
            fitPendingAfterScroll = false
            showsScrollHint = true
            stopTrackReplay()
            await loadContextIfNeeded()
        }
        .onChange(of: summaryHeight) { _, _ in
            updateScrollHintVisibility(offset: scrollOffsetY)
        }
        .onChange(of: viewport) { _, _ in
            updateScrollHintVisibility(offset: scrollOffsetY)
        }
        .onDisappear {
            stopTrackReplay()
        }
        .sheet(isPresented: $showShare) {
            DetailSharePickerSheet(exporting: exporting) { kind in
                if kind == .custom {
                    showShare = false
                    // Let the half sheet finish dismissing before the system picker.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 320_000_000)
                        showCustomPicker = true
                    }
                } else {
                    Task { await export(kind) }
                }
            }
            .presentationDetents([.height(268)])
            .presentationDragIndicator(.visible)
            .presentationBackground(SkyTheme.Color.background)
        }
        .photosPicker(
            isPresented: $showCustomPicker,
            selection: $customPickerItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: customPickerItem) { _, item in
            guard let item else { return }
            Task { await openCustomEditor(item) }
        }
        .fullScreenCover(isPresented: $showCustomEditor) {
            customShareEditor
        }
        .alert(saveMessage ?? "", isPresented: saveAlertPresented) {
            Button("好", role: .cancel) {}
        }
        .alert("记录成路线", isPresented: $showSaveRouteConfirm) {
            Button("取消", role: .cancel) {}
            Button("确定") {
                guard let workout else { return }
                if app.saveWorkoutTrackAsRoute(workout) {
                    saveMessage = "已保存为路线"
                } else {
                    saveMessage = "没有可用的轨迹"
                }
            }
        } message: {
            Text("是否将训练轨迹记录成路线？")
        }
        .overlay {
            if exporting {
                ProgressView()
                    .controlSize(.large)
                    .tint(SkyTheme.Color.primary)
                    .padding(SkyTheme.Spacing.section)
                    .background(SkyTheme.Color.card, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous))
                    .shadow(color: Color.black.opacity(0.12), radius: 12, y: 4)
                    .accessibilityLabel("正在生成图片")
            }
        }
        .overlay {
            if showsCoordinates {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { showsCoordinates = false }
                    .accessibilityLabel("隐藏坐标")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .background {
            InteractivePopGestureEnabler()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }

    private var saveAlertPresented: Binding<Bool> {
        Binding(
            get: { saveMessage != nil },
            set: { if !$0 { saveMessage = nil } }
        )
    }

    @ViewBuilder
    private var customShareEditor: some View {
        if let photo = customEditorPhoto, let workout {
            DetailCustomShareEditor(
                photo: photo,
                distance: Format.kilometers(workout.distanceMeters),
                pace: Format.pace(workout.averagePaceSecPerKm),
                time: Format.clock(workout.trainingDuration),
                onSave: { image in
                    showCustomEditor = false
                    customEditorPhoto = nil
                    Task { await finishShareSave(image) }
                },
                onCancel: {
                    showCustomEditor = false
                    customEditorPhoto = nil
                }
            )
        } else {
            Color.clear
                .onAppear { showCustomEditor = false }
        }
    }

    private func detail(
        _ workout: WorkoutRecord,
        viewportHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        let plate = summaryHeight > 1 ? summaryHeight : DetailHeroMetrics.summaryFallback
        let mapBody = max(DetailHeroMetrics.mapFloor, viewportHeight - plate)
        let firstScreen = mapBody + plate
        return VStack(spacing: 0) {
            // Map fills the first screen; the dark plate sits flush on the bottom.
            // Weather floats on the map just above the half-raised avatar.
            ZStack(alignment: .bottom) {
                mapHeader(workout, height: firstScreen + topInset, topInset: topInset)
                    .padding(.top, -topInset)
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: mapBody)
                        .allowsHitTesting(false)
                    summarySheet(workout, overlapsMap: true)
                }
                // Same geometry as the avatar overlay: an avatar-wide leading frame
                // plus the trailing screen inset puts the stack’s left edge on the avatar’s.
                // Missing readings hide the chip so the plate and avatar stay put.
                if hasWeatherInfo(workout) {
                    weatherMapChip(workout)
                        .fixedSize()
                        .frame(width: DetailHeroMetrics.avatar, alignment: .leading)
                        .padding(.trailing, SkyTheme.Spacing.screenInset)
                        .padding(
                            .bottom,
                            plate
                                + SkyTheme.Radius.sheet
                                + DetailHeroMetrics.avatar / 2
                                + DetailHeroMetrics.weatherAboveAvatarGap
                        )
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .allowsHitTesting(false)
                }
            }
            .id(DetailScrollID.top)
            charts(workout, bottomInset: bottomInset)
        }
    }

    /// Map height for share export (plate only, no float gap under the plate).
    private func firstScreenMapHeight(viewportHeight: CGFloat, topInset: CGFloat) -> CGFloat {
        let sheet = summaryHeight > 1 ? summaryHeight : DetailHeroMetrics.summaryFallback
        let body = max(DetailHeroMetrics.mapFloor, viewportHeight - sheet)
        return body + topInset
    }

    /// Hide the chevron once the first below-fold module title enters the viewport;
    /// show it again when that title scrolls fully out (back on the first screen).
    private func updateScrollHintVisibility(offset: CGFloat) {
        let viewportHeight = viewport.height
        guard viewportHeight > 1 else { return }
        let plate = summaryHeight > 1 ? summaryHeight : DetailHeroMetrics.summaryFallback
        let firstScreen = max(DetailHeroMetrics.mapFloor, viewportHeight - plate) + plate
        let moduleGap = SkyTheme.Spacing.section / 2
        let revealOffset = max(0, firstScreen + moduleGap - viewportHeight)
        let shouldShow = offset < revealOffset
        guard shouldShow != showsScrollHint else { return }
        withAnimation(.easeInOut(duration: 0.28)) {
            showsScrollHint = shouldShow
        }
    }

    private func charts(_ workout: WorkoutRecord, bottomInset: CGFloat = 0) -> some View {
        let showRouteModules = workout.sport.detailShowsRouteModules
        // Half of `SkyTheme.Spacing.section` (24 → 12) between detail modules.
        let moduleGap = SkyTheme.Spacing.section / 2
        return VStack(spacing: moduleGap) {
            if showRouteModules {
                DetailSplitsCard(workout: workout)
                    .id(DetailScrollID.splits)
                paceCard(workout)
            }
            if showRouteModules {
                heartCard(workout)
                heartRecoveryCard(workout)
                seriesCard(
                    title: "步频（步/分）",
                    points: WorkoutDetailMath.positive(workout.cadenceSeries),
                    average: TrainingSeriesMath.trainingAverage(workout.cadenceSeries),
                    extremeTitle: "最大",
                    digits: 0,
                    accent: SkyTheme.Color.chartTrack
                )
                seriesCard(
                    title: "步幅（米/步）",
                    points: WorkoutDetailMath.positive(workout.stride),
                    average: TrainingSeriesMath.spanAverage(workout.stride),
                    extremeTitle: "最大",
                    digits: 2,
                    accent: SkyTheme.Color.chartTrack
                )
                seriesCard(
                    title: "功率（瓦）",
                    points: WorkoutDetailMath.positive(workout.power),
                    average: WorkoutDetailMath.mean(workout.power),
                    extremeTitle: "最大",
                    digits: 0,
                    accent: SkyTheme.Color.chartTrack
                )
                seriesCard(
                    title: "垂直振幅（毫米）",
                    points: WorkoutDetailMath.positive(workout.verticalOscillation),
                    average: WorkoutDetailMath.mean(workout.verticalOscillation),
                    extremeTitle: "最大",
                    digits: 0,
                    accent: SkyTheme.Color.chartTrack
                )
                seriesCard(
                    title: "触地时间（毫秒）",
                    points: WorkoutDetailMath.positive(workout.groundContact),
                    average: WorkoutDetailMath.mean(workout.groundContact),
                    extremeTitle: "最大",
                    digits: 0,
                    accent: SkyTheme.Color.chartTrack
                )
                elevationCard(workout)
            } else {
                heartCard(workout)
                heartRecoveryCard(workout)
            }
            // After 爬升 when that module is on the page; otherwise after
            // 心率恢复. White fill continues through the home-indicator band.
            SessionScoreCard(report: AnalysisScore.session(workout))
                .detailModuleBottomBleed(bottomInset)
        }
        // Full-bleed modules: white cards reach the screen edges; titles pin their
        // leading mark to the left edge. Body content keeps its own horizontal inset.
        // No trailing grey pad — the last card’s white bleed covers the screen bottom.
        .padding(.top, moduleGap)
        .frame(maxWidth: .infinity)
        .background(SkyTheme.Color.grouped)
    }

    @ViewBuilder
    private func mapHeader(_ workout: WorkoutRecord, height: CGFloat, topInset: CGFloat) -> some View {
        let plate = summaryHeight > 1 ? summaryHeight : DetailHeroMetrics.summaryFallback
        // Preference height is after `-Radius.sheet` padding; add the radius so the
        // camera / credits clear the drawn card top, not just the layout frame.
        let coveredBottom = plate + SkyTheme.Radius.sheet
        let route = app.routePoints(for: workout)
        if route.count < 2 {
            // Keep the same first-screen height; fill the map plane with the
            // empty-track art instead of an empty MapKit canvas + caption.
            // Clear frame first so scaledToFill cannot widen the scroll content.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background {
                    Image("DetailEmptyTrack")
                        .resizable()
                        .scaledToFill()
                        .accessibilityHidden(true)
                }
                .clipped()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("无轨迹示意")
        } else {
            trackMapHeader(
                route: route,
                height: height,
                topInset: topInset,
                coveredBottom: coveredBottom
            )
        }
    }

    private func trackMapHeader(
        route: [GeoPoint],
        height: CGFloat,
        topInset: CGFloat,
        coveredBottom: CGFloat
    ) -> some View {
        let band = obscuredMapBand(height: height, topInset: topInset, coveredBottom: coveredBottom)
        let kilometers = RouteKilometers.markers(along: route)
        return SkyTrackMap(
            route: route,
            kilometers: kilometers,
            kilometerStyle: .route,
            userName: app.account?.name ?? "",
            userAvatar: app.accountAvatar,
            showsEndpoints: false,
            showsStartEndpoint: true,
            showsEndEndpoint: true,
            endpointSource: route,
            fitSource: route,
            paintsPace: true,
            basemapMode: basemap.mode,
            bottomInset: coveredBottom,
            obscuredTopFraction: band.top,
            obscuredBottomFraction: band.bottom,
            fitToken: fitToken,
            creditBottomInset: coveredBottom,
            refitsOnChange: replayToken == nil,
            replayToken: replayToken,
            onReplayFinished: { replayToken = nil }
        )
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    /// Clear band for the detail camera. Top is the back button’s bottom edge.
    /// Bottom is the drawn summary plate (layout height + sheet overlap).
    /// `SkyTrackMap` fits the route into this band with `RouteBandFit`’s detail
    /// scale (tighter than route-detail 1.2×) and a downward bias toward the card.
    private func obscuredMapBand(
        height: CGFloat,
        topInset: CGFloat,
        coveredBottom: CGFloat
    ) -> (top: Double, bottom: Double) {
        guard height > 1 else { return (0, 0) }
        let toolbarBottom = topInset + SkyTheme.Spacing.related + SkyTheme.Spacing.touchMin
        return (
            max(0, Double(toolbarBottom / height)),
            max(0, Double(coveredBottom / height))
        )
    }

    private func mapButton(system: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .background(SkyTheme.Color.card, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Starry-gray circular tools (same language as the records-list filter).
    /// Top to bottom: 分享 → 路线 → 回到轨迹 → 轨迹回放. Route appears only when
    /// the workout has a usable GPS track. The top of the first button sits on
    /// the screen’s vertical midpoint. It moves up only when the summary card
    /// would otherwise cover it; the back button is a floor. After the user
    /// scrolls by hand, the column collapses to a 5pt leading rail.
    private func detailToolColumn(
        _ workout: WorkoutRecord,
        in geo: GeometryProxy,
        onSaveAsRoute: @escaping () -> Void,
        onFitTrack: @escaping () -> Void,
        onReplayToggle: @escaping () -> Void
    ) -> some View {
        let route = app.routePoints(for: workout)
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let gap = CGFloat(StartMapChrome.toolGap)
        let showRoute = route.count >= 2
        let showFit = route.count >= 2
        let showReplay = route.count >= 2
        let replaying = replayToken != nil
        let count = 1 + (showRoute ? 1 : 0) + (showFit ? 1 : 0) + (showReplay ? 1 : 0)
        let columnHeight = CGFloat(count) * diameter + CGFloat(max(0, count - 1)) * gap
        let floor = topInset + SkyTheme.Spacing.related + SkyTheme.Spacing.touchMin
        let screenBottom = geo.size.height + geo.safeAreaInsets.bottom
        let plate = summaryHeight > 1 ? summaryHeight : DetailHeroMetrics.summaryFallback
        // Clear the drawn card top (layout plate + sheet overlap).
        let cardTop = screenBottom - plate - SkyTheme.Radius.sheet
        // Top edge of the first button = shared 35% line (`StartMapChrome.toolColumnOriginY`).
        let idealTop = CGFloat(StartMapChrome.toolColumnOriginY(screenHeight: ChromeLength(geo.size.height)))
        // Keep at least `related` (8pt) between the tool column and the summary card.
        let top = max(floor, min(idealTop, cardTop - columnHeight - SkyTheme.Spacing.related))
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
                detailToolButton(system: "square.and.arrow.up", label: "分享", hint: "选择首屏、全图或自定义分享图") {
                    showShare = true
                }
                .disabled(exporting)
                if showRoute {
                    detailToolButton(
                        system: "point.topleft.down.to.point.bottomright.curvepath",
                        label: "路线",
                        hint: "将本次训练轨迹保存为路线",
                        action: onSaveAsRoute
                    )
                }
                if showFit {
                    detailToolButton(
                        system: "location.fill",
                        label: "回到轨迹",
                        hint: "重新框住整条轨迹并回到顶部",
                        action: onFitTrack
                    )
                }
                if showReplay {
                    detailToolButton(
                        system: replaying ? "stop.fill" : "play.fill",
                        label: replaying ? "停止回放" : "轨迹回放",
                        hint: replaying ? "停止并恢复完整轨迹" : "从头回放轨迹与公里点",
                        action: onReplayToggle
                    )
                }
            }
        }
        .position(
            x: leftToolsExpanded
                ? CGFloat(StartMapChrome.toolLeading) + diameter / 2
                : CGFloat(StartMapChrome.collapsedRailCenterX),
            y: midY
        )
        .zIndex(2)
    }

    private func startTrackReplay(for workout: WorkoutRecord) {
        let route = app.routePoints(for: workout)
        guard route.count >= 2 else { return }
        withAnimation(.easeInOut(duration: 0.35)) {
            fitToken += 1
        }
        replayToken = (replayToken ?? 0) + 1
    }

    private func stopTrackReplay() {
        replayToken = nil
    }

    private func detailToolButton(
        system: String,
        label: String,
        hint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onStarryGray)
                .frame(
                    width: CGFloat(StartMapChrome.toolDiameter),
                    height: CGFloat(StartMapChrome.toolDiameter)
                )
                .background(SkyTheme.Color.starryGray, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }

    /// Always three equal columns so a lone trailing metric (能量) stays in column one.
    private func metricTriple(
        _ leading: DetailMetric,
        _ middle: DetailMetric? = nil,
        _ trailing: DetailMetric? = nil
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            leading
            if let middle {
                middle
            } else {
                Color.clear.frame(maxWidth: .infinity)
            }
            if let trailing {
                trailing
            } else {
                Color.clear.frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func metricRow(
        _ kinds: [DetailPrimaryMetricKind],
        workout: WorkoutRecord,
        anchorsMileage: Bool
    ) -> some View {
        let cells = kinds.map { kind in
            detailMetric(
                for: kind,
                workout: workout,
                anchorsMileage: anchorsMileage && kind == .distance
            )
        }
        return metricTriple(
            cells[0],
            cells.count > 1 ? cells[1] : nil,
            cells.count > 2 ? cells[2] : nil
        )
    }

    /// Same figure as the summary title (or the distance cell, when energy is the title).
    private func persistentKilometers(_ workout: WorkoutRecord) -> String? {
        guard workout.distanceMeters > 1 else { return nil }
        return Format.kilometers(workout.distanceMeters)
    }

    private func detailMetric(
        for kind: DetailPrimaryMetricKind,
        workout: WorkoutRecord,
        anchorsMileage: Bool = false
    ) -> DetailMetric {
        switch kind {
        case .trainingTime:
            return DetailMetric(label: "训练时间", value: Format.clock(workout.trainingDuration))
        case .elapsedTime:
            return DetailMetric(label: "经过时间", value: Format.clock(workout.elapsedDuration))
        case .distance:
            return DetailMetric(
                label: "距离（公里）",
                value: distanceText(workout),
                anchorsTrackMileage: anchorsMileage
            )
        case .pace:
            return DetailMetric(label: "配速（/公里）", value: Format.pace(workout.averagePaceSecPerKm))
        case .heartRate:
            return DetailMetric(label: "心率（次/分）", value: Format.integer(workout.resolvedAverageHeartRate))
        case .cadence:
            return DetailMetric(label: "步频（步/分）", value: Format.integer(workout.resolvedAverageCadence))
        case .climb:
            return DetailMetric(label: "爬升（米）", value: climbText(workout))
        case .stride:
            return DetailMetric(label: "步幅（米）", value: strideText(workout.averageStrideMeters))
        case .load:
            return DetailMetric(label: "负荷", value: countText(Double(workout.sessionLoad)))
        case .energy:
            return DetailMetric(label: "能量（千卡）", value: countText(workout.energyKilocalories))
        }
    }

    /// Dark summary plate only. Sits flush on the screen bottom when overlapping
    /// the map; scroll hint is a fixed ScrollView overlay (like 返回).
    /// Share export (`overlapsMap: false`) lifts the half-raised avatar above the
    /// card and, when present, lays the weather chip out above that lift so the
    /// share ImageRenderer keeps a circular avatar and a visible weather stack.
    private func summarySheet(
        _ workout: WorkoutRecord,
        overlapsMap: Bool
    ) -> some View {
        let shareWeather = !overlapsMap && hasWeatherInfo(workout)
        let avatarLift = DetailShareLayout.avatarLift
        let bottomPad = DetailHeroMetrics.metricsBottomPad
        let bottomRadius: CGFloat = overlapsMap ? 0 : SkyTheme.Radius.card
        let plate = VStack(alignment: .leading, spacing: 0) {
            summaryHeader(workout, anchorsMileage: overlapsMap)
            Rectangle()
                .fill(Color.white)
                .frame(height: DetailHeroMetrics.summaryDividerHeight)
                .frame(maxWidth: .infinity)
                .padding(.top, DetailHeroMetrics.dateToDividerSpacing)
                .padding(.bottom, DetailHeroMetrics.dividerToMetricsSpacing)
                .accessibilityHidden(true)
            VStack(spacing: DetailHeroMetrics.metricsGap) {
                ForEach(DetailPrimaryMetricKind.rows(in: workout, climbMeters: displayedClimbMeters(workout)), id: \.self) { row in
                    metricRow(row, workout: workout, anchorsMileage: overlapsMap)
                }
            }
            .frame(maxWidth: .infinity)
        }
        // Same horizontal inset on both sides; each metric cell centers its content.
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        // Last metrics row → card bottom edge.
        .padding(.bottom, bottomPad)
        .frame(maxWidth: .infinity, alignment: .center)
        .background {
            UnevenRoundedRectangle(
                topLeadingRadius: SkyTheme.Radius.sheet,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: SkyTheme.Radius.sheet,
                style: .continuous
            )
            .fill(SkyTheme.Color.detailSummary)
            .shadow(color: Color.black.opacity(0.08), radius: 12, y: -2)
        }
        .overlay(alignment: .topTrailing) {
            // Share weather is a sibling above the plate; on-screen weather rides the map.
            profileOverlay(workout, showsWeather: false)
        }
        .padding(.top, overlapsMap ? -(SkyTheme.Radius.sheet) : avatarLift)

        return VStack(alignment: .trailing, spacing: 0) {
            if shareWeather {
                weatherMapChip(workout)
                    .fixedSize()
                    .frame(width: DetailHeroMetrics.avatar, alignment: .leading)
                    .padding(.trailing, SkyTheme.Spacing.screenInset)
                    .padding(.bottom, DetailHeroMetrics.weatherAboveAvatarGap)
            }
            plate
        }
        .background {
            if overlapsMap {
                GeometryReader { geo in
                    Color.clear.preference(key: DetailSummaryHeightKey.self, value: geo.size.height)
                }
            }
        }
        .onPreferenceChange(DetailSummaryHeightKey.self) { height in
            guard overlapsMap, abs(height - summaryHeight) > 0.5 else { return }
            summaryHeight = height
        }
    }

    /// Distance (or energy) title on the left. Its top is 8pt under the card top;
    /// its bottom edge lines up with the nickname. Trailing clearance keeps the
    /// name off the avatar. Date left / place right share the row under the title.
    /// The figure is 38pt in map-track blue (`primary`); the unit stays title3 white.
    private func summaryHeader(_ workout: WorkoutRecord, anchorsMileage: Bool) -> some View {
        let mileageIsTitle = DetailPrimaryMetricKind.titleMetric(for: workout.sport) == .distance
        return VStack(alignment: .leading, spacing: DetailHeroMetrics.titleToDateSpacing) {
            // Number and unit already share a baseline; that line is their bottom edge.
            HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
                summaryTitleLabel(workout)
                    .trackMileageAnchor(anchorsMileage && mileageIsTitle)
                    .layoutPriority(1)
                if let badge = originBadge(workout) {
                    Text(badge)
                        .font(SkyTheme.Font.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(SkyTheme.Color.onRecordTrack)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                profileNameRow
            }
            .padding(.top, DetailHeroMetrics.titleTopPad)
            .padding(.trailing, DetailHeroMetrics.avatar + DetailHeroMetrics.avatarNameGap)

            HStack(alignment: .center, spacing: 8) {
                Text(Format.dateSpan(from: workout.start, to: workout.end))
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hasPlaceInfo(workout) {
                    placeRow(workout)
                }
            }
            .frame(height: DetailHeroMetrics.placeLine)
        }
    }

    /// Distance / energy figure: number is 38pt track blue; unit is title3 white.
    @ViewBuilder
    private func summaryTitleLabel(_ workout: WorkoutRecord) -> some View {
        let title = DetailPrimaryMetricKind.summaryTitle(for: workout)
        Group {
            if let parts = DetailPrimaryMetricKind.summaryTitleParts(for: workout) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(parts.value)
                        .font(.system(size: DetailHeroMetrics.titleValueSize, weight: .bold))
                        .foregroundStyle(SkyTheme.Color.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(parts.unit)
                        .font(SkyTheme.Font.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(SkyTheme.Color.onRecordTrack)
                        .lineLimit(1)
                }
            } else {
                Text(title)
                    .font(SkyTheme.Font.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(SkyTheme.Color.onRecordTrack)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .accessibilityLabel("\(workout.sport.title)，\(title)")
    }

    /// Avatar’s vertical midpoint sits on the card’s top edge (half on the map).
    /// Right inset matches `screenInset`, the same edge as the weather stack.
    /// `showsWeather` remains for call sites that still pass it; share export lays
    /// weather out above the plate instead so the avatar stays a clean circle.
    private func profileOverlay(_ workout: WorkoutRecord, showsWeather: Bool = false) -> some View {
        let diameter = DetailHeroMetrics.avatar
        let inset = SkyTheme.Spacing.screenInset
        return profileAvatar
            .shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                if showsWeather {
                    weatherMapChip(workout)
                        .fixedSize()
                        .frame(width: diameter, alignment: .leading)
                        .alignmentGuide(.top) { dimensions in
                            dimensions[.bottom] + DetailHeroMetrics.weatherAboveAvatarGap
                        }
                }
            }
            .padding(.trailing, inset)
            .offset(y: -diameter / 2)
    }

    /// 72pt avatar. Half sits on the map. Nickname shares the title row’s bottom edge.
    fileprivate enum DetailHeroMetrics {
        static let avatar: CGFloat = DetailShareLayout.avatarDiameter
        /// Gap between the nickname and the avatar.
        static let avatarNameGap: CGFloat = 6
        /// Pad from the card’s drawn top to the distance / energy figure.
        static let titleTopPad: CGFloat = 8
        /// Distance / energy figure → date and place row.
        static let titleToDateSpacing: CGFloat = 4
        /// Summary title figure (公里 / 千卡 number).
        static let titleValueSize: CGFloat = 38
        /// Gap between the weather stack’s bottom and the avatar’s top.
        static let weatherAboveAvatarGap: CGFloat = DetailShareLayout.weatherAboveAvatarGap
        /// Fixed width for weather SF Symbols so values share one left edge.
        static let weatherIconColumn: CGFloat = 14
        /// Primary metrics figure size (was 24; −2 moves into `metricsGap`).
        static let metricsValueSize: CGFloat = 22
        /// Inter-row gap in the primary metrics grid. Gains the 2pt trimmed from
        /// each value (3 rows → 6pt total → +3pt on each of the two gaps).
        static let metricsGap: CGFloat = 9
        /// Last metrics row → card bottom edge.
        static let metricsBottomPad: CGFloat = 16
        /// Date / place row → white hairline.
        static let dateToDividerSpacing: CGFloat = 4
        /// White hairline → first metrics row.
        static let dividerToMetricsSpacing: CGFloat = 4
        /// White hairline thickness.
        static let summaryDividerHeight: CGFloat = 1
        static let placeLine: CGFloat = 18
        static let mapFloor: CGFloat = 240
        /// Plate only before the first height measurement lands.
        static let summaryFallback: CGFloat = 240
    }

    private enum DetailScrollID {
        static let top = "detail-top"
        static let splits = "detail-splits"
    }

    @ViewBuilder
    private var profileNameRow: some View {
        if let name = accountName {
            Text(name)
                // Same size as the title unit（公里 / 千卡）.
                .font(SkyTheme.Font.title3)
                .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(name)
        }
    }

    @ViewBuilder
    private var profileAvatar: some View {
        let diameter = DetailHeroMetrics.avatar
        if app.isLoggedIn {
            AccountAvatarFace(
                name: app.account?.name ?? "",
                image: app.accountAvatar,
                diameter: diameter
            )
        } else {
            ScenicAvatar()
                .frame(width: diameter, height: diameter)
        }
    }

    private var accountName: String? {
        guard app.isLoggedIn else { return nil }
        let name = app.account?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    /// Vertical weather stack on the map. Left-aligned; its left edge lines up
    /// with the avatar’s left edge. Same `detailSummary` fill as the bottom plate.
    /// Icons share a fixed leading column; values share a left-aligned column.
    /// Icon and value share the band color from `WeatherConditionScale`.
    /// Bottom is `weatherAboveAvatarGap` above the avatar. Callers gate on
    /// `hasWeatherInfo` so missing readings never leave an empty plate.
    private func weatherMapChip(_ workout: WorkoutRecord) -> some View {
        let conditions = workout.conditions
        let temperature = conditions?.temperatureCelsius
        let humidity = conditions?.relativeHumidityPercent
        let airIndex = conditions?.airQualityIndex
        let airGrade = conditions?.airQualityGrade
        return VStack(alignment: .leading, spacing: 4) {
            if hasTemperatureReading(temperature) {
                contextItem(
                    system: "thermometer.medium",
                    text: Format.celsius(temperature),
                    label: "气温",
                    color: SkyTheme.Color.weatherReading(
                        WeatherConditionScale.temperatureHex(temperature)
                    )
                )
            }
            if hasHumidityReading(humidity) {
                contextItem(
                    system: "humidity.fill",
                    text: Format.humidity(humidity),
                    label: "湿度",
                    color: SkyTheme.Color.weatherReading(
                        WeatherConditionScale.humidityHex(humidity)
                    )
                )
            }
            if hasAirQualityReading(airIndex) {
                contextItem(
                    system: "aqi.medium",
                    text: Format.airQuality(index: airIndex, grade: airGrade),
                    label: "空气质量",
                    color: SkyTheme.Color.weatherReading(
                        WeatherConditionScale.airQualityHex(index: airIndex)
                    )
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            SkyTheme.Color.detailSummary,
            in: RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private func placeRow(_ workout: WorkoutRecord) -> some View {
        let label = Format.placeLabel(name: workout.startPlace?.name)
        let hasName = label != "—"
        let coords = Format.coordinates(
            latitude: workout.startCoordinate?.latitude,
            longitude: workout.startCoordinate?.longitude
        )
        return HStack(alignment: .center, spacing: 4) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityHidden(true)
            if hasName {
                Text(label)
                    .font(SkyTheme.Font.footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(0)
            }
            if let coords {
                coordinateToggle(coords)
                    .layoutPriority(1)
            }
        }
        .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: DetailHeroMetrics.placeLine)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            {
                if hasName, let coords { return "起点 \(label)，坐标 \(coords)" }
                if hasName { return "起点 \(label)" }
                if let coords { return "起点坐标 \(coords)" }
                return "起点"
            }()
        )
    }

    /// Place name or start coordinates — otherwise the date row stays solo.
    private func hasPlaceInfo(_ workout: WorkoutRecord) -> Bool {
        Format.placeLabel(name: workout.startPlace?.name) != "—"
            || Format.coordinates(
                latitude: workout.startCoordinate?.latitude,
                longitude: workout.startCoordinate?.longitude
            ) != nil
    }

    private func hasWeatherInfo(_ workout: WorkoutRecord) -> Bool {
        let conditions = workout.conditions
        return hasTemperatureReading(conditions?.temperatureCelsius)
            || hasHumidityReading(conditions?.relativeHumidityPercent)
            || hasAirQualityReading(conditions?.airQualityIndex)
    }

    private func hasTemperatureReading(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite
    }

    private func hasHumidityReading(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite && (0...100).contains(value)
    }

    private func hasAirQualityReading(_ index: Int?) -> Bool {
        guard let index else { return false }
        return index >= 0
    }

    private func coordinateToggle(_ coords: String) -> some View {
        Button {
            showsCoordinates = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14, weight: .semibold))
                .opacity(showsCoordinates ? 0 : 1)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .overlay(alignment: .trailing) {
                    if showsCoordinates {
                        Text(coords)
                            .font(SkyTheme.Font.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(SkyTheme.Color.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(SkyTheme.Color.grouped, in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsCoordinates ? "坐标 \(coords)" : "显示坐标")
        .accessibilityHint("点击任意位置后隐藏")
    }

    private func contextItem(system: String, text: String, label: String, color: Color) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Image(systemName: system)
                .font(.system(size: 12, weight: .semibold))
                // Fixed leading column so every SF Symbol left edge and every
                // value left edge stack on the same vertical lines.
                .frame(width: DetailHeroMetrics.weatherIconColumn, alignment: .leading)
                .accessibilityHidden(true)
            Text(text)
                .font(SkyTheme.Font.footnote)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
        }
        // Band color on the dark weather plate (same fill as the summary card).
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(text)")
    }

    private func loadContextIfNeeded() async {
        guard let workout else { return }
        let workoutID = workout.id
        let patch = await WorkoutContext.load(workout)
        app.storeWorkoutContext(
            workoutID: workoutID,
            conditions: patch.conditions,
            startPlace: patch.startPlace
        )
    }

    private func originBadge(_ workout: WorkoutRecord) -> String? {
        switch workout.origin {
        case .apple:
            return nil
        case .sample:
            return "示例数据"
        case .simulated:
            return "本地模拟"
        }
    }

    private func distanceText(_ workout: WorkoutRecord) -> String {
        guard workout.distanceMeters > 1 else { return "—" }
        return Format.kilometers(workout.distanceMeters)
    }

    private func countText(_ value: Double) -> String {
        guard value > 0 else { return "—" }
        return String(Int(value.rounded()))
    }

    private func strideText(_ meters: Double) -> String {
        guard meters > 0 else { return "—" }
        return String(format: "%.2f", meters)
    }

    private func climbText(_ workout: WorkoutRecord) -> String {
        let profile = WorkoutDetailMath.elevationProfile(workout)
        let meters = WorkoutDetailMath.displayedClimb(workout, profile: profile)
        guard profile.points.count >= 2 || meters > 0 else { return "—" }
        return String(Int(meters.rounded()))
    }

    /// Same climb the 爬升 cell shows, so the grid filter and the cell agree.
    private func displayedClimbMeters(_ workout: WorkoutRecord) -> Double {
        WorkoutDetailMath.displayedClimb(workout, profile: WorkoutDetailMath.elevationProfile(workout))
    }

    private func paceCard(_ workout: WorkoutRecord) -> some View {
        let points = WorkoutDetailMath.runningPace(workout.paceSeries)
        let average = workout.averagePaceSecPerKm
        let fastest = WorkoutDetailMath.extreme(points, fastest: true) ?? 0
        return ZoneSeriesCard(
            title: "配速区间（分钟/公里）",
            points: points,
            leadingValue: Format.pace(average),
            leadingRaw: average,
            leadingLabel: "平均",
            trailingValue: Format.pace(fastest),
            trailingRaw: fastest,
            trailingLabel: "最快",
            accent: SkyTheme.Color.Metric.pace,
            bands: WorkoutDetailMath.paceBands(),
            invert: true,
            paintCrossings: true,
            coverSeconds: workout.trainingDuration
        )
    }

    private func heartCard(_ workout: WorkoutRecord) -> some View {
        let points = ZoneDwell.positiveSamples(workout.heartRate)
        let average = workout.resolvedAverageHeartRate
        let peak = WorkoutDetailMath.extreme(points, fastest: false) ?? 0
        return ZoneSeriesCard(
            title: "心率区间（次/分）",
            points: points,
            leadingValue: Format.integer(average),
            leadingRaw: average,
            leadingLabel: "平均",
            trailingValue: Format.integer(peak),
            trailingRaw: peak,
            trailingLabel: "最大",
            accent: SkyTheme.Color.Metric.heartRate,
            bands: WorkoutDetailMath.heartBands,
            invert: false,
            paintCrossings: true
        )
    }

    private func heartRecoveryCard(_ workout: WorkoutRecord) -> some View {
        let reading = HealthSeries.Recovery.reading(HealthSeries.Recovery.displayPoints(for: workout))
        return HeartRateRecoveryCard(
            points: reading.points,
            finish: Format.integer(reading.finish),
            drop: HealthSeries.Recovery.dropText(reading.drop)
        )
    }

    private func seriesCard(
        title: String,
        points: [SeriesPoint],
        average: Double?,
        extremeTitle: String,
        digits: Int,
        accent: Color
    ) -> some View {
        DetailChartCard(
            title: title,
            points: points,
            leadingValue: WorkoutDetailMath.format(average, digits: digits),
            leadingLabel: "平均",
            trailingValue: WorkoutDetailMath.format(WorkoutDetailMath.extreme(points, fastest: false), digits: digits),
            trailingLabel: extremeTitle,
            accent: accent,
            kind: .line,
            valueDigits: digits
        )
    }

    private func elevationCard(_ workout: WorkoutRecord) -> some View {
        let profile = WorkoutDetailMath.elevationProfile(workout)
        let climb = WorkoutDetailMath.displayedClimb(workout, profile: profile)
        let finite = profile.points.map(\.value).filter(\.isFinite)
        let hasLine = WorkoutDetailMath.plotSamples(profile.points).count >= 2
        let climbText = hasLine || climb > 0 ? String(Int(climb.rounded())) : "—"
        let peakText = finite.max().map { String(Int($0.rounded())) } ?? "—"
        return ElevationChartCard(points: profile.points, climb: climbText, peak: peakText)
    }

    @MainActor
    private func export(_ kind: DetailShareKind) async {
        guard let workout, !exporting else { return }
        guard kind != .custom else { return }
        exporting = true
        showShare = false
        defer { exporting = false }
        let width = viewport.width > 1 ? viewport.width : 390
        let viewportHeight = viewport.height > 1 ? viewport.height : 844
        let mapHeight = max(220, firstScreenMapHeight(viewportHeight: viewportHeight, topInset: topInset))
        let shareWeather = hasWeatherInfo(workout)
        let mapOverlap = DetailShareLayout.mapAssembleOverlap(
            hasWeather: shareWeather,
            sheetRadius: SkyTheme.Radius.sheet
        )
        let summary = await DetailShareImage.render(
            summarySheet(workout, overlapsMap: false),
            width: width
        )
        let chartImage = kind == .full
            ? await DetailShareImage.render(charts(workout), width: width, backdrop: UIColor(SkyTheme.Color.grouped))
            : nil
        guard let summary else {
            saveMessage = "图片没有生成"
            return
        }
        if kind == .full, chartImage == nil {
            saveMessage = "图片没有生成"
            return
        }
        guard let map = await DetailShareImage.mapImage(
            route: app.routePoints(for: workout),
            size: CGSize(width: width, height: mapHeight),
            overlap: mapOverlap
        ) else {
            saveMessage = "图片没有生成"
            return
        }
        let image = DetailShareImage.assemble(
            map: map,
            summary: summary,
            charts: chartImage,
            overlap: mapOverlap
        )
        await finishShareSave(image)
    }

    @MainActor
    private func openCustomEditor(_ item: PhotosPickerItem) async {
        defer { customPickerItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let photo = UIImage(data: data)
            else {
                saveMessage = "没有读到这张照片"
                return
            }
            customEditorPhoto = photo
            showCustomEditor = true
        } catch {
            saveMessage = "没有读到这张照片"
        }
    }

    @MainActor
    private func finishShareSave(_ image: UIImage) async {
        switch await DetailPhotoLibrary.save(image) {
        case .saved:
            saveMessage = "已保存到相册"
        case .denied:
            saveMessage = "没有相册权限"
        case .failed:
            saveMessage = "图片没有保存"
        }
    }

    private func missing(viewportHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer()
            Text("找不到这次训练")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .frame(height: viewportHeight)
    }
}

/// Scroll-viewport space shared by the record and route detail pages.
enum TrackMileageSpace {
    static let name = "trackMileageScroll"
    /// Chip appears once the anchored figure’s bottom has left the scroll viewport.
    /// Using the bottom edge covers both the 38pt record title and the shorter route stack.
    static let reveal: CGFloat = 0

    static func shown(anchorMaxY: CGFloat) -> Bool {
        anchorMaxY < reveal
    }
}

struct TrackMileageAnchorKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}

extension View {
    /// Reports this view’s bottom edge in `TrackMileageSpace` while `enabled`.
    @ViewBuilder
    func trackMileageAnchor(_ enabled: Bool = true) -> some View {
        if enabled {
            background {
                GeometryReader { geo in
                    Color.clear.preference(
                        key: TrackMileageAnchorKey.self,
                        value: geo.frame(in: .named(TrackMileageSpace.name)).maxY
                    )
                }
            }
        } else {
            self
        }
    }
}

/// Fixed mileage chip. Same layer as 返回: stays put after the summary figure scrolls away.
struct PersistentTrackMileageChip: View {
    var kilometers: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(kilometers)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(SkyTheme.Color.primary)
                .monospacedDigit()
                .lineLimit(1)
            Text("公里")
                .font(SkyTheme.Font.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SkyTheme.Color.card, in: Capsule())
        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("轨迹里程 \(kilometers) 公里")
    }
}

/// Fixed scroll hint (overlay like the back button). Breathes while more modules sit below.
/// `visible` fades the mark in/out without moving its fixed bottom overlay slot.
/// Custom double-chevron (not SF Symbol) so the drawn tip sits on the layout bottom;
/// pin with `bottomPad` from the physical screen edge (no safe-area inset).
struct DetailScrollHintChevron: View {
    /// Drawn tip → physical screen bottom. Shared by 训练详情 / 路线详情 / 实时页.
    static let bottomPad: CGFloat = 8
    private static let markWidth: CGFloat = 20
    private static let markHeight: CGFloat = 12
    private static let strokeWidth: CGFloat = 2.4

    var visible: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        ScrollHintDoubleChevron(strokeWidth: Self.strokeWidth)
            .stroke(
                SkyTheme.Color.onRecordTrack,
                style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round, lineJoin: .round)
            )
            .frame(width: Self.markWidth, height: Self.markHeight)
            .opacity(visible ? (reduceMotion ? 0.9 : (expanded ? 1 : 0.45)) : 0)
            .scaleEffect(reduceMotion ? 1 : (expanded ? 1.1 : 0.92), anchor: .bottom)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .animation(.easeInOut(duration: 0.28), value: visible)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    expanded = true
                }
            }
    }
}

/// Two open chevrons. The path is inset by half the stroke so the round-joined
/// lower tip’s outer edge lands on the rect’s bottom edge.
private struct ScrollHintDoubleChevron: Shape {
    var strokeWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let half = strokeWidth / 2
        let r = rect.insetBy(dx: half, dy: half)
        let insetX = r.width * 0.06
        let midX = r.midX
        let upperTop = r.minY + r.height * 0.04
        let upperTip = r.minY + r.height * 0.46
        let lowerTop = r.minY + r.height * 0.42
        let lowerTip = r.maxY
        var path = Path()
        path.move(to: CGPoint(x: r.minX + insetX, y: upperTop))
        path.addLine(to: CGPoint(x: midX, y: upperTip))
        path.addLine(to: CGPoint(x: r.maxX - insetX, y: upperTop))
        path.move(to: CGPoint(x: r.minX + insetX, y: lowerTop))
        path.addLine(to: CGPoint(x: midX, y: lowerTip))
        path.addLine(to: CGPoint(x: r.maxX - insetX, y: lowerTop))
        return path
    }
}

/// Value above the label. Units live in the caption inside Chinese parentheses.
/// Figure is title2 (22). An em dash stays secondary.
/// Content is centered in each equal column so the metrics block reads as one unit.
private struct DetailMetric: View {
    var label: String
    var value: String
    var anchorsTrackMileage: Bool = false

    private var missing: Bool { value == "—" }

    var body: some View {
        VStack(alignment: .center, spacing: 2) {
            Text(value)
                .font(.system(size: WorkoutDetailView.DetailHeroMetrics.metricsValueSize, weight: .bold))
                .foregroundStyle(missing ? SkyTheme.Color.onRecordTrackMuted : SkyTheme.Color.onRecordTrack)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Text(label)
                .font(SkyTheme.Font.caption)
                .fontWeight(.medium)
                .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .trackMileageAnchor(anchorsTrackMileage)
        .accessibilityElement(children: .combine)
    }
}

private struct DetailSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Figure with the unit beside it, and the caption underneath. Used by the zone and elevation cards.
private struct MetricHeadline: View {
    var value: String
    var unit: String? = nil
    var label: String
    var color: Color

    private var missing: Bool { value == "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                if let unit, !missing {
                    Text(unit)
                }
            }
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

private enum PaceTrend {
    case faster
    case slower

    /// 箭头表示速度变化，不是配速数字：变快 ↗，变慢 ↘。
    /// 配速秒数变大 = 更慢，因此用从左上到右下的下降箭头。
    /// 颜色：红 = 更快，绿 = 更慢。
    var symbol: String {
        switch self {
        case .faster: return "arrow.up.right"
        case .slower: return "arrow.down.right"
        }
    }

    var color: Color {
        switch self {
        case .faster: return SkyTheme.Color.Metric.heartRate
        case .slower: return SkyTheme.Color.Metric.elevation
        }
    }

    var label: String {
        switch self {
        case .faster: return "更快"
        case .slower: return "更慢"
        }
    }
}

/// Pace arrows compare the rounded seconds already shown in the table.
/// Fastest and slowest tags apply only to full kilometers, and only when they differ.
private struct SplitPaceMarks {
    var trend: [Int: PaceTrend] = [:]
    var tag: [Int: String] = [:]

    static func make(splits: [KilometerSplit]) -> SplitPaceMarks {
        var marks = SplitPaceMarks()
        for index in splits.indices where index > 0 {
            guard let current = displayedSecond(splits[index]),
                  let previous = displayedSecond(splits[index - 1]),
                  current != previous else { continue }
            marks.trend[splits[index].index] = current < previous ? .faster : .slower
        }
        let full = splits.compactMap { split -> (index: Int, second: Int)? in
            guard !split.partial, let second = displayedSecond(split) else { return nil }
            return (split.index, second)
        }
        guard full.count >= 2 else { return marks }
        guard let fastest = full.map(\.second).min(),
              let slowest = full.map(\.second).max(),
              fastest != slowest else { return marks }
        for item in full {
            if item.second == fastest {
                marks.tag[item.index] = "最快"
            } else if item.second == slowest {
                marks.tag[item.index] = "最慢"
            }
        }
        return marks
    }

    private static func displayedSecond(_ split: KilometerSplit) -> Int? {
        let pace = split.paceSecPerKm
        guard pace.isFinite, pace > 0, pace < 3_600 else { return nil }
        return Int(pace.rounded())
    }
}

private struct DetailSplitsCard: View {
    var workout: WorkoutRecord

    @Environment(\.detailShareSnapshot) private var shareSnapshot

    /// One line for the header and every body row. The fastest and slowest
    /// labels sit in a fixed slot to the left of the index, so they do not
    /// change the row height or shift the numbers.
    private static let rowHeight: CGFloat = 36
    private static let columnGap: CGFloat = 2
    private static let separatorBlock: CGFloat = 9
    private static let tagWidth: CGFloat = 30
    /// Gap between the 最快 / 最慢 tag and the lap index.
    private static let tagIndexGap: CGFloat = 8
    private static let paceColumn = 3
    /// Clears the full-bleed wash’s left edge so the tag has breathing room.
    private static var contentInset: CGFloat { SkyTheme.Spacing.cardPadding }

    var body: some View {
        let splits = workout.resolvedSplits
        VStack(alignment: .leading, spacing: 12) {
            DetailSectionTitle(title: "分段信息", trailing: splits.isEmpty ? nil : "每公里")
            if splits.isEmpty {
                Text("这次没有每公里数据")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.contentInset)
                    .padding(.vertical, SkyTheme.Spacing.related)
            } else {
                table(splits)
            }
        }
        .detailCard()
    }

    private func table(_ splits: [KilometerSplit]) -> some View {
        let marks = SplitPaceMarks.make(splits: splits)
        let rowCount = CGFloat(splits.count + 2)
        return GeometryReader { geo in
            let widths = Self.columnWidths(in: geo.size.width - Self.contentInset * 2)
            VStack(spacing: 0) {
                splitRow(
                    ["圈数", "时间", "距离", "配速", "心率", "步频"],
                    widths: widths,
                    header: true
                )
                ForEach(splits) { split in
                    splitRow(
                        [
                            "\(split.index)",
                            split.listedTimeText,
                            split.listedDistanceText,
                            Format.pace(split.paceSecPerKm),
                            Format.integer(split.heartRate),
                            Format.integer(split.cadence)
                        ],
                        widths: widths,
                        trend: marks.trend[split.index],
                        tag: marks.tag[split.index]
                    )
                }
                Rectangle()
                    .fill(SkyTheme.Color.separator)
                    .frame(height: 1)
                    .padding(.horizontal, Self.contentInset)
                    .padding(.vertical, 4)
                splitRow(
                    [
                        "总计",
                        Format.clock(workout.trainingDuration),
                        Format.kilometers(workout.distanceMeters),
                        Format.pace(workout.averagePaceSecPerKm),
                        Format.integer(workout.resolvedAverageHeartRate),
                        Format.integer(workout.resolvedAverageCadence)
                    ],
                    widths: widths
                )
            }
        }
        .frame(height: rowCount * Self.rowHeight + Self.separatorBlock)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Index keeps a fixed slot for 最快 / 最慢. Heart rate and cadence fit three
    /// digits. Whatever remains is split between time and pace.
    private static func columnWidths(in total: CGFloat) -> [CGFloat] {
        let gaps = columnGap * 5
        let index = min(CGFloat(68), max(CGFloat(64), total * 0.20))
        let distance = min(CGFloat(48), max(CGFloat(40), total * 0.14))
        let heart = min(CGFloat(34), max(CGFloat(28), total * 0.10))
        let cadence = heart
        let fixed = index + distance + heart + cadence + gaps
        let free = max(0, total - fixed)
        let time = (free * 0.44 * 100).rounded() / 100
        let pace = max(0, free - time)
        return [index, time, distance, pace, heart, cadence]
    }

    private func splitRow(
        _ cells: [String],
        widths: [CGFloat],
        header: Bool = false,
        trend: PaceTrend? = nil,
        tag: String? = nil
    ) -> some View {
        // Padding then background: wash spans the full card width to the screen edge,
        // while cells keep the content inset so 最快 / 最慢 clear the wash’s left edge.
        HStack(spacing: Self.columnGap) {
            ForEach(Array(cells.enumerated()), id: \.offset) { column, cell in
                splitCell(
                    cell,
                    column: column,
                    width: widths.indices.contains(column) ? widths[column] : 0,
                    header: header,
                    trend: trend,
                    tag: tag
                )
            }
        }
        .padding(.horizontal, Self.contentInset)
        .frame(height: Self.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { rowWash(header ? nil : tag) }
        .accessibilityElement(children: .combine)
    }

    /// Pale frost on the fastest and slowest full kilometers. Full-bleed under the
    /// padded cells so the wash reaches the screen edge.
    /// Share snapshots skip the material: an offscreen blur samples nothing and
    /// paints those rows black in the full-page image.
    @ViewBuilder
    private func rowWash(_ tag: String?) -> some View {
        if let wash = washColor(tag) {
            if shareSnapshot {
                Rectangle()
                    .fill(wash)
                    .accessibilityHidden(true)
            } else {
                Rectangle()
                    .fill(.thinMaterial)
                    .overlay { Rectangle().fill(wash) }
                    .accessibilityHidden(true)
            }
        }
    }

    private func washColor(_ tag: String?) -> Color? {
        switch tag {
        case "最快":
            return SkyTheme.Color.success.opacity(0.28)
        case "最慢":
            return SkyTheme.Color.danger.opacity(0.20)
        default:
            return nil
        }
    }

    @ViewBuilder
    private func splitCell(
        _ cell: String,
        column: Int,
        width: CGFloat,
        header: Bool,
        trend: PaceTrend?,
        tag: String?
    ) -> some View {
        let text = Text(cell)
            .font(SkyTheme.Font.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(color(header: header, column: column, text: cell))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        if column == 0 {
            HStack(spacing: Self.tagIndexGap) {
                Text(header ? "" : (tag ?? ""))
                    .font(SkyTheme.Font.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: Self.tagWidth, alignment: .leading)
                text
            }
            .frame(width: width, height: Self.rowHeight, alignment: .leading)
        } else if column == Self.paceColumn, let trend, !header {
            HStack(alignment: .center, spacing: 2) {
                text
                Image(systemName: trend.symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(trend.color)
                    .accessibilityLabel(trend.label)
            }
            .frame(width: width, height: Self.rowHeight, alignment: .leading)
        } else {
            text
                .frame(width: width, height: Self.rowHeight, alignment: .leading)
        }
    }

    private func color(header: Bool, column: Int, text: String) -> Color {
        if header || text == "—" {
            return SkyTheme.Color.secondary
        }
        if column == Self.paceColumn { return SkyTheme.Color.primary }
        return SkyTheme.Color.ink
    }
}

/// Shared X-axis for detail-page line charts. Labels sit under their grid lines
/// (`centered: false` + top anchor), not in the gaps between ticks.
private enum DetailChartTimeAxis {
    static func marks(desiredCount: Int) -> some AxisContent {
        AxisMarks(values: .automatic(desiredCount: desiredCount)) { value in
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
}

private struct ZoneSeriesCard: View {
    var title: String
    var points: [SeriesPoint]
    var leadingValue: String
    var leadingRaw: Double
    var leadingUnit: String? = nil
    var leadingLabel: String
    var trailingValue: String
    var trailingRaw: Double
    var trailingUnit: String? = nil
    var trailingLabel: String
    var accent: Color
    var bands: [ZoneBand]
    var invert: Bool
    /// A straight segment between two samples can cross several bands.
    /// Split the stroke on the cutoffs for both heart rate and pace.
    var paintCrossings: Bool = false
    /// Moving time the pace bars must add up to. Heart rate leaves this nil.
    var coverSeconds: Double? = nil

    private var samples: [ChartSample] {
        WorkoutDetailMath.plotSamples(points)
    }

    private var showsChart: Bool { samples.count >= 2 }

    private var contentInset: CGFloat { SkyTheme.Spacing.cardPadding }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailSectionTitle(title: title)
            VStack(alignment: .leading, spacing: 12) {
                if leadingValue != "—" || trailingValue != "—" {
                    HStack(alignment: .top, spacing: 8) {
                        MetricHeadline(
                            value: leadingValue,
                            unit: leadingUnit,
                            label: leadingLabel,
                            color: valueColor(leadingRaw)
                        )
                        MetricHeadline(
                            value: trailingValue,
                            unit: trailingUnit,
                            label: trailingLabel,
                            color: valueColor(trailingRaw)
                        )
                    }
                }
                if showsChart {
                    chart
                        .frame(height: 168)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(title)，\(leadingLabel) \(leadingValue)，\(trailingLabel) \(trailingValue)")
                    zoneRows
                } else {
                    Text("这次没有采集到")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, contentInset)
        }
        .detailCard()
    }

    private var zoneRows: some View {
        let shares = WorkoutDetailMath.shares(points: points, bands: bands, covering: coverSeconds)
        return VStack(spacing: SkyTheme.Spacing.related) {
            ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                ZoneShareRow(
                    name: share.name,
                    range: share.range,
                    seconds: share.seconds,
                    fraction: share.fraction,
                    mark: zoneMark(index),
                    label: zoneLabel(index)
                )
            }
        }
    }

    /// Average / peak use the label color of the band that value falls in.
    private func valueColor(_ raw: Double) -> Color {
        guard raw.isFinite, raw > 0, !bands.isEmpty else { return accent }
        if let index = bands.firstIndex(where: { $0.contains(raw) }) {
            return zoneLabel(index)
        }
        if raw < bands[0].lower {
            return zoneLabel(0)
        }
        return zoneLabel(bands.count - 1)
    }

    private func zoneMark(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.marks(forZoneCount: bands.count)
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.base }
        return colors[index]
    }

    private func zoneLabel(_ index: Int) -> Color {
        let colors = SkyTheme.Color.Zone.Label.marks(forZoneCount: bands.count)
        guard colors.indices.contains(index) else { return SkyTheme.Color.Zone.Label.base }
        return colors[index]
    }

    private func color(for name: String) -> Color {
        let index = bands.firstIndex { $0.name == name } ?? 0
        return zoneMark(index)
    }

    private var chart: some View {
        let segments = paintCrossings
            ? WorkoutDetailMath.boundaryZoneSegments(samples: samples, bands: bands)
            : WorkoutDetailMath.zoneSegments(samples: samples, bands: bands)
        let domain = plottedDomain
        return Chart {
            ForEach(segments) { segment in
                ForEach(segment.samples) { sample in
                    LineMark(
                        x: .value("秒", sample.second),
                        y: .value("值", invert ? -sample.value : sample.value),
                        series: .value("段", segment.id)
                    )
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color(for: segment.name))
                }
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: domain)
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .chartXAxis { timeAxis }
        .chartYAxis { valueAxis }
        .chartLegend(.hidden)
    }

    private var xDomain: ClosedRange<Double> {
        let first = samples.first?.second ?? 0
        let last = samples.last?.second ?? 0
        return first...max(first + 1, last)
    }

    private var plottedDomain: ClosedRange<Double> {
        if invert {
            return WorkoutChartMath.paceScale(points).domain
        }
        let values = samples.map(\.value).filter { $0.isFinite && $0 > 0 }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 0.5) : max(abs(high) * 0.08, 1)
        return (low - pad)...(high + pad)
    }

    private var timeAxis: some AxisContent {
        DetailChartTimeAxis.marks(desiredCount: 3)
    }

    private var valueAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.45))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(yText(number))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private func yText(_ number: Double) -> String {
        if invert {
            let label = Format.pace(-number)
            return label == "—" ? "" : label
        }
        return String(Int(number.rounded()))
    }
}

private struct ZoneShareRow: View {
    var name: String
    var range: String
    var seconds: Double
    var fraction: Double
    /// Chart stroke and share-bar fill.
    var mark: Color
    /// Zone name on white. Some marks are too light to read as captions.
    var label: Color

    var body: some View {
        GeometryReader { geo in
            let width = max(0, min(1, fraction.isFinite ? fraction : 0)) * geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SkyTheme.Color.separator.opacity(0.28))
                    .frame(width: geo.size.width, height: geo.size.height)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(mark.opacity(0.35))
                    .frame(width: width, height: geo.size.height)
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
                    // Percent pins to the trailing edge; absolute time sits 2pt to its left.
                    // Percent column is sized to "100%" so absolute times share one left edge across rows.
                    HStack(spacing: 2) {
                        Text(Format.hms(seconds))
                            .foregroundStyle(SkyTheme.Color.secondary)
                        ZStack(alignment: .trailing) {
                            Text("100%")
                                .hidden()
                                .accessibilityHidden(true)
                            Text(percentText)
                        }
                        .foregroundStyle(SkyTheme.Color.ink)
                    }
                    .font(SkyTheme.Font.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(height: 32)
        .accessibilityElement(children: .combine)
    }

    private var percentText: String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

/// Heart rate from the workout end through the next two minutes.
/// The horizontal scale stays 0…2:00 even when the last sample arrives earlier,
/// so a one-minute reading does not stretch across the whole window.
private struct HeartRateRecoveryCard: View {
    var points: [SeriesPoint]
    var finish: String
    var drop: String

    private var samples: [ChartSample] {
        WorkoutDetailMath.plotSamples(points)
    }

    /// Heart rate on the line at 1:00 and 2:00.
    /// A series that stops before 2:00 labels its last sample instead.
    private var minuteMarks: [SeriesPoint] {
        HealthSeries.Recovery.minuteValues(in: points)
    }

    private var showsChart: Bool { samples.count >= 2 }

    private var showsHeadlines: Bool { finish != "—" || drop != "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailSectionTitle(title: "心率恢复（次/分）")
            VStack(alignment: .leading, spacing: 12) {
                if showsHeadlines {
                    HStack(alignment: .top, spacing: 8) {
                        MetricHeadline(value: finish, label: "结束", color: SkyTheme.Color.Metric.heartRate)
                        MetricHeadline(value: drop, label: "下降", color: SkyTheme.Color.Metric.heartRate)
                    }
                }
                if showsChart {
                    chart
                        .frame(height: 168)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(chartLabel)
                } else {
                    Text("这次没有采集到")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .detailCard()
    }

    private var chartLabel: String {
        var parts = ["心率恢复", "结束 \(finish)", "下降 \(drop)"]
        for mark in minuteMarks {
            let bpm = Int(mark.value.rounded())
            if abs(mark.second - 60) < 0.5 {
                parts.append("1 分钟 \(bpm)")
            } else if abs(mark.second - 120) < 0.5 {
                parts.append("2 分钟 \(bpm)")
            } else {
                parts.append("\(Format.clock(mark.second)) \(bpm)")
            }
        }
        return parts.joined(separator: "，")
    }

    private var chart: some View {
        let domain = yDomain
        let marks = minuteMarks
        return Chart {
            ForEach(samples) { sample in
                AreaMark(
                    x: .value("秒", sample.second),
                    yStart: .value("底", domain.lower),
                    yEnd: .value("值", sample.value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            SkyTheme.Color.Metric.heartRate.opacity(0.28),
                            SkyTheme.Color.Metric.heartRate.opacity(0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                LineMark(
                    x: .value("秒", sample.second),
                    y: .value("值", sample.value)
                )
                .interpolationMethod(.linear)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(SkyTheme.Color.Metric.heartRate)
            }
            ForEach(marks) { mark in
                PointMark(
                    x: .value("秒", mark.second),
                    y: .value("值", mark.value)
                )
                .foregroundStyle(SkyTheme.Color.Metric.heartRate)
                .symbolSize(36)
                .annotation(position: .top, alignment: mark.second >= 110 ? .trailing : .center, spacing: 2) {
                    Text(String(Int(mark.value.rounded())))
                        .font(SkyTheme.Font.caption)
                        .fontWeight(.bold)
                        .foregroundStyle(SkyTheme.Color.Metric.heartRate)
                        .monospacedDigit()
                }
            }
        }
        .chartXScale(domain: 0...HealthSeries.Recovery.window)
        .chartYScale(domain: domain.lower...domain.upper)
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .chartXAxis { timeAxis }
        .chartYAxis { valueAxis }
        .chartLegend(.hidden)
    }

    private var yDomain: (lower: Double, upper: Double) {
        let values = points.map(\.value).filter { $0.isFinite && $0 > 0 }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 0.5) : max(abs(high) * 0.08, 1)
        // The minute and last-sample numbers sit above the dots. Extra headroom keeps them in the plot.
        let headroom = minuteMarks.isEmpty ? pad : max(pad, 10)
        return (low - pad, high + headroom)
    }

    private var timeAxis: some AxisContent {
        AxisMarks(values: [0.0, 60.0, 120.0]) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(SkyTheme.Color.separator.opacity(0.55))
            AxisValueLabel(centered: false, anchor: .top, collisionResolution: .truncate) {
                if let second = value.as(Double.self) {
                    Text(Format.clock(second))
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
                    Text(String(Int(number.rounded())))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }
}

private struct ElevationChartCard: View {
    var points: [SeriesPoint]
    var climb: String
    var peak: String

    private var samples: [ChartSample] {
        WorkoutDetailMath.plotSamples(points)
    }

    private var showsChart: Bool { samples.count >= 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailSectionTitle(title: "爬升高度（米）")
            VStack(alignment: .leading, spacing: 12) {
                if climb != "—" || peak != "—" {
                    HStack(alignment: .top, spacing: 8) {
                        MetricHeadline(value: climb, label: "累计爬升", color: SkyTheme.Color.Metric.elevation)
                        MetricHeadline(value: peak, label: "最高海拔", color: SkyTheme.Color.Metric.elevation)
                    }
                }
                if showsChart {
                    chart
                        .frame(height: 168)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("爬升高度，累计爬升 \(climb) 米，最高海拔 \(peak) 米")
                } else {
                    Text("这次没有采集到")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .detailCard()
    }

    private var chart: some View {
        let domain = yDomain
        return Chart(samples) { sample in
            AreaMark(
                x: .value("秒", sample.second),
                yStart: .value("底", domain.lower),
                yEnd: .value("值", sample.value)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [
                        SkyTheme.Color.Metric.elevation.opacity(0.28),
                        SkyTheme.Color.Metric.elevation.opacity(0.04)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            LineMark(
                x: .value("秒", sample.second),
                y: .value("值", sample.value)
            )
            .interpolationMethod(.linear)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .foregroundStyle(SkyTheme.Color.Metric.elevation)
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: domain.lower...domain.upper)
        .chartXAxis { timeAxis }
        .chartYAxis { valueAxis }
        .chartLegend(.hidden)
    }

    private var xDomain: ClosedRange<Double> {
        let first = samples.first?.second ?? 0
        let last = samples.last?.second ?? 0
        return first...max(first + 1, last)
    }

    /// Domain uses every finite sample, not the downsampled curve, so the true peak stays on scale.
    private var yDomain: (lower: Double, upper: Double) {
        let source = points.map(\.value).filter(\.isFinite)
        let values = source.isEmpty ? samples.map(\.value).filter(\.isFinite) : source
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 0.5) : max(abs(high) * 0.08, 1)
        return (low - pad, high + pad)
    }

    private var timeAxis: some AxisContent {
        DetailChartTimeAxis.marks(desiredCount: 3)
    }

    private var valueAxis: some AxisContent {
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

private struct DetailChartCard: View {
    var title: String
    var points: [SeriesPoint]
    var leadingValue: String
    var leadingLabel: String
    var trailingValue: String
    var trailingLabel: String
    /// Average / peak and the chart stroke share this fixed metric color.
    var accent: Color
    var kind: Kind
    var valueDigits: Int = 0

    enum Kind {
        case line
        case pace
        case area
    }

    private var samples: [ChartSample] {
        WorkoutDetailMath.plotSamples(points)
    }

    private var showsChart: Bool { samples.count >= 2 }

    private var showsHeadlines: Bool { leadingValue != "—" || trailingValue != "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailSectionTitle(title: title)
            VStack(alignment: .leading, spacing: 12) {
                if showsHeadlines {
                    HStack(alignment: .top, spacing: 8) {
                        MetricHeadline(
                            value: leadingValue,
                            label: leadingLabel,
                            color: accent
                        )
                        MetricHeadline(
                            value: trailingValue,
                            label: trailingLabel,
                            color: accent
                        )
                    }
                }
                if showsChart {
                    chart
                        .frame(height: 168)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(chartLabel)
                } else {
                    Text("这次没有采集到")
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SkyTheme.Spacing.related)
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .detailCard()
    }

    private var chartLabel: String {
        "\(title)，\(leadingLabel) \(leadingValue)，\(trailingLabel) \(trailingValue)"
    }

    @ViewBuilder
    private var chart: some View {
        let domain = yDomain
        Chart(samples) { sample in
            if kind == .area {
                AreaMark(
                    x: .value("秒", sample.second),
                    yStart: .value("底", domain.lower),
                    yEnd: .value("值", sample.value)
                )
                .foregroundStyle(accent.opacity(0.18))
            }
            LineMark(
                x: .value("秒", sample.second),
                y: .value("值", kind == .pace ? -sample.value : sample.value)
            )
            .interpolationMethod(.linear)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .foregroundStyle(accent)
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: kind == .pace ? paceScale.domain : (domain.lower...domain.upper))
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .chartXAxis { xAxis }
        .chartYAxis { yAxis }
        .chartLegend(.hidden)
    }

    private var xDomain: ClosedRange<Double> {
        let first = samples.first?.second ?? 0
        let last = samples.last?.second ?? 0
        return first...max(first + 1, last)
    }

    private var yDomain: (lower: Double, upper: Double) {
        let values = samples.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let span = high - low
        let pad = span > 0 ? max(span * 0.18, 0.5) : max(abs(high) * 0.08, 1)
        return (low - pad, high + pad)
    }

    private var paceScale: WorkoutChartMath.PaceScale {
        WorkoutChartMath.paceScale(points)
    }

    private var xAxis: some AxisContent {
        DetailChartTimeAxis.marks(desiredCount: 4)
    }

    private var yAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(SkyTheme.Color.separator.opacity(0.55))
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(yText(number))
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private func yText(_ number: Double) -> String {
        if kind == .pace {
            let label = Format.pace(-number)
            return label == "—" ? "" : label
        }
        if valueDigits > 0 {
            return String(format: "%.\(valueDigits)f", number)
        }
        return String(Int(number.rounded()))
    }
}

private struct DetailSectionTitle: View {
    var title: String
    var trailing: String? = nil

    var body: some View {
        // Leading mark sits on the screen edge; title and trailing keep card padding.
        HStack(spacing: SkyTheme.Spacing.related) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(SkyTheme.Color.primary)
                .frame(width: 4, height: 16)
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
                    .padding(.trailing, SkyTheme.Spacing.cardPadding)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

private struct ChartSample: Identifiable {
    var id: Int
    var second: Double
    var value: Double
}

private enum WorkoutDetailMath {
    /// Pace zones from the saved FTPa profile; draft cutoffs when FTPa is unset (`PaceZoneMath`).
    static func paceBands(profile: HeartRateZoneProfile = HeartRateZoneStore.persisted()) -> [ZoneBand] {
        PaceZoneMath.bands(profile)
    }

    /// Heart-rate bands from the saved profile (maxHR / HRR five zones or Friel seven).
    /// Same source as list load and the live heart-zone list.
    static var heartBands: [ZoneBand] {
        HeartRateZoneMath.bands(HeartRateZoneStore.persisted())
    }

    struct ElevationProfile {
        var points: [SeriesPoint]
        var gate: Double
    }

    static func positive(_ points: [SeriesPoint]) -> [SeriesPoint] {
        points.filter { $0.value.isFinite && $0.value > 0 }
    }

    static func runningPace(_ points: [SeriesPoint]) -> [SeriesPoint] {
        points.filter { $0.value.isFinite && $0.value > 0 && $0.value < 3_600 }
    }

    static func mean(_ points: [SeriesPoint]) -> Double? {
        let values = positive(points).map(\.value)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Stored average when the workout recorded one. Otherwise the series mean.
    static func displayAverage(stored: Double, points: [SeriesPoint]) -> Double? {
        if stored > 0 { return stored }
        return mean(points)
    }

    static func extreme(_ points: [SeriesPoint], fastest: Bool) -> Double? {
        let values = positive(points).map(\.value)
        guard !values.isEmpty else { return nil }
        return fastest ? values.min() : values.max()
    }

    static func format(_ value: Double?, digits: Int) -> String {
        guard let value, value > 0, value.isFinite else { return "—" }
        if digits <= 0 { return String(Int(value.rounded())) }
        return String(format: "%.\(digits)f", value)
    }

    /// Time in each band. The body lives on `ZoneDwell` so session load cannot drift from this card.
    static func shares(
        points: [SeriesPoint],
        bands: [ZoneBand],
        covering duration: TimeInterval? = nil
    ) -> [ZoneShare] {
        ZoneDwell.shares(points: points, bands: bands, covering: duration)
    }

    static func elevationProfile(_ workout: WorkoutRecord) -> ElevationProfile {
        let stored = workout.elevation.filter(\.value.isFinite)
        if isMeaningfulElevation(stored.map(\.value)) {
            return ElevationProfile(points: stored, gate: 0.5)
        }
        return ElevationProfile(points: routeElevation(workout), gate: 1)
    }

    static func displayedClimb(_ workout: WorkoutRecord, profile: ElevationProfile) -> Double {
        if workout.elevationGainMeters > 0 { return workout.elevationGainMeters }
        return climbDrop(profile.points, gate: profile.gate).climb
    }

    static func climbDrop(_ points: [SeriesPoint], gate: Double) -> (climb: Double, drop: Double) {
        let ordered = uniqued(points)
        guard ordered.count >= 2 else { return (0, 0) }
        var climb = 0.0
        var drop = 0.0
        for index in 1..<ordered.count {
            let delta = ordered[index].value - ordered[index - 1].value
            if delta > gate {
                climb += delta
            } else if delta < -gate {
                drop -= delta
            }
        }
        return (climb, drop)
    }

    /// Every stored sample. Ingest already caps a series at `HealthSeries.maxPoints` (720).
    /// A caller can still pass `limit`; the minimum and maximum stay on that thinner line.
    static func plotSamples(_ points: [SeriesPoint], limit: Int = WorkoutChartMath.plotLimit) -> [ChartSample] {
        WorkoutChartMath.plotSamples(points, limit: limit).enumerated().map { offset, point in
            ChartSample(id: offset, second: point.second, value: point.value)
        }
    }

    struct ZoneSegment: Identifiable {
        var id: Int
        var name: String
        var samples: [ChartSample]
    }

    /// Contiguous runs of one zone. The boundary sample is repeated so the stroke stays continuous.
    static func zoneSegments(samples: [ChartSample], bands: [ZoneBand]) -> [ZoneSegment] {
        guard let first = samples.first, !bands.isEmpty else { return [] }
        var segments: [ZoneSegment] = []
        var name = zoneName(first.value, bands: bands)
        var current: [ChartSample] = [first]
        var nextSegment = 0
        var nextID = (samples.map(\.id).max() ?? 0) + 1
        for sample in samples.dropFirst() {
            let sampleName = zoneName(sample.value, bands: bands)
            if sampleName != name {
                segments.append(ZoneSegment(id: nextSegment, name: name, samples: current))
                nextSegment += 1
                let bridge = ChartSample(
                    id: nextID,
                    second: current[current.count - 1].second,
                    value: current[current.count - 1].value
                )
                nextID += 1
                name = sampleName
                current = [bridge, sample]
            } else {
                current.append(sample)
            }
        }
        segments.append(ZoneSegment(id: nextSegment, name: name, samples: current))
        return segments
    }

    /// Same zone colors as `zoneSegments`, but the stroke changes color where the
    /// line crosses a cutoff. Heart rate and pace both use this: one segment
    /// between two samples can pass through several bands.
    static func boundaryZoneSegments(samples: [ChartSample], bands: [ZoneBand]) -> [ZoneSegment] {
        guard samples.count >= 2, !bands.isEmpty else {
            return zoneSegments(samples: samples, bands: bands)
        }
        var nextID = (samples.map(\.id).max() ?? 0) + 1
        func mint(_ second: Double, _ value: Double) -> ChartSample {
            defer { nextID += 1 }
            return ChartSample(id: nextID, second: second, value: value)
        }
        var segments: [ZoneSegment] = []
        for index in 1..<samples.count {
            let start = samples[index - 1]
            let end = samples[index]
            var knots: [(second: Double, value: Double)] = [(start.second, start.value)]
            let deltaValue = end.value - start.value
            let deltaTime = end.second - start.second
            if deltaValue != 0 {
                for edge in ZoneDwell.edges(between: start.value, and: end.value, bands: bands) {
                    let t = (edge - start.value) / deltaValue
                    knots.append((start.second + deltaTime * t, edge))
                }
            }
            knots.append((end.second, end.value))
            for knot in 1..<knots.count {
                let left = knots[knot - 1]
                let right = knots[knot]
                let probe = left.value + (right.value - left.value) * 0.5
                let name = zoneName(probe, bands: bands)
                let endSample = mint(right.second, right.value)
                if let last = segments.indices.last, segments[last].name == name {
                    segments[last].samples.append(endSample)
                } else {
                    segments.append(ZoneSegment(
                        id: segments.count,
                        name: name,
                        samples: [mint(left.second, left.value), endSample]
                    ))
                }
            }
        }
        return segments
    }

    private static func zoneName(_ value: Double, bands: [ZoneBand]) -> String {
        if let band = bands.first(where: { $0.contains(value) }) {
            return band.name
        }
        return bands[0].name
    }

    private static func routeElevation(_ workout: WorkoutRecord) -> [SeriesPoint] {
        let route = WorkoutTrackStore.points(for: workout)
        guard route.count >= 2 else { return [] }
        guard isMeaningfulElevation(route.map(\.altitude)) else { return [] }
        if let origin = route.compactMap(\.timestamp).min() {
            let stamped = route.compactMap { point -> SeriesPoint? in
                guard let time = point.timestamp else { return nil }
                return SeriesPoint(second: max(0, time.timeIntervalSince(origin)), value: point.altitude)
            }
            if isMeaningfulElevation(stamped.map(\.value)) {
                return stamped
            }
        }
        let span = max(workout.duration, 1)
        let lastIndex = Double(route.count - 1)
        return route.enumerated().map { index, point in
            SeriesPoint(second: span * Double(index) / lastIndex, value: point.altitude)
        }
    }

    private static func isMeaningfulElevation(_ values: [Double]) -> Bool {
        let finite = values.filter(\.isFinite)
        guard finite.count >= 2, let high = finite.max(), let low = finite.min() else { return false }
        if high - low > 0.4 { return true }
        return high > 1 || low < -1
    }

    private static func uniqued(_ points: [SeriesPoint]) -> [SeriesPoint] {
        var result: [SeriesPoint] = []
        var last = -Double.greatestFiniteMagnitude
        for point in points.sorted(by: { $0.second < $1.second }) {
            guard point.second.isFinite, point.value.isFinite, point.second > last else { continue }
            result.append(point)
            last = point.second
        }
        return result
    }
}

private extension View {
    /// Full-bleed white module. No side margin or rounded frame — the section
    /// title’s leading mark pins to the screen edge; body content adds its own inset.
    func detailCard() -> some View {
        padding(.vertical, SkyTheme.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SkyTheme.Color.card)
    }

    /// Extends the last module’s white fill through the home-indicator inset so
    /// the grouped grey under the charts stack never shows at the screen bottom.
    func detailModuleBottomBleed(_ bottomInset: CGFloat) -> some View {
        padding(.bottom, bottomInset)
            .background(SkyTheme.Color.card)
    }
}

/// SwiftUI turns the interactive pop off once the system back button is hidden.
/// This puts that edge-swipe back without taking over pans that start away from the edge.
struct InteractivePopGestureEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> PopEnablerView {
        let view = PopEnablerView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PopEnablerView, context: Context) {
        view.install()
    }
}

final class PopEnablerView: UIView, UIGestureRecognizerDelegate {
    private weak var pop: UIGestureRecognizer?
    private weak var previousDelegate: UIGestureRecognizerDelegate?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            pop?.delegate = previousDelegate
            pop = nil
            previousDelegate = nil
            return
        }
        install()
        DispatchQueue.main.async { [weak self] in
            self?.install()
        }
    }

    func install() {
        guard window != nil, let navigation = enclosingNavigationController(),
              let gesture = navigation.interactivePopGestureRecognizer else { return }
        if pop !== gesture {
            previousDelegate = gesture.delegate
            pop = gesture
        }
        gesture.isEnabled = true
        gesture.delegate = self
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation = enclosingNavigationController(), navigation.viewControllers.count > 1 else {
            return false
        }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let location = pan.location(in: pan.view)
        guard location.x <= 40 else { return false }
        let velocity = pan.velocity(in: pan.view)
        if abs(velocity.x) < 1, abs(velocity.y) < 1 { return true }
        return velocity.x > 0 && abs(velocity.x) > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: gestureRecognizer.view)
        return point.x <= 40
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
