import SwiftUI
import UIKit

/// Records tab. Month title stays fixed at the top. Sport filter is a left
/// compass tool (same roulette as training), with 全部 prepended. Docked, the
/// tool’s top edge sits on the shared 35% line (`StartMapChrome.toolColumnOriginY`).
struct RecordFeedView: View {
    var isActive: Bool = true
    @Binding var peripheralChromeVisible: Bool

    @EnvironmentObject private var app: PhoneAppState
    @State private var revealedWorkoutID: UUID?
    @State private var pendingDeleteID: UUID?
    /// Month of the card closest to the top of the list. Empty until the first layout sample.
    @State private var monthTitle = ""
    /// Nil is 全部. Applied to the rows on screen; `app.workouts` is left as stored.
    @State private var sportFilter: SportKind?
    @State private var showsMetricHelp = false
    @State private var showSportRoulette = false
    @State private var filterToolFlight: CGFloat = 0
    @State private var rouletteTransitionTask: Task<Void, Never>?
    @State private var leftToolsExpanded = true
    @State private var mergeSelecting = false
    @State private var selectedWorkoutIDs: Set<UUID> = []
    @State private var showMergePreview = false
    @ObservedObject private var basemapCenter = SkyBasemapCenter.shared

    init(
        isActive: Bool = true,
        peripheralChromeVisible: Binding<Bool> = .constant(true)
    ) {
        self.isActive = isActive
        self._peripheralChromeVisible = peripheralChromeVisible
    }

