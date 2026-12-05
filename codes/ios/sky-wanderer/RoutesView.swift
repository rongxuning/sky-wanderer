import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension GPXFile {
    static var types: [UTType] {
        var list: [UTType] = [.xml, .data]
        if let gpx = UTType(filenameExtension: "gpx") {
            list.insert(gpx, at: 0)
        }
        return list
    }
}

struct RoutesLibraryView: View {
    var isActive: Bool = true
    @Binding var peripheralChromeVisible: Bool

    @EnvironmentObject private var app: PhoneAppState
    @EnvironmentObject private var draft: WorkoutDraft
    @State private var importing = false
    @State private var importError: String?
    @State private var revealedRouteID: String?
    @State private var searchExpanded = false
    @State private var searchQuery = ""
    /// Keyboard frame in global coordinates. `.zero` while the keyboard is hidden.
    @State private var keyboardFrame: CGRect = .zero
    /// Drives the UIKit search field’s first responder. Not `@FocusState` —
    /// clipping the field to zero width leaves the system keyboard up otherwise.
    @State private var searchFocused = false
    @State private var leftToolsExpanded = true
    @ObservedObject private var basemapCenter = SkyBasemapCenter.shared
    /// Same Dynamic Type size as the sticky month date on the records list.
    @ScaledMetric(relativeTo: .title3) private var statsSize: CGFloat = 20
    /// Home tab keeps this list and drops the navigation title.
    var embeddedInHome: Bool = false

    init(
        embeddedInHome: Bool = false,
        isActive: Bool = true,
        peripheralChromeVisible: Binding<Bool> = .constant(true)
    ) {
        self.embeddedInHome = embeddedInHome
        self.isActive = isActive
        self._peripheralChromeVisible = peripheralChromeVisible
    }

