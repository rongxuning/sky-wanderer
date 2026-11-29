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
        // Keyboard resigned (Return, scroll-dismiss, or a tap that only unfocused the field) also folds search.
        .onChange(of: searchFocused) { _, focused in
            if !focused, searchExpanded {
                closeSearch()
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

    /// Search above import. Import top edge stays on the screen midline.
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
        .padding(.bottom, CGFloat(RecordListCardLayout.filterBarBottom))
        .frame(maxWidth: .infinity, alignment: .leading)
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
    @State private var showsChart = false
    @State private var factPage: Int? = 0
    @State private var showsKilometerMarkers = false
    @State private var editingTitle = false
    @State private var titleDraft = ""
    @State private var editTarget: RouteFactEditTarget?
    /// Height of the floating card, including the home-indicator padding, so the map legal inset matches.
    @State private var chromeHeight: CGFloat = 252
    /// Title bar height from the top of the map. 1× starts below it.
    @State private var titleHeight: CGFloat = 0
    /// UIKit's latest title string. A class so keystrokes do not re-render the field and move the caret.
    @State private var titleBuffer = RouteTitleBuffer()
    @FocusState private var titleFocused: Bool

    private var route: SavedRoute? {
        app.importedRoutes.first { $0.id == routeID }
    }

    var body: some View {
        GeometryReader { geo in
            // The reader sits in the safe area. Add the insets back so the split is a fraction of the full screen.
            let top = geo.safeAreaInsets.top
            let bottom = geo.safeAreaInsets.bottom
            let screenHeight = geo.size.height + top + bottom
            Group {
                if let route {
                    detail(route, screenHeight: screenHeight, topInset: top, bottomInset: bottom)
                } else {
                    missing
                }
            }
            .frame(width: geo.size.width, height: screenHeight, alignment: .top)
            .padding(.top, -top)
            .padding(.bottom, -bottom)
        }
        .ignoresSafeArea(.keyboard)
        .navigationBarHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func detail(_ route: SavedRoute, screenHeight: CGFloat, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        let layout = RouteCheckpoints.layout(waypoints: route.waypoints, points: route.points)
        let marks = layout.marks.map { mark in
            var copy = mark
            copy.name = RouteFacts.markName(mark, route: route)
            return copy
        }
        let shown = RouteCheckpointLayout(marks: marks, segments: layout.segments)
        return ZStack(alignment: .bottom) {
            mapColumn(
                route,
                layout: shown,
                topInset: topInset,
                titleHeight: titleHeight,
                legalBottomInset: chromeHeight
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            floatingChrome(route, bottomInset: bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: screenHeight, alignment: .top)
        .background(Color(uiColor: SkyBasemapInstaller.backdrop))
        .onChange(of: route.id) { _, _ in
            factPage = 0
            multiplier = 1
            zoomArmed = false
            zoomDragBase = nil
        }
        .onChange(of: basemap.mode) { _, _ in
            multiplier = 1
            zoomArmed = false
            zoomDragBase = nil
        }
        .onChange(of: editingTitle) { _, editing in
            guard editing else { return }
            Task { @MainActor in
                if editingTitle { titleFocused = true }
            }
        }
        .onChange(of: titleFocused) { _, focused in
            // A tap beside the field often only resigns it. The button action never runs.
            // Commit on the next turn, after textDidEndEditing has filled the buffer.
            guard !focused else { return }
            Task { @MainActor in
                guard editingTitle else { return }
                commitTitle()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { note in
            guard editingTitle, let field = note.object as? UITextField else { return }
            titleBuffer.text = RouteTitleField.shownText(in: field)
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { note in
            guard editingTitle, let field = note.object as? UITextField else { return }
            titleBuffer.text = RouteTitleField.shownText(in: field)
        }
        .onDisappear { commitTitle() }
        .onPreferenceChange(RouteChromeHeightKey.self) { height in
            guard height > 1, abs(height - chromeHeight) > 0.5 else { return }
            chromeHeight = height
        }
        .onPreferenceChange(RouteTitleHeightKey.self) { height in
            guard height > 1, abs(height - titleHeight) > 0.5 else { return }
            titleHeight = height
        }
        .sheet(item: $editTarget) { target in
            RouteFactEditSheet(routeID: routeID, target: target)
        }
    }

    private func mapColumn(
        _ route: SavedRoute,
        layout: RouteCheckpointLayout,
        topInset: CGFloat,
        titleHeight: CGFloat,
        legalBottomInset: CGFloat
    ) -> some View {
        let markerCount = RouteKilometers.markers(along: route.points).count
        // Measured title height includes the status bar. Until that arrives, leave room
        // for the back row and the gaps so the first camera is already 1×.
        let bandTop = titleHeight > 1 ? titleHeight : topInset + 56
        return GeometryReader { geo in
            ZStack {
                OfflineRouteMap(
                    routeID: route.id,
                    points: route.points,
                    checkpoints: layout.marks,
                    showsKilometerMarkers: showsKilometerMarkers,
                    zoomMultiplier: multiplier,
                    zoomArmed: zoomArmed,
                    basemapMode: basemap.mode,
                    topContentInset: bandTop,
                    legalBottomInset: legalBottomInset,
                    onZoomChanged: { value in
                        guard !zoomArmed else { return }
                        multiplier = value
                    },
                    onZoomDrag: { phase in
                        handleZoomDrag(phase)
                    }
                )
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                titleBar(route, topInset: topInset)
            }
            // Same left, mid-screen dock as the training start tools.
            .overlay(alignment: .topLeading) {
                toolColumn(markerCount: markerCount)
                    .padding(.leading, CGFloat(StartMapChrome.toolLeading))
                    .padding(.top, toolColumnTop(
                        screenHeight: geo.size.height,
                        topBand: bandTop,
                        legalBottomInset: legalBottomInset,
                        markerCount: markerCount
                    ))
            }
        }
    }

    /// Centers the tool stack in the map band between the title and the bottom card.
    private func toolColumnTop(
        screenHeight: CGFloat,
        topBand: CGFloat,
        legalBottomInset: CGFloat,
        markerCount: Int
    ) -> CGFloat {
        let count = ChromeLength(3)
        var columnHeight =
            count * StartMapChrome.toolDiameter + (count - 1) * StartMapChrome.toolGap
        if zoomArmed {
            columnHeight += 128 + StartMapChrome.toolGap
        }
        if showsKilometerMarkers, markerCount == 0 {
            columnHeight += 22 + StartMapChrome.toolGap
        }
        let visibleTop = ChromeLength(topBand)
        let visibleBottom = ChromeLength(screenHeight - legalBottomInset)
        let centered = (visibleTop + visibleBottom - columnHeight) / 2
        return CGFloat(max(visibleTop, centered))
    }

    private func titleBar(_ route: SavedRoute, topInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if editingTitle {
                titleCapsule(route)
            } else {
                HStack(spacing: 0) {
                    titleCapsule(route)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, topInset + 8)
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RouteTitleHeightKey.self, value: geo.size.height)
            }
        }
    }

    /// System text field: the caret, delete, and the copy / paste / cut menu stay the platform ones.
    private func titleCapsule(_ route: SavedRoute) -> some View {
        HStack(spacing: 4) {
            RouteTitleIconButton(
                systemName: "chevron.left",
                pointSize: 17,
                tint: Color.omniInk,
                accessibilityLabel: "返回"
            ) {
                commitTitle()
                dismiss()
            }
            .frame(width: 36, height: 40)
            if editingTitle {
                TextField(
                    "路线名称",
                    text: $titleDraft,
                    prompt: Text("路线名称").foregroundStyle(Color.omniMuted)
                )
                .focused($titleFocused)
                .submitLabel(.done)
                .onSubmit(commitTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Color.omniInk)
                .tint(SkyTheme.Color.primary)
                .lineLimit(1)
                .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("路线名称")
            } else {
                Text(route.name)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.omniInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
            }
            RouteTitleIconButton(
                systemName: editingTitle ? "square.and.arrow.down" : "pencil",
                pointSize: 15,
                tint: editingTitle ? SkyTheme.Color.primary : Color.omniInk,
                accessibilityLabel: editingTitle ? "保存" : "编辑路线名称"
            ) {
                if editingTitle {
                    commitTitle()
                } else {
                    beginTitleEdit(route)
                }
            }
            .frame(width: 36, height: 40)
            .layoutPriority(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .background(Color.white.opacity(0.92), in: Capsule())
    }

    private func beginTitleEdit(_ route: SavedRoute) {
        titleDraft = route.name
        titleBuffer.text = route.name
        editingTitle = true
    }

    /// Done and save both commit. A cleared field keeps the previous title.
    ///
    /// The save control used to read `titleDraft` and then remove the field in the same turn.
    /// UIKit writes that binding when editing ends, which is after a neighbor's action — and a
    /// SwiftUI button beside a focused field often never receives the tap. `renameRoute` then
    /// sees the old name and does not write. Read the live field, or the last text UIKit posted,
    /// before leaving edit mode.
    private func commitTitle() {
        guard editingTitle else { return }
        let typed = RouteTitleField.liveText() ?? titleBuffer.text ?? titleDraft
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        editingTitle = false
        titleFocused = false
        guard !trimmed.isEmpty else { return }
        titleDraft = trimmed
        app.renameRoute(id: routeID, name: trimmed)
    }

    /// Bottom sheet over the map — same chrome as the record-detail first-screen summary:
    /// full-bleed white, top-only sheet radius, flush through the home indicator.
    /// Data and elevation share one fixed body height so the map inset stays put.
    private func floatingChrome(_ route: SavedRoute, bottomInset: CGFloat) -> some View {
        Group {
            if showsChart {
                ElevationProfileChart(route: route)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                routeFactPager(route)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(height: RouteDetailChrome.cardBodyHeight, alignment: .topLeading)
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .padding(.top, SkyTheme.Spacing.related)
        .padding(.bottom, SkyTheme.Spacing.related + bottomInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            UnevenRoundedRectangle(
                topLeadingRadius: SkyTheme.Radius.sheet,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: SkyTheme.Radius.sheet,
                style: .continuous
            )
            .fill(SkyTheme.Color.background)
            .shadow(color: Color.black.opacity(0.08), radius: 12, y: -2)
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RouteChromeHeightKey.self, value: geo.size.height)
            }
        }
    }

    private func factPages(_ route: SavedRoute) -> [RouteFactPage] {
        RouteFacts.cards(for: route).enumerated().map { offset, card in
            RouteFactPage(id: offset, card: card)
        }
    }

    /// Totals, then one card per real waypoint, then 终点 when the last waypoint is short of the track end.
    private func routeFactPager(_ route: SavedRoute) -> some View {
        let pages = factPages(route)
        let showsIndicator = pages.count > 1
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(pages) { page in
                        factCard(page, route: route)
                            .containerRelativeFrame(.horizontal)
                            .id(page.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $factPage, anchor: .leading)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollEdgeEffectHidden(true, for: .horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityHint(showsIndicator ? "左右滑动查看各点" : "")
            Group {
                if showsIndicator {
                    factPageIndicator(count: pages.count)
                } else {
                    Color.clear
                }
            }
            // Fixed slot so single-page and multi-page cards share the same body height.
            .frame(height: 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func factCard(_ page: RouteFactPage, route: SavedRoute) -> some View {
        ViewThatFits(in: .vertical) {
            factStack(page, route: route, title: 16, label: 12, value: 15, spacing: 3)
            factStack(page, route: route, title: 13, label: 11, value: 13, spacing: 1)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { openEditor(page) })
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { openEditor(page) }
        .accessibilityHint("编辑这张卡片")
    }

    private func openEditor(_ page: RouteFactPage) {
        switch page.card {
        case .totals:
            editTarget = .totals
        case .waypoint(let progress):
            editTarget = .waypoint(progress.id)
        case .finish:
            editTarget = .finish
        }
    }

    private func factStack(
        _ page: RouteFactPage,
        route: SavedRoute,
        title: CGFloat,
        label: CGFloat,
        value: CGFloat,
        spacing: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            switch page.card {
            case .totals:
                let totals = RouteFacts.displayTotals(route)
                factMetric("导入时间", importTime(route), SkyTheme.Color.ink, label: label, valueSize: value)
                HStack(alignment: .top, spacing: 10) {
                    factMetric("距离", routeKilometers(totals.distanceMeters), SkyTheme.Color.Metric.distance, label: label, valueSize: value)
                    factMetric("爬升", routeMeters(totals.ascentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                }
                HStack(alignment: .top, spacing: 10) {
                    factMetric("下降", routeMeters(totals.descentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                    factMetric(
                        "最高海拔",
                        totals.maxElevationMeters.map(routeMeters) ?? "—",
                        SkyTheme.Color.Metric.elevation,
                        label: label,
                        valueSize: value
                    )
                }
                factMetric("创建人", route.creatorLabel, SkyTheme.Color.ink, label: label, valueSize: value)
            case .waypoint(let progress):
                let shown = RouteFacts.displayWaypoint(progress, route: route)
                checkpointFacts(
                    shown,
                    timeText: RouteFacts.timeLabel(for: progress, cutoff: shown.cutoff),
                    title: title,
                    label: label,
                    value: value,
                    spacing: spacing
                )
            case .finish(let finish):
                let shown = RouteFacts.displayFinish(finish, route: route)
                checkpointFacts(
                    shown,
                    timeText: RouteFacts.cutoffLabel(shown.cutoff),
                    title: title,
                    label: label,
                    value: value,
                    spacing: spacing
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Shared body of a waypoint card and the finish card. The title is the display name; 终点 does not rename.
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
                    factMetric("距离", routeKilometers(shown.segmentDistanceMeters), SkyTheme.Color.Metric.distance, label: label, valueSize: value)
                    factMetric("爬升", routeMeters(shown.segmentAscentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                    factMetric("下降", routeMeters(shown.segmentDescentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: spacing) {
                    factMetric("累积距离", routeKilometers(shown.cumulativeDistanceMeters), SkyTheme.Color.Metric.distance, label: label, valueSize: value)
                    factMetric("累积爬升", routeMeters(shown.cumulativeAscentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                    factMetric("累积下降", routeMeters(shown.cumulativeDescentMeters), SkyTheme.Color.Metric.elevation, label: label, valueSize: value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func factPageIndicator(count: Int) -> some View {
        let current = min(max(factPage ?? 0, 0), count - 1)
        return Group {
            if count > 12 {
                Text("\(current + 1)/\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(SkyTheme.Color.secondary)
            } else {
                HStack(spacing: 5) {
                    ForEach(0..<count, id: \.self) { index in
                        Circle()
                            .fill(index == current ? SkyTheme.Color.primary : SkyTheme.Color.tertiary)
                            .frame(width: 6, height: 6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current + 1) 页，共 \(count) 页")
    }

    /// Label above the figure. The number and its unit share one color and one weight.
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

    /// Word joiner keeps the digits and × on one line. The armed label may draw wider than the tool column.
    private var zoomScaleText: String {
        String(format: "%.1f", multiplier) + "\u{2060}×"
    }

    /// Vertical drag handle shown only while the magnifier is armed. Same scale math as the map drag.
    /// The column matches `StartMapChrome.toolDiameter`. The label sizes to the text so × stays on one line.
    private var zoomScaleLine: some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        return ZStack {
            Capsule()
                .fill(SkyTheme.Color.primary)
                .frame(width: 2, height: 128)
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
        .frame(width: diameter, height: 128)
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

    private func toolColumn(markerCount: Int) -> some View {
        VStack(spacing: CGFloat(StartMapChrome.toolGap)) {
            if zoomArmed {
                zoomScaleLine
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
                system: "chart.xyaxis.line",
                label: "海拔分析",
                hint: "在轨迹数据和海拔剖面之间切换",
                active: showsChart
            ) {
                showsChart.toggle()
            }
            .accessibilityValue(showsChart ? "海拔" : "轨迹数据")
            toolButton(
                system: showsKilometerMarkers ? "smallcircle.filled.circle.fill" : "smallcircle.filled.circle",
                label: "路程点",
                hint: "沿路线显示每公里的标记",
                active: showsKilometerMarkers
            ) {
                showsKilometerMarkers.toggle()
            }
            .accessibilityValue(kilometerValue(markerCount))
        }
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

    private var missing: some View {
        VStack(spacing: 12) {
            Text("这条路线不在了")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
            Button("返回") { dismiss() }
                .font(.system(size: 16, weight: .bold, design: .rounded))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CanvasBackground())
    }
}

/// Last title UIKit reported. Held by reference so writing it does not rebuild the text field.
private final class RouteTitleBuffer {
    var text: String?
}

/// Reads the system text field that is actually editing. The SwiftUI binding can lag that field.
private enum RouteTitleField {
    static func shownText(in field: UITextField) -> String {
        let raw = field.text ?? ""
        guard let marked = field.markedTextRange else { return raw }
        let start = field.offset(from: field.beginningOfDocument, to: marked.start)
        let end = field.offset(from: field.beginningOfDocument, to: marked.end)
        let ns = raw as NSString
        guard start >= 0, end >= start, end <= ns.length else { return raw }
        return ns.replacingCharacters(in: NSRange(location: start, length: end - start), with: "")
    }

    static func liveText() -> String? {
        guard let field = firstField() else { return nil }
        return shownText(in: field)
    }

    private static func firstField() -> UITextField? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            let windows = scene.windows
            var ordered: [UIWindow] = []
            ordered.append(contentsOf: windows.filter(\.isKeyWindow))
            ordered.append(contentsOf: windows.filter { !$0.isKeyWindow })
            for window in ordered {
                guard let hit = window.firstResponderView() else { continue }
                var view: UIView? = hit
                while let current = view {
                    if let field = current as? UITextField { return field }
                    view = current.superview
                }
            }
        }
        return nil
    }
}

private extension UIView {
    func firstResponderView() -> UIView? {
        if isFirstResponder { return self }
        for child in subviews {
            if let found = child.firstResponderView() { return found }
        }
        return nil
    }
}

/// UIKit button. A SwiftUI button next to a focused text field often only resigns the keyboard.
private struct RouteTitleIconButton: UIViewRepresentable {
    var systemName: String
    var pointSize: CGFloat
    var tint: Color
    var accessibilityLabel: String
    var action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        button.backgroundColor = .clear
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.action = action
        let symbol = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        let image = UIImage(systemName: systemName, withConfiguration: symbol)
        var config = UIButton.Configuration.plain()
        config.image = image
        config.baseForegroundColor = UIColor(tint)
        config.background.backgroundColor = .clear
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        button.configuration = config
        button.removeTarget(nil, action: nil, for: .touchUpInside)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        button.accessibilityLabel = accessibilityLabel
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: 36, height: 40)
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tap() { action() }
    }
}

/// Shared sizes for the route-detail map chrome.
private enum RouteDetailChrome {
    /// Fixed sheet body. Tall enough for totals + page dots; elevation fills the same slot.
    static let cardBodyHeight: CGFloat = 210
}

private struct RouteChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RouteTitleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RouteFactPage: Identifiable {
    var id: Int
    var card: RouteDetailCard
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

    private var points: [GeoPoint] { route.points }

    private var axisMarks: [ElevationAxisMark] {
        ElevationProfileAxis.marks(for: route)
    }

    private var samples: [RouteAltitudeSample] {
        // Every stored point, so the profile uses the same altitudes as the colored track.
        RouteStats.altitudeProfile(points, limit: max(points.count, 2))
    }

    private var bounds: (low: Double, high: Double)? {
        ElevationScale.bounds(points)
    }

    private var totalKilometers: Double {
        samples.last?.distanceKilometers ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("海拔")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(Color.omniInk)
            if samples.count < 2 || bounds == nil {
                Text("点数不够，画不出曲线")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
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

    /// Y labels stay pinned on the leading edge. The curve and distance ticks scroll under long routes.
    /// Canvas height fills the leftover space inside the fixed sheet body.
    private func scrollableProfile(low: Double, high: Double) -> some View {
        GeometryReader { outer in
            let axisHeight = Self.axisSpacing + distanceAxisHeight
            let canvasHeight = max(64, outer.size.height - axisHeight)
            HStack(alignment: .top, spacing: 4) {
                yAxis(low: low, high: high)
                    .frame(width: Self.yAxisWidth, height: canvasHeight, alignment: .trailing)
                GeometryReader { geo in
                    let contentWidth = plotContentWidth(viewport: geo.size.width)
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: Self.axisSpacing) {
                            Canvas { context, size in
                                draw(context: context, size: size, low: low, high: high)
                            }
                            .frame(width: contentWidth, height: canvasHeight)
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
                .frame(height: canvasHeight + axisHeight)
            }
        }
    }

    private func yAxis(low: Double, high: Double) -> some View {
        VStack(alignment: .trailing) {
            Text(meterText(high))
            Spacer(minLength: 0)
            Text(meterText((low + high) / 2))
            Spacer(minLength: 0)
            Text(meterText(low))
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .foregroundStyle(Color.omniMuted)
    }

    /// Ticks, checkpoint kilometers, and 0 / total share one text row so labels never wrap under each other.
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
                context.stroke(tick, with: .color(Color.omniMuted), style: StrokeStyle(lineWidth: 1))
            }
            let zero = Text("0").font(font).foregroundStyle(Color.omniMuted)
            context.draw(context.resolve(zero), at: CGPoint(x: 0, y: textY), anchor: .leading)
            // Keep `Text` (not ModifiedContent) so GraphicsContext.resolve can type-check.
            let total = Text("\(distanceLabel) 公里")
                .font(font)
                .foregroundStyle(Color.omniMuted)
            context.draw(
                context.resolve(total),
                at: CGPoint(x: size.width, y: textY),
                anchor: .trailing
            )
            for item in placed {
                let label = Text(item.name)
                    .font(font)
                    .foregroundStyle(Color.omniMuted)
                let center = axisX(item.labelFraction, width: size.width)
                // Always the same baseline as 0 / total, even when the placer used another lane.
                context.draw(
                    context.resolve(label),
                    at: CGPoint(x: center, y: textY),
                    anchor: .center
                )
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

    /// Tick stubs plus one text row. Reserved even without ticks so the 0 / total labels are never clipped.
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

    /// Same inset the curve uses, so a tick lands on that waypoint's distance.
    private func axisX(_ fraction: Double, width: CGFloat) -> CGFloat {
        let inner = max(width - 2, 1)
        return 1 + CGFloat(min(1, max(0, fraction))) * inner
    }

    /// 10pt semibold rounded. Digits are narrower than a full em, so measuring the
    /// kilometer string keeps a single row until two numbers would actually touch.
    private static func estimatedLabelWidth(_ label: String) -> Double {
        let system = UIFont.systemFont(ofSize: 10, weight: .semibold)
        let descriptor = system.fontDescriptor.withDesign(.rounded) ?? system.fontDescriptor
        let font = UIFont(descriptor: descriptor, size: 10)
        let measured = (label as NSString).size(withAttributes: [.font: font]).width
        return max(ceil(measured) + 1, 8)
    }

    /// The canvas height is this route's altitude range, so a vertical green→yellow→red
    /// gradient is the same scale the map uses for each point.
    private func draw(context: GraphicsContext, size: CGSize, low: Double, high: Double) {
        let rect = CGRect(x: 1, y: 3, width: max(size.width - 2, 1), height: max(size.height - 6, 1))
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

    private var distanceLabel: String {
        Format.kilometers((samples.last?.distanceKilometers ?? 0) * 1000)
    }

    private var accessibilityText: String {
        guard let bounds else { return "海拔剖面" }
        let base = "海拔剖面，最低 \(meterText(bounds.low)) 米，最高 \(meterText(bounds.high)) 米"
        let distances = axisMarks.map(\.name)
        guard !distances.isEmpty else { return base }
        return base + "，" + distances.joined(separator: "、") + " 公里"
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