    var body: some View {
        GeometryReader { geo in
            feed
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    if !app.workouts.isEmpty {
                        filterToolChrome(in: geo)
                    }
                }
                .sheet(isPresented: $showMergePreview) {
                    WorkoutMergePreviewView(
                        records: app.workouts.filter { selectedWorkoutIDs.contains($0.id) },
                        onCancel: { showMergePreview = false },
                        onMerged: {
                            showMergePreview = false
                            exitMergeSelection()
                        }
                    )
                    .environmentObject(app)
                }
                .overlay {
                    if showSportRoulette {
                        SportRouletteOverlay(
                            filter: $sportFilter,
                            sports: RecordListFilter.sports(in: app.workouts),
                            screenWidth: geo.size.width,
                            screenHeight: geo.size.height,
                            onDismiss: { closeSportRoulette(animated: true) }
                        )
                        .transition(.opacity)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .task {
            await app.importFromApple()
        }
        .task(id: PlateBackfillKey(ids: app.workouts.map(\.id), tianditu: basemapCenter.mode == .tianditu)) {
            // List cells only read disk/memory plates. Missing ones fill in
            // slowly here so cold launch never opens an MKMapView per card.
            let mapped = app.workouts.filter {
                RecordListThumbnailKind.resolve(routeCount: $0.listThumbnailPointCount) != .swatch
            }
            await RecordMapThumbnails.shared.backfill(
                workouts: mapped,
                size: CGSize(
                    width: RecordListCardLayout.mapWidth,
                    height: RecordListCardLayout.mapHeight
                )
            )
        }
        .alert(
            "删除这条训练记录？",
            isPresented: deleteAlertPresented,
            presenting: pendingDeleteID
        ) { id in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if revealedWorkoutID == id {
                    revealedWorkoutID = nil
                }
                app.deleteWorkout(id: id)
            }
        } message: { _ in
            EmptyView()
        }
        .sheet(isPresented: $showsMetricHelp) {
            RecordMetricHelpSheet()
                .preferredColorScheme(.light)
        }
        .onChange(of: app.workouts.map(\.sport)) { _, sports in
            // Stays mounted when the list is replaced by the empty state, so a
            // cleared log cannot keep a sport that is no longer loaded.
            if let sportFilter, !sports.contains(sportFilter) {
                self.sportFilter = nil
            }
        }
        .onChange(of: app.workouts.isEmpty) { _, empty in
            if empty {
                closeSportRoulette(animated: false)
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                closeSportRoulette(animated: false)
            } else {
                leftToolsExpanded = true
            }
            publishPeripheralChrome()
        }
        .onChange(of: showSportRoulette) { _, _ in
            publishPeripheralChrome()
        }
        .onDisappear {
            rouletteTransitionTask?.cancel()
            rouletteTransitionTask = nil
            showSportRoulette = false
            filterToolFlight = 0
            publishPeripheralChrome()
        }
    }

    private var filterSymbol: String {
        sportFilter?.symbol ?? SportRouletteItem.all.symbol
    }

    private var filterAccessibilityLabel: String {
        sportFilter?.title ?? SportRouletteItem.all.title
    }

    private func filterToolChrome(in geo: GeometryProxy) -> some View {
        // Docked: top edge on the shared 35% line. Flight ends at screen center
        // so the roulette arc midline matches. After scroll, the docked tools
        // collapse to the shared leading grip until tapped open.
        let point = StartMapChrome.filterToolPosition(
            progress: ChromeLength(filterToolFlight),
            screenWidth: ChromeLength(geo.size.width),
            screenHeight: ChromeLength(geo.size.height)
        )
        let flying = filterToolFlight > 0.01
        let showExpanded = leftToolsExpanded || flying || showSportRoulette
        let columnShift = (CGFloat(StartMapChrome.toolDiameter) + CGFloat(StartMapChrome.toolGap)) / 2
        let flightCenter = (flying || showSportRoulette)
            ? CGPoint(x: CGFloat(point.x), y: CGFloat(point.y) + columnShift)
            : nil
        return SkyLeftNavigation(
            expanded: showExpanded,
            screenSize: geo.size,
            toolCount: 2,
            expandedCenter: flightCenter,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            SkyLeftToolButton(
                surface: .list,
                glyph: .symbol(filterSymbol),
                label: filterAccessibilityLabel,
                hint: "筛选运动类型"
            ) {
                if showSportRoulette || filterToolFlight > 0.01 {
                    closeSportRoulette(animated: true)
                } else {
                    openSportRoulette()
                }
            }
            .scaleEffect(1 + CGFloat(SportRouletteGeometry.centerScale - 1) * filterToolFlight)
            .opacity(showSportRoulette ? 0 : 1)
            .disabled(mergeSelecting)

            SkyLeftToolButton(
                surface: .list,
                glyph: .symbol("arrow.triangle.merge"),
                label: "合并"
            ) {
                revealedWorkoutID = nil
                mergeSelecting = true
            }
            .disabled(app.workouts.count < 2 || mergeSelecting)
            .opacity(app.workouts.count < 2 ? 0.4 : 1)
        }
        .zIndex(2)
    }

    private func exitMergeSelection() {
        mergeSelecting = false
        selectedWorkoutIDs = []
    }

    private func toggleMergeSelection(_ id: UUID) {
        if selectedWorkoutIDs.contains(id) {
            selectedWorkoutIDs.remove(id)
        } else if selectedWorkoutIDs.count < WorkoutMerge.selectionLimit {
            selectedWorkoutIDs.insert(id)
        }
    }

    private func publishPeripheralChrome() {
        let next = !isActive || (!showSportRoulette && filterToolFlight < 0.01)
        if peripheralChromeVisible != next {
            peripheralChromeVisible = next
        }
    }

    private func openSportRoulette() {
        rouletteTransitionTask?.cancel()
        rouletteTransitionTask = Task { @MainActor in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                peripheralChromeVisible = false
            }
            withAnimation(.spring(
                response: Double(StartMapChrome.rouletteOpenFly),
                dampingFraction: 0.86
            )) {
                filterToolFlight = 1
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
            filterToolFlight = 0
            publishPeripheralChrome()
            return
        }
        rouletteTransitionTask = Task { @MainActor in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteCloseFade))) {
                showSportRoulette = false
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(
                response: Double(StartMapChrome.rouletteCloseFly),
                dampingFraction: 0.86
            )) {
                filterToolFlight = 0
            }
            let flyNs = UInt64(Double(StartMapChrome.rouletteCloseFly) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: flyNs)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                peripheralChromeVisible = isActive
            }
        }
    }

    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { pendingDeleteID != nil },
            set: { if !$0 { pendingDeleteID = nil } }
        )
    }

    /// Rows on screen. Filtering does not rewrite the stored log.
    private var visibleWorkouts: [WorkoutRecord] {
        RecordListFilter.apply(sportFilter, to: app.workouts)
    }

    /// Newest month first. The span starts on the newest visible workout of that month.
    private var monthSpans: [RecordMonthSpan] {
        Format.recordMonthSpans(dates: visibleWorkouts.map(\.start))
    }

    /// The bar shows this month. Before the list reports a top card, it uses the newest month.
    private var displayedMonthTitle: String {
        if monthSpans.contains(where: { $0.title == monthTitle }) {
            return monthTitle
        }
        return monthSpans.first?.title ?? ""
    }

    @ViewBuilder
    private var feed: some View {
        if app.workouts.isEmpty {
            empty
        } else {
            // Title outside the scroll view: a rubber-band or a fast flick stays below the date.
            VStack(spacing: 0) {
                monthTitleBar
                recordScroll
            }
        }
    }

    /// Sticky month title on the grouped light band. Sport filter lives on the left compass tool.
    /// Merge selection puts the count after the month and 取消 on the trailing edge, above the tab bar.
    private var monthTitleBar: some View {
        SkyTopBar {
            HStack(alignment: .center, spacing: CGFloat(RecordListCardLayout.headerGap)) {
                RecordMonthTitle(title: displayedMonthTitle, compresses: mergeSelecting)
                    .layoutPriority(mergeSelecting ? 0 : 1)
                if mergeSelecting {
                    Text("已选 \(selectedWorkoutIDs.count) 条")
                        .font(SkyTheme.Font.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .layoutPriority(0)
                }
                Spacer(minLength: 0)
                if mergeSelecting {
                    RecordMergeBarButton(
                        title: "预览合并",
                        kind: .primary,
                        enabled: selectedWorkoutIDs.count >= 2
                    ) {
                        showMergePreview = true
                    }
                    .layoutPriority(1)
                    RecordMergeBarButton(title: "取消", kind: .secondary) {
                        exitMergeSelection()
                    }
                    .layoutPriority(1)
                    .accessibilityHint("退出合并模式")
                }
            }
            .padding(.leading, SkyTheme.Spacing.screenInset)
            .padding(.trailing, SkyTheme.Spacing.screenInset)
        }
        .zIndex(1)
    }

    private var recordScroll: some View {
        let workouts = visibleWorkouts
        let spans = monthSpans
        let monthByIndex: [String] = {
            var titles = Array(repeating: "", count: workouts.count)
            for span in spans {
                for index in span.range where titles.indices.contains(index) {
                    titles[index] = span.title
                }
            }
            return titles
        }()
        let entries = RecordFeedList.rows(spans: spans).map { row in
            RecordFeedEntry(id: feedEntryID(row, workouts: workouts), row: row)
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !app.banner.isEmpty {
                    Text(app.banner)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SkyTheme.Spacing.screenInset)
                        .padding(.top, SkyTheme.Spacing.related)
                        .padding(.bottom, SkyTheme.Spacing.related)
                }
                if workouts.isEmpty, let sportFilter {
                    Text("没有\(sportFilter.title)记录")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SkyTheme.Spacing.screenInset)
                }
                ForEach(entries) { entry in
                    switch entry.row {
                    case .monthHeader(let title):
                        RecordMonthSectionLabel(title: title)
                    case .card(let index):
                        let workout = workouts[index]
                        RecordSwipeCard(
                            workout: workout,
                            revealedID: $revealedWorkoutID,
                            selecting: mergeSelecting,
                            selected: selectedWorkoutIDs.contains(workout.id),
                            onToggleSelect: { toggleMergeSelection(workout.id) },
                            onRequestDelete: { pendingDeleteID = workout.id },
                            onExplainMetrics: { showsMetricHelp = true }
                        )
                        .padding(.bottom, SkyTheme.Spacing.related)
                        .background {
                            RecordMonthProbe(title: monthByIndex[index])
                        }
                    }
                }
            }
            .padding(.bottom, SkyTheme.Spacing.related)
        }
        // On the scroll view itself. The month title is the sibling above it, and the
        // top edge effect is applied after this, so neither sits between the list and the refresh task.
        .refreshable {
            await app.importFromApple()
        }
        .coordinateSpace(.named(RecordListSpace.viewport))
        .scrollEdgeEffectStyle(.hard, for: .top)
        // iOS 26 SDK: scrollEdgeEffectHidden(_:for:). Hides the top blur so a card cannot fade out above the list.
        .scrollEdgeEffectHidden(true, for: .top)
        .contentMargins(.top, 0, for: .scrollContent)
        .skyCollapseLeftTools(expanded: $leftToolsExpanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped)
        .onChange(of: app.workouts.map(\.id)) { _, ids in
            if let revealedWorkoutID, !ids.contains(revealedWorkoutID) {
                self.revealedWorkoutID = nil
            }
        }
        .onChange(of: sportFilter) { _, _ in
            revealedWorkoutID = nil
        }
        .onPreferenceChange(RecordMonthAnchorKey.self) { anchors in
            guard let title = RecordMonthTracking.topTitle(among: anchors) else { return }
            if title != monthTitle {
                monthTitle = title
            }
        }
    }

    private var empty: some View {
        VStack(spacing: SkyTheme.Spacing.related) {
            Text("还没有训练记录")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
            Text("完成一次训练，或从 Apple 健康导入后，会出现在这里。")
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .multilineTextAlignment(.center)
            if !app.banner.isEmpty {
                Text(app.banner)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PlateBackfillKey: Hashable {
    var ids: [UUID]
    var tianditu: Bool
}

/// Analysis tab. No page title. Opening the tab still imports from Apple Health once.
struct AnalysisPage: View {
    @EnvironmentObject private var app: PhoneAppState

    var body: some View {
        AnalysisBoard()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SkyTheme.Color.grouped)
            .task {
                await app.importFromApple()
            }
    }
}

/// Fixed month label. The outgoing title fades out while the incoming title fades in, in the same place.
/// Reduce Motion swaps the text with no animation. The opaque bar behind this view stays put.
private struct RecordMonthTitle: View {
    var title: String
    /// Merge selection shares the 48pt bar with the count and two capsules.
    var compresses = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var monthSize: CGFloat = 20
    @State private var front = ""
    @State private var back = ""
    /// Which copy is at full opacity. The other copy is the one fading away.
    @State private var frontOnTop = true

    private var frontText: String { front.isEmpty ? title : front }

    var body: some View {
        ZStack(alignment: .topLeading) {
            line(back, opacity: frontOnTop ? 0 : 1)
            line(frontText, opacity: frontOnTop ? 1 : 0)
        }
        .onAppear {
            if front.isEmpty {
                front = title
            }
        }
        .onChange(of: title) { _, newTitle in
            // The first sample matches the title already on screen. Seed it without a fade.
            guard !front.isEmpty else {
                front = newTitle
                return
            }
            let shown = frontOnTop ? frontText : back
            guard !newTitle.isEmpty, newTitle != shown else { return }
            if reduceMotion || shown.isEmpty {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    front = newTitle
                    back = ""
                    frontOnTop = true
                }
                return
            }
            // Park the new title on the hidden copy, then fade the two copies past each other.
            if frontOnTop {
                back = newTitle
            } else {
                front = newTitle
            }
            withAnimation(.easeInOut(duration: 0.2)) {
                frontOnTop.toggle()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, opacity: Double) -> some View {
        Text(text)
            .font(.system(size: monthSize, weight: .bold))
            .foregroundStyle(SkyTheme.Color.starryGray)
            .lineLimit(1)
            .minimumScaleFactor(compresses ? 0.6 : 1)
            .fixedSize(horizontal: !compresses, vertical: false)
            .opacity(text.isEmpty ? 0 : opacity)
            .accessibilityHidden(true)
    }
}

/// Capsule control for merge selection. Fill and corner stay readable on the
/// grouped bar and on a pictured solar-term wash. Height stays inside the 48pt bar.
private struct RecordMergeBarButton: View {
    enum Kind {
        case primary
        case secondary
    }

    var title: String
    var kind: Kind
    var enabled: Bool = true
    var action: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var capsuleHeight: CGFloat = 32

    private var fittedCapsuleHeight: CGFloat {
        min(max(capsuleHeight, 32), 40)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(SkyTheme.Font.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(height: fittedCapsuleHeight)
                .background(fill, in: Capsule())
                .overlay {
                    if kind == .secondary || !enabled {
                        Capsule()
                            .stroke(SkyTheme.Color.separator, lineWidth: 1)
                    }
                }
                .frame(minHeight: CGFloat(RecordListCardLayout.headerBarHeight))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        switch kind {
        case .primary:
            return enabled ? SkyTheme.Color.onPrimary : SkyTheme.Color.nickname
        case .secondary:
            return SkyTheme.Color.ink
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            return enabled ? SkyTheme.Color.primary : SkyTheme.Color.card
        case .secondary:
            return SkyTheme.Color.card
        }
    }
}

private enum RecordListSpace {
    static let viewport = "recordListViewport"
}

private struct RecordFeedEntry: Identifiable {
    var id: String
    var row: RecordFeedList.Row
}

private func feedEntryID(_ row: RecordFeedList.Row, workouts: [WorkoutRecord]) -> String {
    switch row {
    case .monthHeader(let title):
        return "month-\(title)"
    case .card(let index):
        return workouts[index].id.uuidString
    }
}

/// In-list year-month. One point larger than headline and bold. Sits on the same
/// grouped light band as the sticky top date; leading edge matches the card map.
/// No month probe: the sticky title follows cards only.
private struct RecordMonthSectionLabel: View {
    var title: String
    @ScaledMetric(relativeTo: .headline) private var monthSize: CGFloat = 18

    var body: some View {
        Text(title)
            .font(.system(size: monthSize, weight: .bold))
            .foregroundStyle(SkyTheme.Color.starryGray)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, CGFloat(RecordListCardLayout.monthSectionLeading))
            .padding(.trailing, CGFloat(RecordListCardLayout.monthSectionTrailing))
            .padding(.top, CGFloat(RecordListCardLayout.monthSectionTop))
            .padding(.bottom, CGFloat(RecordListCardLayout.monthSectionBottom))
            .background(SkyTheme.Color.grouped)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RecordMonthAnchorKey: PreferenceKey {
    static var defaultValue: [RecordMonthAnchor] = []

    static func reduce(value: inout [RecordMonthAnchor], nextValue: () -> [RecordMonthAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

/// Reports one card's frame in the list viewport. The scroll view names that space.
private struct RecordMonthProbe: View {
    var title: String

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(RecordListSpace.viewport))
            Color.clear
                .preference(
                    key: RecordMonthAnchorKey.self,
                    value: [RecordMonthAnchor(
                        title: title,
                        minY: Double(frame.minY),
                        maxY: Double(frame.maxY)
                    )]
                )
        }
        .allowsHitTesting(false)
    }
}

private struct RecordSwipeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

/// The trailing delete control. Wider than the 44pt minimum touch target.
private enum RecordSwipeMetrics {
    static let buttonWidth: CGFloat = 72
    static let gap: CGFloat = SkyTheme.Spacing.related
    static var revealed: CGFloat { buttonWidth + gap }
}

/// Slides the record card left to reveal 删除. Releasing the swipe only opens or closes that
/// button. Tapping it asks first. Vertical movement stays with the list, sideways movement
/// stays with the card, and only a still tap opens detail.
private struct RecordSwipeCard: View {
    var workout: WorkoutRecord
    @Binding var revealedID: UUID?
    var selecting: Bool = false
    var selected: Bool = false
    var onToggleSelect: () -> Void = {}
    var onRequestDelete: () -> Void
    var onExplainMetrics: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var suppressNavigation = false
    @State private var deleteArmed = false
    @State private var gestureToken = 0
    @State private var rowHeight: CGFloat = 0
    @State private var dragBase: CGFloat = 0
    @State private var explainFrames: [CGRect] = []

    private var explainSpace: String { "record-explain-\(workout.id.uuidString)" }

    private var snap: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    /// Prefer the measured row; fall back so 删除 is never a zero-height hit target.
    private var deleteHitHeight: CGFloat {
        rowHeight > 0 ? rowHeight : CGFloat(RecordListCardLayout.standardHeight)
    }

    /// Detail, metric help, and merge selection stay live only while this touch is still a tap.
    private var opensDetail: Bool {
        !suppressNavigation && offset == 0
    }

    var body: some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? SkyTheme.Color.ink : SkyTheme.Color.secondary)
                    .accessibilityHidden(true)
            }
            NavigationLink(value: RecordRoute.detail(workout.id)) {
                RecordSummaryCard(
                    workout: workout,
                    explainSpace: explainSpace,
                    onExplainMetrics: onExplainMetrics
                )
            }
            .buttonStyle(.plain)
            .disabled(selecting)
            // Hit testing, not disabled: disabled would fade the card while the finger is down.
            .allowsHitTesting(opensDetail)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selecting, opensDetail { onToggleSelect() }
        }
        .overlay {
            // Above the link, only over load and score, so those taps do not open the record.
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                ForEach(Array(explainFrames.enumerated()), id: \.offset) { _, rect in
                    Color.clear
                        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                        .contentShape(Rectangle())
                        .position(x: rect.midX, y: rect.midY)
                        .onTapGesture {
                            guard opensDetail else { return }
                            if selecting {
                                onToggleSelect()
                            } else {
                                onExplainMetrics()
                            }
                        }
                        .accessibilityHidden(true)
                }
            }
        }
        .coordinateSpace(.named(explainSpace))
        .onPreferenceChange(RecordExplainFramesKey.self) { frames in
            if frames != explainFrames {
                explainFrames = frames
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RecordSwipeHeightKey.self, value: geo.size.height)
            }
        }
        .offset(x: offset)
        .background(alignment: .trailing) {
            deleteButton
        }
        .overlay {
            if offset != 0 {
                // The trailing gap stays free so a tap lands on 删除 instead of closing the card.
                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                    Color.clear
                        .frame(width: RecordSwipeMetrics.revealed)
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .trailing) {
            if deleteArmed {
                Button(action: onRequestDelete) {
                    Color.clear
                        .frame(width: RecordSwipeMetrics.buttonWidth, height: deleteHitHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除")
            }
        }
        .contentShape(Rectangle())
        // One recognizer classifies the touch. Scroll, swipe, and tap never share an outcome.
        .gesture(listGesture)
        .accessibilityAction(named: Text("删除")) {
            onRequestDelete()
        }
        .onPreferenceChange(RecordSwipeHeightKey.self) { height in
            if height > 0, height != rowHeight {
                rowHeight = height
            }
        }
        .onChange(of: revealedID) { _, id in
            guard id != workout.id, offset != 0 else { return }
            close()
        }
        .onChange(of: selecting) { _, isSelecting in
            if isSelecting, offset != 0 {
                close()
            }
        }
    }

    private var deleteButton: some View {
        Text("删除")
            .font(SkyTheme.Font.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(SkyTheme.Color.onPrimary)
            .frame(width: RecordSwipeMetrics.buttonWidth)
            .frame(height: deleteHitHeight)
            .background(SkyTheme.Color.danger)
            .opacity(offset < -4 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var listGesture: RecordListCardGesture {
        RecordListCardGesture(
            swipeEnabled: !selecting,
            excludedTrailingWidth: deleteArmed ? RecordSwipeMetrics.buttonWidth : 0,
            onIntent: { intent in
                guard RecordCardSwipe.shouldSuppressNavigation(for: intent) else { return }
                gestureToken += 1
                suppressNavigation = true
            },
            onSwipeBegan: {
                dragBase = offset
                gestureToken += 1
                deleteArmed = false
                suppressNavigation = true
                revealedID = workout.id
            },
            onSwipeChanged: { translation in
                let next = dragBase + translation
                offset = min(0, max(-RecordSwipeMetrics.revealed, next))
            },
            onSwipeEnded: { translation, velocity in
                let predicted = RecordCardSwipe.predictedTranslation(
                    translation: Double(translation),
                    velocity: Double(velocity)
                )
                let resting = RecordCardSwipe.restingOffset(
                    base: Double(dragBase),
                    translation: Double(translation),
                    predicted: predicted,
                    revealed: Double(RecordSwipeMetrics.revealed)
                )
                // restingOffset only opens or closes the button. It does not delete.
                let open = resting < 0
                withAnimation(snap) {
                    offset = CGFloat(resting)
                }
                if open {
                    revealedID = workout.id
                } else if revealedID == workout.id {
                    revealedID = nil
                }
                // Arm immediately when open. A settle delay used to swallow the first tap on 删除.
                deleteArmed = RecordCardSwipe.deleteControlArmed(open: open, offset: resting)
                if open {
                    suppressNavigation = true
                    return
                }
                restoreDetailAfterTouch()
            },
            onTouchFinished: { _ in
                // A drift can suppress detail and still finish near the start.
                // Restore after lift whenever this closed card already turned the link off.
                guard suppressNavigation, offset == 0 else { return }
                restoreDetailAfterTouch()
            }
        )
    }

    private func restoreDetailAfterTouch() {
        let token = gestureToken
        Task { @MainActor in
            try? await Task.sleep(
                for: .milliseconds(RecordCardSwipe.navigationSuppressionMilliseconds)
            )
            guard token == gestureToken else { return }
            if offset == 0 {
                suppressNavigation = false
            }
        }
    }

    private func close() {
        gestureToken += 1
        withAnimation(snap) { offset = 0 }
        deleteArmed = false
        // Keep the link cold briefly so closing the swipe cannot open detail.
        suppressNavigation = true
        if revealedID == workout.id {
            revealedID = nil
        }
        restoreDetailAfterTouch()
    }
}

/// Horizontal pan for 删除. `shouldBegin` returns false for a vertical or diagonal move,
/// so the recognizer never claims that touch and the list scroll keeps it.
/// When the pan begins, `cancelsTouchesInView` cancels the card's NavigationLink touch so a
/// completed swipe cannot also push the detail page. Trailing 删除 taps are excluded so that
/// cancel does not eat the delete control.
struct RecordDeletePan: UIGestureRecognizerRepresentable {
    /// Merge selection turns the delete pan off. The representable is not a SwiftUI Gesture,
    /// so `gesture(_:including:)` cannot disable it.
    var isEnabled = true
    /// Trailing strip (pt) that must not start this pan — used for the revealed 删除 button.
    var excludedTrailingWidth: CGFloat = 0
    /// When > 0, only the top of the trailing strip is excluded (favorite heart). `0` excludes the full height.
    var excludedTrailingHeight: CGFloat = 0
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        // Cancel the NavigationLink once this pan claims the touch. Leaving touches alive was
        // letting finger-up after a swipe activate the detail push.
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.isEnabled = isEnabled
        context.coordinator.excludedTrailingWidth = excludedTrailingWidth
        context.coordinator.excludedTrailingHeight = excludedTrailingHeight
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
        context.coordinator.excludedTrailingWidth = excludedTrailingWidth
        context.coordinator.excludedTrailingHeight = excludedTrailingHeight
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIPanGestureRecognizer) -> Bool {
        Self.begins(recognizer)
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        let velocity = recognizer.velocity(in: recognizer.view).x
        switch recognizer.state {
        case .began:
            context.coordinator.claimed = true
            onBegan()
            onChanged(translation)
        case .changed:
            guard context.coordinator.claimed else { return }
            onChanged(translation)
        case .ended:
            guard context.coordinator.claimed else { return }
            context.coordinator.claimed = false
            onEnded(translation, velocity)
        case .cancelled:
            guard context.coordinator.claimed else { return }
            context.coordinator.claimed = false
            onEnded(translation, 0)
        default:
            break
        }
    }

    private static func begins(_ recognizer: UIPanGestureRecognizer) -> Bool {
        let translation = recognizer.translation(in: recognizer.view)
        let velocity = recognizer.velocity(in: recognizer.view)
        return RecordCardSwipe.shouldBeginDeletePan(
            translationX: translation.x,
            translationY: translation.y,
            velocityX: velocity.x,
            velocityY: velocity.y
        )
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var claimed = false
        var excludedTrailingWidth: CGFloat = 0
        var excludedTrailingHeight: CGFloat = 0

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            return RecordDeletePan.begins(pan)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            guard excludedTrailingWidth > 0, let view = gestureRecognizer.view else { return true }
            let point = touch.location(in: view)
            guard point.x >= view.bounds.maxX - excludedTrailingWidth else { return true }
            if excludedTrailingHeight > 0, point.y > excludedTrailingHeight {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Declining in `shouldBegin` is what keeps a vertical scroll exclusive.
            // Returning true here lets that scroll proceed while this pan is still undecided.
            true
        }
    }
}

/// Record-list touch gate. It classifies tap, vertical scroll, and sideways swipe
/// before any of those actions run, so one touch cannot open detail and also scroll or swipe.
struct RecordListCardGesture: UIGestureRecognizerRepresentable {
    var swipeEnabled = true
    var excludedTrailingWidth: CGFloat = 0
    var onIntent: (RecordCardSwipe.Intent) -> Void
    var onSwipeBegan: () -> Void
    var onSwipeChanged: (CGFloat) -> Void
    var onSwipeEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void
    var onTouchFinished: (RecordCardSwipe.Intent) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> RecordListCardGestureRecognizer {
        let gesture = RecordListCardGestureRecognizer()
        gesture.delegate = context.coordinator
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
        apply(gesture, coordinator: context.coordinator)
        return gesture
    }

    func updateUIGestureRecognizer(_ recognizer: RecordListCardGestureRecognizer, context: Context) {
        apply(recognizer, coordinator: context.coordinator)
    }

    func handleUIGestureRecognizerAction(
        _ recognizer: RecordListCardGestureRecognizer,
        context: Context
    ) {
        switch recognizer.state {
        case .began:
            context.coordinator.claimedSwipe = true
            onSwipeBegan()
            onSwipeChanged(recognizer.translation.x)
        case .changed:
            guard context.coordinator.claimedSwipe else { return }
            onSwipeChanged(recognizer.translation.x)
        case .ended:
            guard context.coordinator.claimedSwipe else { return }
            context.coordinator.claimedSwipe = false
            onSwipeEnded(recognizer.translation.x, recognizer.velocity.x)
            onTouchFinished(recognizer.intent)
        case .cancelled:
            guard context.coordinator.claimedSwipe else { return }
            context.coordinator.claimedSwipe = false
            onSwipeEnded(recognizer.translation.x, 0)
            onTouchFinished(recognizer.intent)
        default:
            break
        }
    }

    private func apply(_ recognizer: RecordListCardGestureRecognizer, coordinator: Coordinator) {
        recognizer.swipeEnabled = swipeEnabled
        recognizer.excludedTrailingWidth = excludedTrailingWidth
        coordinator.excludedTrailingWidth = excludedTrailingWidth
        recognizer.onIntent = onIntent
        recognizer.onUnclaimedFinish = { intent in
            onTouchFinished(intent)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var claimedSwipe = false
        var excludedTrailingWidth: CGFloat = 0

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            guard excludedTrailingWidth > 0, let view = gestureRecognizer.view else { return true }
            let point = touch.location(in: view)
            return point.x < view.bounds.maxX - excludedTrailingWidth
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let gesture = gestureRecognizer as? RecordListCardGestureRecognizer else {
                return false
            }
            // A claimed swipe owns the touch. Until then, share only with the list pan
            // so a vertical drag can still scroll, and never share with a tap.
            if gesture.claimedSwipe || gesture.intent == .horizontalSwipe {
                return false
            }
            return otherGestureRecognizer is UIPanGestureRecognizer
        }
    }
}

/// Tracks one finger on a record card. Sideways travel past tap slop begins a swipe.
/// Vertical travel stays `.possible` until lift so the list can scroll, then fails
/// without becoming a tap. A lift inside tap slop also fails, which leaves the tap free.
final class RecordListCardGestureRecognizer: UIGestureRecognizer {
    var swipeEnabled = true
    var excludedTrailingWidth: CGFloat = 0
    var onIntent: ((RecordCardSwipe.Intent) -> Void)?
    var onUnclaimedFinish: ((RecordCardSwipe.Intent) -> Void)?

    private(set) var translation = CGPoint.zero
    private(set) var velocity = CGPoint.zero
    private(set) var intent: RecordCardSwipe.Intent = .undecided
    private(set) var claimedSwipe = false

    private var startPoint: CGPoint?
    private var lastPoint: CGPoint?
    private var lastTimestamp: TimeInterval = 0
    private var activeTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // A second finger must not fail an active swipe. Keep tracking the first touch.
        guard activeTouch == nil else { return }
        guard let touch = touches.first, let view else {
            state = .failed
            return
        }
        let point = touch.location(in: view)
        activeTouch = touch
        startPoint = point
        lastPoint = point
        lastTimestamp = touch.timestamp
        translation = .zero
        velocity = .zero
        intent = .undecided
        claimedSwipe = false
        cancelsTouchesInView = false
        state = .possible
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = trackedTouch(in: touches) else { return }
        sample(touch)
        publishIntent(ended: false)
        guard intent == .horizontalSwipe, swipeEnabled else { return }
        if state == .possible {
            claimedSwipe = true
            cancelsTouchesInView = true
            state = .began
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = trackedTouch(in: touches) else { return }
        sample(touch)
        publishIntent(ended: true)
        if claimedSwipe, state == .began || state == .changed {
            state = .ended
            return
        }
        onUnclaimedFinish?(intent)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard trackedTouch(in: touches) != nil else { return }
        if claimedSwipe, state == .began || state == .changed {
            state = .cancelled
            return
        }
        onUnclaimedFinish?(intent)
        state = .failed
    }

    override func reset() {
        super.reset()
        startPoint = nil
        lastPoint = nil
        lastTimestamp = 0
        activeTouch = nil
        translation = .zero
        velocity = .zero
        intent = .undecided
        claimedSwipe = false
        cancelsTouchesInView = false
    }

    private func trackedTouch(in touches: Set<UITouch>) -> UITouch? {
        guard let activeTouch else { return nil }
        return touches.contains(activeTouch) ? activeTouch : nil
    }

    private func sample(_ touch: UITouch) {
        guard let startPoint, let view else { return }
        let point = touch.location(in: view)
        translation = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
        let dt = touch.timestamp - lastTimestamp
        if dt > 0, let lastPoint {
            velocity = CGPoint(
                x: (point.x - lastPoint.x) / CGFloat(dt),
                y: (point.y - lastPoint.y) / CGFloat(dt)
            )
        }
        lastPoint = point
        lastTimestamp = touch.timestamp
    }

    private func publishIntent(ended: Bool) {
        let next = RecordCardSwipe.lockedIntent(
            current: intent,
            translationX: Double(translation.x),
            translationY: Double(translation.y),
            ended: ended
        )
        guard next != intent else { return }
        intent = next
        onIntent?(next)
    }
}