    private var visibleRoutes: [SavedRoute] {
        RouteListSearch.apply(searchQuery, to: app.importedRoutes)
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if app.importedRoutes.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 0) {
                        routeStatsBar
                        routeList
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Tap or drag the list / empty area to fold search; tools sit in a later overlay so they still receive hits.
            .simultaneousGesture(TapGesture().onEnded {
                guard searchExpanded else { return }
                closeSearch()
            })
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { _ in
                        guard searchExpanded else { return }
                        closeSearch()
                    }
            )
            .overlay(alignment: .topLeading) {
                leftToolsChrome(in: geo)
            }
        }
        // Own the keyboard inset so search chrome can sit 12pt above it.
        .ignoresSafeArea(.keyboard)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationTitle(embeddedInHome ? "" : "路线")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(embeddedInHome ? .hidden : .visible, for: .navigationBar)
        .navigationBarHidden(embeddedInHome)
        .fileImporter(isPresented: $importing, allowedContentTypes: GPXFile.types) { result in
            importFile(result)
        }
        .alert("导入路线", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onChange(of: app.importedRoutes.map(\.id)) { _, ids in
            if let revealedRouteID, !ids.contains(revealedRouteID) {
                self.revealedRouteID = nil
            }
        }
        .onChange(of: searchExpanded) { _, open in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                publishPeripheralChrome()
            }
            if open {
                DispatchQueue.main.async {
                    searchFocused = true
                }
            } else {
                dismissSearchKeyboard()
                searchQuery = ""
            }
        }
        .onChange(of: isActive) { _, active in
            if !active, searchExpanded {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    searchExpanded = false
                }
            } else if !active {
                dismissSearchKeyboard()
            } else {
                leftToolsExpanded = true
            }
            publishPeripheralChrome()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            updateKeyboardFrame(from: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
            updateKeyboardFrame(from: note, hidden: true)
        }
        .onDisappear {
            if searchExpanded {
                searchExpanded = false
            }
            dismissSearchKeyboard()
            publishPeripheralChrome()
        }
        .task(id: RouteListBackfillKey(
            ids: app.importedRoutes.map(\.id),
            tianditu: basemapCenter.mode == .tianditu
        )) {
            await backfillListSupport()
        }
    }

    /// Search above import. Search (first button) top sits on the shared 35% line.
    /// Searching hides import and docks the field 12pt above the keyboard.
    /// After the list scrolls, the column collapses to a 5pt leading rail.
    private func leftToolsChrome(in geo: GeometryProxy) -> some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let gap = CGFloat(StartMapChrome.toolGap)
        let leading = CGFloat(StartMapChrome.toolLeading)
        // Search row: magnifier | field | X. Reserve the trailing circle so the field does not overlap it.
        let fieldWidth = max(120, geo.size.width - leading - diameter - gap - diameter - gap - 24)
        let top = CGFloat(StartMapChrome.routeSearchChromeTop(
            searchExpanded: searchExpanded,
            screenHeight: ChromeLength(geo.size.height),
            keyboardTop: keyboardTopInView(in: geo).map { ChromeLength($0) }
        ))
        let showExpanded = leftToolsExpanded || searchExpanded
        return SkyCollapsibleLeftTools(
            expanded: showExpanded,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            VStack(alignment: .leading, spacing: gap) {
                HStack(spacing: gap) {
                    toolCircleButton(
                        systemName: "magnifyingglass",
                        label: searchExpanded ? "关闭搜索" : "搜索路线"
                    ) {
                        if searchExpanded {
                            closeSearch()
                        } else {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                searchExpanded = true
                            }
                        }
                    }
                    searchField(width: fieldWidth)
                        .frame(width: searchExpanded ? fieldWidth : 0, alignment: .leading)
                        .clipped()
                        .opacity(searchExpanded ? 1 : 0)
                        .allowsHitTesting(searchExpanded)
                    if searchExpanded {
                        Button(action: closeSearch) {
                            Text("X")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(SkyTheme.Color.onPrimary)
                                .frame(width: diameter, height: diameter)
                                .background(SkyTheme.Color.primary, in: Circle())
                                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Circle())
                        .accessibilityLabel("关闭搜索")
                    }
                }
                if !searchExpanded {
                    toolCircleButton(imageName: "RouteImport", label: "导入 GPX") {
                        importing = true
                    }
                }
            }
        }
        .padding(.leading, showExpanded ? leading : 0)
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .zIndex(2)
    }

    /// Keyboard top edge in this geometry’s space. Measured against the global
    /// frame because the hidden home tab bar still shrinks this view’s bottom edge.
    private func keyboardTopInView(in geo: GeometryProxy) -> CGFloat? {
        guard keyboardFrame.height > 1 else { return nil }
        return keyboardFrame.minY - geo.frame(in: .global).minY
    }

    private func updateKeyboardFrame(from note: Notification, hidden: Bool = false) {
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let endFrame: CGRect
        if hidden {
            endFrame = .zero
        } else if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            // Off-screen end frame means the keyboard is dismissing.
            let screenMaxY = UIScreen.main.bounds.maxY
            endFrame = frame.minY >= screenMaxY - 1 ? .zero : frame
        } else {
            return
        }
        withAnimation(.easeOut(duration: duration)) {
            keyboardFrame = endFrame
        }
    }

    /// Other tabs stay mounted; only tuck the home bar while this tab is searching.
    private func publishPeripheralChrome() {
        let next = !isActive || !searchExpanded
        if peripheralChromeVisible != next {
            peripheralChromeVisible = next
        }
    }

    /// Clears the UIKit field’s first responder and endEditing as a backstop.
    private func dismissSearchKeyboard() {
        searchFocused = false
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.endEditing(true)
            }
        }
    }

    private func searchField(width: CGFloat) -> some View {
        RouteListSearchField(
            text: $searchQuery,
            isFocused: $searchFocused
        )
        .padding(.horizontal, 14)
        .frame(width: width, height: CGFloat(StartMapChrome.toolDiameter))
        .background(SkyTheme.Color.recordCard, in: Capsule())
        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        .accessibilityLabel("搜索路线名称")
    }

    private func toolCircleButton(
        systemName: String? = nil,
        imageName: String? = nil,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if let imageName {
                    Image(imageName)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                } else if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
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
    }

    /// One sentence. The floating import control is the only call to action.
    private var emptyState: some View {
        Text("还没有导入的路线")
            .font(SkyTheme.Font.headline)
            .foregroundStyle(SkyTheme.Color.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Sticky counts above the list. Same type size as the records month title.
    private var routeStatsBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text("\(app.importedRoutes.count) 条路线")
                .font(.system(size: statsSize, weight: .bold))
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Text("\(TrainingRouteDraft.usageCount(in: app.workouts)) 次使用")
                .font(.system(size: statsSize, weight: .bold))
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.leading, SkyTheme.Spacing.screenInset)
        .padding(.trailing, SkyTheme.Spacing.screenInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: CGFloat(RecordListCardLayout.headerBarHeight), alignment: .center)
        .background(SkyTheme.Color.grouped, ignoresSafeAreaEdges: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(app.importedRoutes.count) 条路线，\(TrainingRouteDraft.usageCount(in: app.workouts)) 次使用"
        )
        .zIndex(1)
    }

    private var routeList: some View {
        let routes = visibleRoutes
        return ScrollView {
            LazyVStack(spacing: SkyTheme.Spacing.related) {
                if routes.isEmpty {
                    Text("没有匹配的路线")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(routes) { route in
                    RouteSwipeCard(
                        route: route,
                        selected: draft.routeID == route.id,
                        revealedID: $revealedRouteID,
                        onDelete: { delete(route) }
                    )
                }
            }
            .padding(.horizontal, RouteCardLayout.listHorizontalInset)
            .padding(.top, CGFloat(RecordListCardLayout.firstCardGap))
            .padding(.bottom, SkyTheme.Spacing.screenInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollDismissesKeyboard(.immediately)
        .skyCollapseLeftTools(expanded: $leftToolsExpanded)
    }

    /// Folds the search field, clears the query, and resigns the keyboard.
    private func closeSearch() {
        guard searchExpanded else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            searchExpanded = false
        }
    }

    private func delete(_ route: SavedRoute) {
        if draft.routeID == route.id {
            draft.selectFreeRun()
        }
        if revealedRouteID == route.id {
            revealedRouteID = nil
        }
        app.deleteRoute(id: route.id)
    }

    /// Fills missing start regions and map plates away from scroll.
    private func backfillListSupport() async {
        let routes = app.importedRoutes
        for route in routes where route.startRegion == nil {
            guard !Task.isCancelled else { return }
            guard let start = route.points.first else {
                app.storeRouteStartRegion(id: route.id, region: RouteStartRegion(province: nil, city: nil))
                continue
            }
            if let region = await RouteStartRegionLookup.lookup(
                latitude: start.latitude,
                longitude: start.longitude
            ) {
                app.storeRouteStartRegion(id: route.id, region: region)
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        await RouteMapThumbnails.shared.backfill(
            routes: app.importedRoutes,
            size: CGSize(
                width: RouteCardLayout.trackWidth,
                height: RouteCardLayout.trackHeight
            )
        )
    }

    private func importFile(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            importError = "没有打开文件。"
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                importError = "这个文件里没有路线点。"
                return
            }
            let parsed = GPXFile.parse(data)
            guard !parsed.isEmpty else {
                importError = "这个文件里没有路线点。"
                return
            }
            let identifiers = app.addGPXRoutes(parsed, source: data)
            if identifiers.isEmpty {
                importError = "这个文件里没有路线点。"
            }
        }
    }
}

/// UIKit field so resign stays reliable. SwiftUI `TextField` often keeps the
/// system keyboard after the chrome collapses to zero width.
private struct RouteListSearchField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .none
        field.placeholder = "搜索路线"
        field.font = UIFont.preferredFont(forTextStyle: .body)
        field.textColor = UIColor(SkyTheme.Color.ink)
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.clearButtonMode = .whileEditing
        field.delegate = context.coordinator
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingChanged(_:)),
            for: .editingChanged
        )
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityLabel = "搜索路线名称"
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isFocused = $isFocused
        if field.text != text {
            field.text = text
        }
        if isFocused {
            if !field.isFirstResponder {
                DispatchQueue.main.async {
                    // Focus may have been cleared before this runs (close search).
                    guard context.coordinator.isFocused.wrappedValue else { return }
                    _ = field.becomeFirstResponder()
                }
            }
        } else if field.isFirstResponder {
            field.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        var isFocused: Binding<Bool>

        init(text: Binding<String>, isFocused: Binding<Bool>) {
            self.text = text
            self.isFocused = isFocused
        }

        @objc func editingChanged(_ field: UITextField) {
            text.wrappedValue = field.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused.wrappedValue = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            isFocused.wrappedValue = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            isFocused.wrappedValue = false
            return true
        }
    }
}

private struct RouteSwipeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

/// Same reveal width as the record list, so the red 删除 control matches that card.
private enum RouteSwipeMetrics {
    static let buttonWidth: CGFloat = 72
    static let gap: CGFloat = SkyTheme.Spacing.related
    static var revealed: CGFloat { buttonWidth + gap }
}

/// Slides a route card left to reveal 删除. Releasing only opens or closes that button.
/// The pan does not begin for a vertical or diagonal move, so the list scroll keeps that touch.
private struct RouteSwipeCard: View {
    var route: SavedRoute
    var selected: Bool
    @Binding var revealedID: String?
    var onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var suppressNavigation = false
    @State private var deleteArmed = false
    @State private var gestureToken = 0
    @State private var rowHeight: CGFloat = 0
    @State private var dragBase: CGFloat = 0

    private var snap: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        NavigationLink(value: MapRoute.detail(route.id)) {
            RouteSummaryCard(route: route, selected: selected)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!suppressNavigation && offset == 0)
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RouteSwipeHeightKey.self, value: geo.size.height)
            }
        }
        .offset(x: offset)
        .background(alignment: .trailing) {
            deleteButton
        }
        .overlay {
            if offset != 0 {
                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                    Color.clear
                        .frame(width: RouteSwipeMetrics.revealed)
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .trailing) {
            if deleteArmed {
                Color.clear
                    .frame(width: RouteSwipeMetrics.buttonWidth, height: rowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { onDelete() }
                    .accessibilityLabel("删除")
            }
        }
        .contentShape(Rectangle())
        // Attach the representable with gesture(_:). simultaneousGesture would fight the scroll.
        .gesture(deletePan)
        .accessibilityAction(named: Text("删除")) {
            onDelete()
        }
        .onPreferenceChange(RouteSwipeHeightKey.self) { height in
            if height > 0, height != rowHeight {
                rowHeight = height
            }
        }
        .onChange(of: revealedID) { _, id in
            guard id != route.id, offset != 0 else { return }
            close()
        }
    }

    private var deleteButton: some View {
        Text("删除")
            .font(SkyTheme.Font.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(SkyTheme.Color.onPrimary)
            .frame(width: RouteSwipeMetrics.buttonWidth)
            .frame(height: rowHeight > 0 ? rowHeight : nil)
            .background(
                SkyTheme.Color.danger,
                in: RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous)
            )
            .opacity(offset < -4 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var deletePan: RecordDeletePan {
        RecordDeletePan(
            onBegan: {
                dragBase = offset
                gestureToken += 1
                deleteArmed = false
                suppressNavigation = true
                revealedID = route.id
            },
            onChanged: { translation in
                let next = dragBase + translation
                offset = min(0, max(-RouteSwipeMetrics.revealed, next))
            },
            onEnded: { translation, velocity in
                let predicted = RecordCardSwipe.predictedTranslation(
                    translation: Double(translation),
                    velocity: Double(velocity)
                )
                let resting = RecordCardSwipe.restingOffset(
                    base: Double(dragBase),
                    translation: Double(translation),
                    predicted: predicted,
                    revealed: Double(RouteSwipeMetrics.revealed)
                )
                let open = resting < 0
                withAnimation(snap) {
                    offset = CGFloat(resting)
                }
                if open {
                    revealedID = route.id
                } else if revealedID == route.id {
                    revealedID = nil
                }
                let token = gestureToken
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard token == gestureToken else { return }
                    deleteArmed = open && offset != 0
                    if offset == 0 {
                        suppressNavigation = false
                    }
                }
            }
        )
    }

    private func close() {
        withAnimation(snap) { offset = 0 }
        deleteArmed = false
        suppressNavigation = false
        if revealedID == route.id {
            revealedID = nil
        }
    }
}

/// Same measurements as a record card. The track sits in that box and does not add height.
enum RouteCardLayout {
    static let trackWidth: CGFloat = 88
    static let trackHeight: CGFloat = 82
    /// Card height: vertical insets plus the track height.
    static var height: CGFloat { verticalInset * 2 + trackHeight }
    /// Full-bleed list cards match the records list: no side margin, square corners.
    static let corner: CGFloat = 0
    /// Gap from the card to the left and right screen edges.
    static let listHorizontalInset: CGFloat = 0
    /// Padding inside every card edge. Matches the records list inset.
    static let horizontalInset: CGFloat = 10
    static let verticalInset: CGFloat = 10
    /// Space between the left track thumbnail and the text stack.
    static let trackToContent: CGFloat = 20
    static let rowSpacing: CGFloat = 4
}

/// Restarts region and map-plate backfill when the list or basemap changes.
private struct RouteListBackfillKey: Hashable {
    var ids: [String]
    var tianditu: Bool
}

struct RouteSummaryCard: View {
    var route: SavedRoute
    var selected: Bool

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RouteCardLayout.corner, style: .continuous)
    }

    private var startPlaceLabel: String? {
        route.startRegion?.label
    }

    var body: some View {
        HStack(alignment: .center, spacing: RouteCardLayout.trackToContent) {
            if route.points.count >= 2 {
                RouteTrackThumbnail(
                    routeID: route.id,
                    points: route.points,
                    width: RouteCardLayout.trackWidth,
                    height: RouteCardLayout.trackHeight
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: RouteCardLayout.rowSpacing) {
                nameRow
                Text(RouteCardText.imported(route))
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    metric(RouteCardText.distance(route.points), SkyTheme.Color.Metric.distance)
                    metric(RouteCardText.climb(route.points), SkyTheme.Color.Metric.elevation)
                }
                if let startPlaceLabel {
                    Text(startPlaceLabel)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: RouteCardLayout.trackHeight, alignment: .leading)
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, minHeight: RouteCardLayout.height, maxHeight: RouteCardLayout.height, alignment: .leading)
        .clipped()
        .background(SkyTheme.Color.card, in: cardShape)
        .clipShape(cardShape)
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
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(.isButton)
    }

    private var nameRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
            Text(route.name)
                .font(SkyTheme.Font.headline)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SkyTheme.Color.primary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func metric(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(SkyTheme.Font.headline)
            .fontWeight(.bold)
            .foregroundStyle(color)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var accessibilitySummary: String {
        var parts = [
            route.name,
            RouteCardText.imported(route),
            "距离 \(RouteCardText.distance(route.points))",
            "爬升 \(RouteCardText.climb(route.points))"
        ]
        if let startPlaceLabel {
            parts.append(startPlaceLabel)
        }
        if selected {
            parts.append("已用于训练")
        }
        return parts.joined(separator: "，")
    }
}

/// Same card chrome as an imported route. No track: a free run has no planned polyline.
struct FreeRunSummaryCard: View {
    var selected: Bool

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RouteCardLayout.corner, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RouteCardLayout.rowSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
                Text("自由跑")
                    .font(SkyTheme.Font.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.primary)
                        .accessibilityHidden(true)
                }
            }
            Text("不沿已有路线")
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, minHeight: RouteCardLayout.height, maxHeight: RouteCardLayout.height, alignment: .leading)
        .clipped()
        .background(SkyTheme.Color.card, in: cardShape)
        .clipShape(cardShape)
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
        .accessibilityLabel(selected ? "自由跑，不沿已有路线，已用于训练" : "自由跑，不沿已有路线")
        .accessibilityAddTraits(.isButton)
    }
}

private enum RouteCardDate {
    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

private enum RouteCardText {
    static func imported(_ route: SavedRoute) -> String {
        guard let importedAt = route.importedAt else { return "—" }
        return RouteCardDate.string(from: importedAt)
    }

    static func distance(_ points: [GeoPoint]) -> String {
        "\(Format.kilometers(RouteStats.distance(points)))公里"
    }

    static func climb(_ points: [GeoPoint]) -> String {
        "\(Int(RouteStats.ascent(points).rounded()))米"
    }
}

struct RouteDetailView: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var basemap = SkyBasemapCenter.shared

    var routeID: String
    @State private var zoomArmed = false
    @State private var multiplier = 1.0
    @State private var zoomDragBase: Double?
    @State private var fitToken = 0
    @State private var showsKilometerMarkers = false
    @State private var editTarget: RouteFactEditTarget?
    @State private var summaryHeight: CGFloat = 0
    @State private var leftToolsExpanded = true
    @State private var showingCheckpointList = false
    @State private var pendingEditTarget: RouteFactEditTarget?
    @State private var topInset: CGFloat = 0

    private var route: SavedRoute? {
        app.importedRoutes.first { $0.id == routeID }
    }

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            let bottom = geo.safeAreaInsets.bottom
            let screenHeight = geo.size.height + bottom
            ScrollViewReader { proxy in
                ScrollView {
                    if let route {
                        detail(
                            route,
                            viewportHeight: screenHeight,
                            topInset: top,
                            bottomInset: bottom
                        )
                    } else {
                        missing(viewportHeight: screenHeight)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(zoomArmed)
                .ignoresSafeArea(.container, edges: .bottom)
                .skyCollapseLeftTools(expanded: $leftToolsExpanded)
                .background(SkyTheme.Color.grouped)
                .overlay(alignment: .topLeading) {
                    backButton
                        .padding(.leading, SkyTheme.Spacing.screenInset)
                        .padding(.top, SkyTheme.Spacing.related)
                        .zIndex(3)
                }
                .overlay {
                    // Tip → physical bottom = bottomPad, no safe-area inset.
                    if route != nil {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            DetailScrollHintChevron()
                                .padding(.bottom, DetailScrollHintChevron.bottomPad)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(.container, edges: .bottom)
                        .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let route {
                        toolColumn(
                            route,
                            in: geo,
                            onSegments: {
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(RouteDetailScrollID.segments, anchor: .top)
                                }
                            },
                            onLocate: {
                                zoomDragBase = nil
                                zoomArmed = false
                                multiplier = 1
                                fitToken += 1
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(RouteDetailScrollID.top, anchor: .top)
                                }
                            }
                        )
                    }
                }
            }
            .onAppear { topInset = top }
            .onChange(of: top) { _, inset in
                topInset = inset
            }
        }
        .background(SkyTheme.Color.grouped)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .background {
            InteractivePopGestureEnabler()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: routeID) { _, _ in
            multiplier = 1
            zoomArmed = false
            zoomDragBase = nil
            fitToken = 0
            leftToolsExpanded = true
        }
        .onChange(of: basemap.mode) { _, _ in
            multiplier = 1
            zoomArmed = false
            zoomDragBase = nil
            fitToken += 1
        }
        .sheet(item: $editTarget) { target in
            RouteFactEditSheet(routeID: routeID, target: target)
        }
        .sheet(isPresented: $showingCheckpointList, onDismiss: {
            guard let pending = pendingEditTarget else { return }
            pendingEditTarget = nil
            editTarget = pending
        }) {
            RouteCheckpointListSheet(
                routeID: routeID,
                onEdit: { target in
                    pendingEditTarget = target
                },
                onCreate: {
                    pendingEditTarget = .create
                }
            )
            .environmentObject(app)
        }
    }

    private var backButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .background(SkyTheme.Color.card, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回")
    }

    private func detail(
        _ route: SavedRoute,
        viewportHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        let plate = summaryHeight > 1 ? summaryHeight : RouteDetailChrome.summaryFallback
        let mapBody = max(RouteDetailChrome.mapFloor, viewportHeight - plate)
        let firstScreen = mapBody + plate
        let layout = displayedLayout(route)
        return VStack(spacing: 0) {
            // Map fills the first screen; the dark plate sits flush on the bottom
            // (same seating as workout detail — no float gap under the card).
            ZStack(alignment: .bottom) {
                mapHeader(
                    route,
                    layout: layout,
                    height: firstScreen + topInset,
                    topInset: topInset
                )
                .padding(.top, -topInset)
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: mapBody)
                        .allowsHitTesting(false)
                    summarySheet(route, overlapsMap: true)
                }
            }
            .id(RouteDetailScrollID.top)
            modules(route, bottomInset: bottomInset)
        }
    }

    private func displayedLayout(_ route: SavedRoute) -> RouteCheckpointLayout {
        let layout = RouteCheckpoints.layout(waypoints: route.waypoints, points: route.points)
        let marks = layout.marks.map { mark in
            var copy = mark
            copy.name = RouteFacts.markName(mark, route: route)
            return copy
        }
        return RouteCheckpointLayout(marks: marks, segments: layout.segments)
    }

    private func mapHeader(
        _ route: SavedRoute,
        layout: RouteCheckpointLayout,
        height: CGFloat,
        topInset: CGFloat
    ) -> some View {
        let bandTop = topInset + SkyTheme.Spacing.related + SkyTheme.Spacing.touchMin
        // Clear the left tool column (leading + diameter) plus a small gap.
        let toolClearance =
            CGFloat(StartMapChrome.toolLeading)
            + CGFloat(StartMapChrome.toolDiameter)
            + SkyTheme.Spacing.related
        // Preference height is after `-Radius.sheet` padding; the drawn card still
        // extends that radius above the layout frame, so add it back for 1× fit.
        let plate = summaryHeight > 1 ? summaryHeight : RouteDetailChrome.summaryFallback
        let bottomClearance = plate + SkyTheme.Radius.sheet
        return OfflineRouteMap(
            routeID: route.id,
            points: route.points,
            checkpoints: layout.marks,
            showsKilometerMarkers: showsKilometerMarkers,
            zoomMultiplier: multiplier,
            zoomArmed: zoomArmed,
            basemapMode: basemap.mode,
            topContentInset: bandTop,
            leadingContentInset: toolClearance,
            legalBottomInset: bottomClearance,
            fitToken: fitToken,
            onZoomChanged: { value in
                guard !zoomArmed else { return }
                multiplier = value
            },
            onZoomDrag: { phase in
                handleZoomDrag(phase)
            }
        )
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
    }

    /// Dark summary plate only. Sits flush on the screen bottom when overlapping
    /// the map; scroll hint is a fixed ScrollView overlay (like 返回).
    private func summarySheet(
        _ route: SavedRoute,
        overlapsMap: Bool
    ) -> some View {
        let totals = RouteFacts.displayTotals(route)
        let bottomRadius: CGFloat = overlapsMap ? 0 : SkyTheme.Radius.card
        return VStack(alignment: .leading, spacing: RouteSummaryMetrics.metricsGap) {
            HStack(alignment: .bottom, spacing: 12) {
                Text(route.name)
                    .font(SkyTheme.Font.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(SkyTheme.Color.onRecordTrack)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                editModuleButton(label: "编辑总数据", light: true, iconAlignment: .bottom) {
                    editTarget = .totals
                }
            }
            // Two columns × three rows: 导入时间|创建人, 距离|爬升, 最高海拔|下降.
            HStack(alignment: .top, spacing: 10) {
                summaryMetric("导入时间", importTime(route), SkyTheme.Color.onRecordTrack)
                summaryMetric("创建人", route.creatorLabel, SkyTheme.Color.onRecordTrack)
            }
            HStack(alignment: .top, spacing: 10) {
                summaryMetric("距离", routeKilometers(totals.distanceMeters), SkyTheme.Color.primary)
                summaryMetric("爬升", routeMeters(totals.ascentMeters), SkyTheme.Color.Metric.heartRate)
            }
            HStack(alignment: .top, spacing: 10) {
                summaryMetric(
                    "最高海拔",
                    totals.maxElevationMeters.map(routeMeters) ?? "—",
                    SkyTheme.Color.primary
                )
                summaryMetric("下降", routeMeters(totals.descentMeters), SkyTheme.Color.Metric.elevation)
            }
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        // Match training-detail distance figure → card top (~equal spacer ≈ 8pt).
        .padding(.top, RouteSummaryMetrics.titleTopPad)
        .padding(.bottom, RouteSummaryMetrics.metricsBottomPad)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(.top, overlapsMap ? -(SkyTheme.Radius.sheet) : 0)
        .background {
            if overlapsMap {
                GeometryReader { geo in
                    Color.clear.preference(key: RouteSummaryHeightKey.self, value: geo.size.height)
                }
            }
        }
        .onPreferenceChange(RouteSummaryHeightKey.self) { height in
            guard overlapsMap, abs(height - summaryHeight) > 0.5 else { return }
            summaryHeight = height
        }
    }

    /// Keep in sync with `DetailView.DetailHeroMetrics`.
    private enum RouteSummaryMetrics {
        /// Same as training-detail title band top spacer (`SkyTheme.Spacing.related`).
        static let titleTopPad: CGFloat = 8
        /// Match workout-detail primary metrics row gap.
        static let metricsGap: CGFloat = 9
        /// Last metrics row → card bottom edge (same as workout detail).
        static let metricsBottomPad: CGFloat = 16
    }

    private func modules(_ route: SavedRoute, bottomInset: CGFloat) -> some View {
        let gap = SkyTheme.Spacing.section / 2
        return VStack(spacing: gap) {
            segmentsModule(route)
                .id(RouteDetailScrollID.segments)
            elevationModule(route)
                .routeDetailModuleBottomBleed(bottomInset)
        }
        .padding(.top, gap)
        .frame(maxWidth: .infinity)
        .background(SkyTheme.Color.grouped)
    }

    private func segmentsModule(_ route: SavedRoute) -> some View {
        let cards = segmentCards(route)
        return VStack(alignment: .leading, spacing: 12) {
            RouteDetailSectionTitle(title: "分段信息") {
                editModuleButton(label: "编辑分段信息", light: false, iconAlignment: .bottom) {
                    showingCheckpointList = true
                }
            }
            if cards.isEmpty {
                Text("这条路线没有分段点")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    .padding(.vertical, SkyTheme.Spacing.related)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                        if index > 0 {
                            Rectangle()
                                .fill(SkyTheme.Color.separator.opacity(0.45))
                                .frame(height: 1)
                                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                        }
                        segmentBlock(card, route: route)
                    }
                }
            }
        }
        .routeDetailCard()
    }

    private func elevationModule(_ route: SavedRoute) -> some View {
        // Y-axis numbers share the title text's leading edge (card pad + accent + gap).
        let titleTextLeading =
            SkyTheme.Spacing.cardPadding
            + 4
            + SkyTheme.Spacing.related
        return VStack(alignment: .leading, spacing: 12) {
            RouteDetailSectionTitle(title: "海拔信息")
            ElevationProfileChart(route: route)
                .frame(height: RouteDetailChrome.elevationChartHeight)
                .padding(.leading, titleTextLeading)
                .padding(.trailing, SkyTheme.Spacing.cardPadding)
        }
        .routeDetailCard()
    }

    private func segmentBlock(_ card: RouteDetailCard, route: SavedRoute) -> some View {
        Group {
            switch card {
            case .totals:
                EmptyView()
            case .waypoint(let progress):
                let shown = RouteFacts.displayWaypoint(progress, route: route)
                checkpointFacts(
                    shown,
                    timeText: RouteFacts.timeLabel(for: progress, cutoff: shown.cutoff),
                    title: 16,
                    label: 12,
                    value: 15,
                    spacing: 4
                )
            case .finish(let finish):
                let shown = RouteFacts.displayFinish(finish, route: route)
                checkpointFacts(
                    shown,
                    timeText: RouteFacts.cutoffLabel(shown.cutoff),
                    title: 16,
                    label: 12,
                    value: 15,
                    spacing: 4
                )
            }
        }
        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        .contentShape(Rectangle())
        .onTapGesture { openEditor(card) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("编辑这段信息")
    }

    private func segmentCards(_ route: SavedRoute) -> [RouteDetailCard] {
        RouteFacts.cards(for: route).filter { card in
            if case .totals = card { return false }
            return true
        }
    }

    private func openEditor(_ card: RouteDetailCard) {
        switch card {
        case .totals:
            editTarget = .totals
        case .waypoint(let progress):
            editTarget = .waypoint(progress.id)
        case .finish:
            editTarget = .finish
        }
    }

    private func editModuleButton(
        label: String,
        light: Bool,
        iconAlignment: Alignment = .center,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: "pencil")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(light ? SkyTheme.Color.onRecordTrack : SkyTheme.Color.ink)
                .frame(width: 36, height: 36, alignment: iconAlignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func summaryMetric(_ title: String, _ value: String, _ valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(SkyTheme.Font.caption)
                .fontWeight(.medium)
                .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(SkyTheme.Font.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Shared body of a waypoint card and the finish card.
    private func checkpointFacts(
        _ shown: RouteFacts.Waypoint,
        timeText: String,
        title: CGFloat,
        label: CGFloat,
        value: CGFloat,
        spacing: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shown.name)
                    .font(.system(size: title, weight: .bold, design: .rounded))
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Text(timeText)
                    .font(.system(size: value, weight: .bold, design: .rounded))
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: spacing) {
                    factMetric("距离", routeKilometers(shown.segmentDistanceMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                    factMetric("爬升", routeMeters(shown.segmentAscentMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                    factMetric("下降", routeMeters(shown.segmentDescentMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: spacing) {
                    factMetric("累积距离", routeKilometers(shown.cumulativeDistanceMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                    factMetric("累积爬升", routeMeters(shown.cumulativeAscentMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                    factMetric("累积下降", routeMeters(shown.cumulativeDescentMeters), SkyTheme.Color.ink, label: label, valueSize: value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func factMetric(
        _ title: String,
        _ value: String,
        _ valueColor: Color,
        label: CGFloat,
        valueSize: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: label, weight: .medium, design: .rounded))
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: valueSize, weight: .bold, design: .rounded))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var zoomScaleText: String {
        String(format: "%.1f", multiplier) + "\u{2060}×"
    }

    private func zoomScaleLine(height: CGFloat) -> some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        return ZStack {
            Capsule()
                .fill(SkyTheme.Color.primary)
                .frame(width: 2, height: height)
            Text(zoomScaleText)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: true)
                .foregroundStyle(SkyTheme.Color.onStarryGray)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(SkyTheme.Color.starryGray.opacity(0.94), in: Capsule())
                .fixedSize(horizontal: true, vertical: true)
        }
        .frame(width: diameter, height: height)
        .contentShape(Rectangle())
        .gesture(zoomSlide)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("缩放倍数")
        .accessibilityValue(String(format: "%.1f倍", multiplier))
        .accessibilityHint("上下滑动调整比例")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                multiplier = min(16, multiplier * 1.25)
            case .decrement:
                multiplier = max(0.4, multiplier / 1.25)
            @unknown default:
                break
            }
        }
    }

    private var zoomSlide: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if zoomDragBase == nil {
                    handleZoomDrag(.began)
                }
                handleZoomDrag(.changed(value.translation.height))
            }
            .onEnded { _ in
                handleZoomDrag(.ended)
            }
    }

    private func toolColumn(
        _ route: SavedRoute,
        in geo: GeometryProxy,
        onSegments: @escaping () -> Void,
        onLocate: @escaping () -> Void
    ) -> some View {
        let markerCount = RouteKilometers.markers(along: route.points).count
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let gap = CGFloat(StartMapChrome.toolGap)
        let extraHint: CGFloat = (showsKilometerMarkers && markerCount == 0) ? 22 + gap : 0
        let floor = topInset + SkyTheme.Spacing.related + SkyTheme.Spacing.touchMin
        let screenBottom = geo.size.height + geo.safeAreaInsets.bottom
        let plate = summaryHeight > 1 ? summaryHeight : RouteDetailChrome.summaryFallback
        // Clear the drawn card top (layout plate + sheet overlap). Same seating as workout detail.
        let cardTop = screenBottom - plate - SkyTheme.Radius.sheet
        let band = cardTop - SkyTheme.Spacing.related - floor
        let fixedHeight = CGFloat(4) * diameter + CGFloat(3) * gap + extraHint
        let sliderHeight = zoomArmed
            ? min(RouteDetailChrome.zoomTrackHeight, max(RouteDetailChrome.zoomTrackMinHeight, band - fixedHeight - gap))
            : 0
        let extraZoom: CGFloat = zoomArmed ? sliderHeight + gap : 0
        let columnHeight = fixedHeight + extraZoom
        // First tool button top on the shared 35% line (same as workout detail /
        // `StartMapChrome.toolColumnOriginY`); optional chrome above it shifts the column up.
        let aboveFirstButton = extraZoom + extraHint
        let idealFirstButtonTop = CGFloat(
            StartMapChrome.toolColumnOriginY(screenHeight: ChromeLength(geo.size.height))
        )
        let idealTop = idealFirstButtonTop - aboveFirstButton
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
                if zoomArmed {
                    zoomScaleLine(height: sliderHeight)
                }
                if showsKilometerMarkers, markerCount == 0 {
                    Text("不足 1 公里，没有路程点")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(SkyTheme.Color.onStarryGray)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(SkyTheme.Color.starryGray.opacity(0.94), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }
                toolButton(
                    system: "plus.magnifyingglass",
                    label: "缩放",
                    hint: zoomArmed ? "再点一次结束滑动" : "点按后上下滑动调整比例",
                    active: zoomArmed,
                    title: zoomArmed ? nil : zoomScaleText
                ) {
                    zoomDragBase = nil
                    zoomArmed.toggle()
                }
                .accessibilityValue(String(format: "%.1f倍", multiplier))
                toolButton(
                    system: "list.number",
                    label: "分段信息",
                    hint: "查看检查点分段",
                    active: false
                ) {
                    onSegments()
                }
                toolButton(
                    system: showsKilometerMarkers ? "smallcircle.filled.circle.fill" : "smallcircle.filled.circle",
                    label: "路程点",
                    hint: "沿路线显示每公里的标记",
                    active: showsKilometerMarkers
                ) {
                    showsKilometerMarkers.toggle()
                }
                .accessibilityValue(kilometerValue(markerCount))
                toolButton(
                    system: "location.viewfinder",
                    label: "定位",
                    hint: "回到顶部并重新框住整条轨迹",
                    active: false
                ) {
                    onLocate()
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

    private func kilometerValue(_ markerCount: Int) -> String {
        guard showsKilometerMarkers else { return "未显示" }
        if markerCount == 0 { return "不足 1 公里，没有路程点" }
        return "已显示"
    }

    private func toolButton(
        system: String,
        label: String,
        hint: String,
        active: Bool,
        title: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let foreground = active ? SkyTheme.Color.onPrimary : SkyTheme.Color.onStarryGray
        let fill = active ? SkyTheme.Color.primary : SkyTheme.Color.starryGray
        return Button(action: action) {
            Group {
                if let title {
                    Text(title)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .allowsTightening(true)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Image(systemName: system)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .foregroundStyle(foreground)
            .frame(width: diameter, height: diameter)
            .background(fill, in: Circle())
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func handleZoomDrag(_ phase: ZoomDragPhase) {
        switch phase {
        case .began:
            zoomDragBase = multiplier
        case .changed(let translation):
            let base = zoomDragBase ?? multiplier
            let scale = exp(Double(-translation) / 280)
            multiplier = min(16, max(0.4, base * scale))
        case .ended:
            zoomDragBase = nil
        }
    }

    private func missing(viewportHeight: CGFloat) -> some View {
        VStack(spacing: 12) {
            Text("这条路线不在了")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.secondary)
            Button("返回") { dismiss() }
                .font(SkyTheme.Font.body)
                .fontWeight(.bold)
        }
        .frame(maxWidth: .infinity)
        .frame(height: viewportHeight)
    }
}

private enum RouteDetailScrollID {
    static let top = "route-detail-top"
    static let segments = "route-detail-segments"
}

private enum RouteDetailChrome {
    static let mapFloor: CGFloat = 240
    /// Plate only before the first height measurement lands (flush card, no float gap).
    static let summaryFallback: CGFloat = 240
    /// Curve + checkpoint callout band + distance axis.
    static let elevationChartHeight: CGFloat = 280
    /// Armed zoom track. Shrinks toward the minimum on short screens so the tool column stays above the card.
    static let zoomTrackHeight: CGFloat = 128
    static let zoomTrackMinHeight: CGFloat = 64
}

private struct RouteSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RouteDetailSectionTitle<Accessory: View>: View {
    var title: String
    var trailing: String? = nil
    @ViewBuilder var accessory: () -> Accessory

    init(
        title: String,
        trailing: String? = nil,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self.title = title
        self.trailing = trailing
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: SkyTheme.Spacing.related) {
            HStack(alignment: .center, spacing: SkyTheme.Spacing.related) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(SkyTheme.Color.primary)
                    .frame(width: 4, height: 16)
                Text(title)
                    .font(SkyTheme.Font.title3)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
            accessory()
                .padding(.trailing, SkyTheme.Spacing.cardPadding)
        }
        .padding(.leading, SkyTheme.Spacing.cardPadding)
        .accessibilityAddTraits(.isHeader)
    }
}

extension RouteDetailSectionTitle where Accessory == EmptyView {
    init(title: String, trailing: String? = nil) {
        self.init(title: title, trailing: trailing) { EmptyView() }
    }
}

private extension View {
    func routeDetailCard() -> some View {
        padding(.vertical, SkyTheme.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SkyTheme.Color.card)
    }

    func routeDetailModuleBottomBleed(_ bottomInset: CGFloat) -> some View {
        padding(.bottom, bottomInset)
            .background(SkyTheme.Color.card)
    }
}

private struct PlotWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ElevationProfileChart: View {
    var route: SavedRoute
    @State private var plotWidth: CGFloat = 0

    private static let yAxisWidth: CGFloat = 36
    private static let axisSpacing: CGFloat = 4
    private static let tickBandHeight: CGFloat = 7
    private static let axisTextRowHeight: CGFloat = 16
    private static let checkpointLaneHeight: CGFloat = 44
    private static let checkpointTopPad: CGFloat = 4

    private var points: [GeoPoint] { route.points }

    private var axisMarks: [ElevationAxisMark] {
        ElevationProfileAxis.marks(for: route)
    }

    private var checkpointMarks: [ElevationCheckpointMark] {
        ElevationProfileAxis.checkpoints(for: route)
    }

    private var samples: [RouteAltitudeSample] {
        RouteStats.altitudeProfile(points, limit: max(points.count, 2))
    }

    private var bounds: (low: Double, high: Double)? {
        ElevationScale.bounds(points)
    }

    private var totalKilometers: Double {
        samples.last?.distanceKilometers ?? 0
    }

    var body: some View {
        Group {
            if samples.count < 2 || bounds == nil {
                Text("点数不够，画不出曲线")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let bounds {
                scrollableProfile(low: bounds.low, high: bounds.high)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func scrollableProfile(low: Double, high: Double) -> some View {
        GeometryReader { outer in
            let labelBand = checkpointLabelBandHeight
            let axisHeight = Self.axisSpacing + distanceAxisHeight
            let curveHeight = max(64, outer.size.height - axisHeight - labelBand)
            HStack(alignment: .top, spacing: 4) {
                yAxis(low: low, high: high)
                    .frame(width: Self.yAxisWidth, height: curveHeight, alignment: .leading)
                    .padding(.top, labelBand)
                GeometryReader { geo in
                    let contentWidth = plotContentWidth(viewport: geo.size.width)
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: Self.axisSpacing) {
                            Canvas { context, size in
                                draw(
                                    context: context,
                                    size: size,
                                    low: low,
                                    high: high,
                                    labelBand: labelBand,
                                    curveHeight: curveHeight
                                )
                            }
                            .frame(width: contentWidth, height: labelBand + curveHeight)
                            distanceAxis
                                .frame(width: contentWidth)
                        }
                    }
                    .scrollDisabled(contentWidth <= geo.size.width + 0.5)
                    .background {
                        Color.clear.preference(key: PlotWidthKey.self, value: contentWidth)
                    }
                    .onPreferenceChange(PlotWidthKey.self) { plotWidth = $0 }
                }
                .frame(height: labelBand + curveHeight + axisHeight)
            }
        }
    }

    private var checkpointLabelBandHeight: CGFloat {
        let lanes = placedCheckpoints(plotWidth: max(plotWidth, 1)).map(\.lane).max() ?? -1
        let count = max(lanes + 1, checkpointMarks.isEmpty ? 0 : 1)
        guard count > 0 else { return 0 }
        return Self.checkpointTopPad + CGFloat(count) * Self.checkpointLaneHeight
    }

    private func yAxis(low: Double, high: Double) -> some View {
        VStack(alignment: .leading) {
            Text(meterText(high))
            Spacer(minLength: 0)
            Text(meterText((low + high) / 2))
            Spacer(minLength: 0)
            Text(meterText(low))
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .foregroundStyle(SkyTheme.Color.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var distanceAxis: some View {
        Canvas { context, size in
            let placed = placedLabels(plotWidth: size.width)
            let font: Font = .system(size: 10, weight: .semibold, design: .rounded)
            let textY: CGFloat = Self.tickBandHeight + Self.axisTextRowHeight / 2
            for item in placed {
                let tickX = axisX(item.tickFraction, width: size.width)
                var tick = Path()
                tick.move(to: CGPoint(x: tickX, y: 0))
                tick.addLine(to: CGPoint(x: tickX, y: 5))
                context.stroke(tick, with: .color(SkyTheme.Color.secondary), style: StrokeStyle(lineWidth: 1))
            }
            for item in placed {
                let label = Text(item.id == "finish" ? "\(item.name) 公里" : item.name)
                    .font(font)
                    .foregroundStyle(SkyTheme.Color.secondary)
                let resolved = context.resolve(label)
                if item.id == "0" {
                    context.draw(resolved, at: CGPoint(x: 0, y: textY), anchor: .leading)
                } else if item.id == "finish" {
                    context.draw(resolved, at: CGPoint(x: size.width, y: textY), anchor: .trailing)
                } else {
                    let center = axisX(item.labelFraction, width: size.width)
                    context.draw(resolved, at: CGPoint(x: center, y: textY), anchor: .center)
                }
            }
        }
        .frame(height: distanceAxisHeight)
        .accessibilityHidden(true)
    }

    private func plotContentWidth(viewport: CGFloat) -> CGFloat {
        CGFloat(ElevationProfileLayout.contentWidth(
            totalKilometers: totalKilometers,
            viewport: Double(viewport)
        ))
    }

    private var distanceAxisHeight: CGFloat {
        Self.tickBandHeight + Self.axisTextRowHeight
    }

    private func placedLabels(plotWidth: CGFloat) -> [ElevationAxisLabel] {
        ElevationProfileAxis.labels(
            axisMarks,
            plotWidth: Double(plotWidth),
            labelWidth: Self.estimatedLabelWidth
        )
    }

    private func placedCheckpoints(plotWidth: CGFloat) -> [ElevationCheckpointLabel] {
        ElevationProfileAxis.checkpointLabels(
            checkpointMarks,
            plotWidth: Double(plotWidth),
            labelWidth: Self.estimatedCheckpointWidth
        )
    }

    private func axisX(_ fraction: Double, width: CGFloat) -> CGFloat {
        let inner = max(width - 2, 1)
        return 1 + CGFloat(min(1, max(0, fraction))) * inner
    }

    private static func estimatedLabelWidth(_ label: String) -> Double {
        measure(label, size: 10, weight: .semibold)
    }

    private static func estimatedCheckpointWidth(_ mark: ElevationCheckpointMark) -> Double {
        let cumulative = "累计 \(Format.kilometers(mark.distanceMeters)) 公里"
        let next = mark.nextDistanceMeters.map { "距下一站 \(Format.kilometers($0)) 公里" } ?? ""
        return max(
            measure(mark.name, size: 11, weight: .bold),
            measure(cumulative, size: 9, weight: .medium),
            measure(next, size: 9, weight: .medium),
            24
        ) + 8
    }

    private static func measure(_ label: String, size: CGFloat, weight: UIFont.Weight) -> Double {
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        let descriptor = system.fontDescriptor.withDesign(.rounded) ?? system.fontDescriptor
        let font = UIFont(descriptor: descriptor, size: size)
        let measured = (label as NSString).size(withAttributes: [.font: font]).width
        return max(ceil(measured) + 1, 8)
    }

    private func draw(
        context: GraphicsContext,
        size: CGSize,
        low: Double,
        high: Double,
        labelBand: CGFloat,
        curveHeight: CGFloat
    ) {
        let rect = CGRect(
            x: 1,
            y: labelBand + 3,
            width: max(size.width - 2, 1),
            height: max(curveHeight - 6, 1)
        )
        let span = high - low
        let flatLine = span < ElevationScale.flatSpanMeters
        func yPos(_ altitude: Double) -> CGFloat {
            if flatLine { return rect.midY }
            let unit = min(1, max(0, (altitude - low) / span))
            return rect.maxY - CGFloat(unit) * rect.height
        }
        let total = max(samples.last?.distanceKilometers ?? 0, 0.000001)
        func xPos(_ kilometers: Double) -> CGFloat {
            rect.minX + CGFloat(min(1, max(0, kilometers / total))) * rect.width
        }
        var line = Path()
        for (index, sample) in samples.enumerated() {
            let point = CGPoint(x: xPos(sample.distanceKilometers), y: yPos(sample.altitudeMeters))
            if index == 0 {
                line.move(to: point)
            } else {
                line.addLine(to: point)
            }
        }
        guard let first = samples.first, let last = samples.last else { return }
        var fill = line
        fill.addLine(to: CGPoint(x: xPos(last.distanceKilometers), y: rect.maxY))
        fill.addLine(to: CGPoint(x: xPos(first.distanceKilometers), y: rect.maxY))
        fill.closeSubpath()
        context.fill(fill, with: shading(in: rect, flatLine: flatLine, opacity: 0.78))
        context.stroke(
            line,
            with: shading(in: rect, flatLine: flatLine, opacity: 1),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
        )
        drawCheckpoints(context: context, size: size, labelBand: labelBand, yPos: yPos, xPos: xPos)
    }

    private func drawCheckpoints(
        context: GraphicsContext,
        size: CGSize,
        labelBand: CGFloat,
        yPos: (Double) -> CGFloat,
        xPos: (Double) -> CGFloat
    ) {
        let placed = placedCheckpoints(plotWidth: size.width)
        let byID = Dictionary(uniqueKeysWithValues: checkpointMarks.map { ($0.id, $0) })
        for item in placed {
            guard let mark = byID[item.id] else { continue }
            let anchor = CGPoint(
                x: xPos(mark.distanceMeters / 1000),
                y: yPos(mark.altitudeMeters)
            )
            let labelX = axisX(item.labelFraction, width: size.width)
            let laneTop =
                Self.checkpointTopPad
                + CGFloat(item.lane) * Self.checkpointLaneHeight
            let labelBottom = laneTop + Self.checkpointLaneHeight - 6
            // Start / end callouts sit on the chart edges; a dogleg leader reads as a
            // stray diagonal dashed line, so keep the label and dot without the stroke.
            if !ElevationProfileAxis.hidesLeader(for: mark) {
                var leader = Path()
                leader.move(to: CGPoint(x: labelX, y: labelBottom))
                if abs(labelX - anchor.x) > 1 {
                    leader.addLine(to: CGPoint(x: anchor.x, y: min(labelBottom + 8, anchor.y - 6)))
                }
                leader.addLine(to: CGPoint(x: anchor.x, y: anchor.y - 6))
                context.stroke(
                    leader,
                    with: .color(SkyTheme.Color.primary.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
            let dot = Path(ellipseIn: CGRect(x: anchor.x - 3.5, y: anchor.y - 3.5, width: 7, height: 7))
            context.fill(dot, with: .color(SkyTheme.Color.primary))
            context.stroke(dot, with: .color(Color.white), style: StrokeStyle(lineWidth: 1.5))

            let name = Text(item.name)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(SkyTheme.Color.ink)
            context.draw(
                context.resolve(name),
                at: CGPoint(x: labelX, y: laneTop + 7),
                anchor: .center
            )
            let cumulative = Text(item.cumulativeLabel)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(SkyTheme.Color.secondary)
            context.draw(
                context.resolve(cumulative),
                at: CGPoint(x: labelX, y: laneTop + 20),
                anchor: .center
            )
            if let next = item.nextLabel {
                let nextText = Text(next)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(SkyTheme.Color.secondary)
                context.draw(
                    context.resolve(nextText),
                    at: CGPoint(x: labelX, y: laneTop + 32),
                    anchor: .center
                )
            }
        }
    }

    private func shading(in rect: CGRect, flatLine: Bool, opacity: Double) -> GraphicsContext.Shading {
        if flatLine {
            return .color(elevationColor(unit: 0.5).opacity(opacity))
        }
        return .linearGradient(
            Gradient(stops: [
                .init(color: elevationColor(unit: 1).opacity(opacity), location: 0),
                .init(color: elevationColor(unit: 0.5).opacity(opacity), location: 0.5),
                .init(color: elevationColor(unit: 0).opacity(opacity), location: 1)
            ]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
        )
    }

    private func elevationColor(unit: Double) -> Color {
        let rgb = ElevationScale.rgb(unit: unit)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private var accessibilityText: String {
        guard let bounds else { return "海拔剖面" }
        var parts = [
            "海拔剖面，最低 \(meterText(bounds.low)) 米，最高 \(meterText(bounds.high)) 米"
        ]
        let ticks = axisMarks.map(\.name)
        if !ticks.isEmpty {
            parts.append(ticks.joined(separator: "、") + " 公里")
        }
        for mark in checkpointMarks {
            var line = "\(mark.name)，累计 \(Format.kilometers(mark.distanceMeters)) 公里"
            if let next = mark.nextDistanceMeters {
                line += "，距下一站 \(Format.kilometers(next)) 公里"
            }
            parts.append(line)
        }
        return parts.joined(separator: "，")
    }

    private func meterText(_ meters: Double) -> String {
        String(Int(meters.rounded()))
    }
}

private func importTime(_ route: SavedRoute) -> String {
    guard let importedAt = route.importedAt else { return "—" }
    return Format.dayTime(importedAt)
}

private func routeKilometers(_ meters: Double) -> String {
    "\(Format.kilometers(meters)) 公里"
}

private func routeMeters(_ meters: Double) -> String {
    "\(Int(meters.rounded())) 米"
}
