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
    @State private var searchQuery = ""
    /// Drives the UIKit search field’s first responder.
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
                        topSearchBar
                        routeList
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                leftToolsChrome(in: geo)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarHidden(true)
        .modifier(RoutesLibraryPushChrome(embeddedInHome: embeddedInHome))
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
        .onChange(of: searchFocused) { _, _ in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                publishPeripheralChrome()
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                dismissSearchKeyboard()
                searchQuery = ""
            } else {
                leftToolsExpanded = true
            }
            publishPeripheralChrome()
        }
        .onDisappear {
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

    /// Import only. The shared left navigation docks on the 35% line and
    /// collapses to the leading grip after the list scrolls.
    private func leftToolsChrome(in geo: GeometryProxy) -> some View {
        SkyLeftNavigation(
            expanded: leftToolsExpanded,
            screenSize: geo.size,
            toolCount: 1,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            SkyLeftToolButton(
                surface: .list,
                glyph: .asset("RouteImport"),
                label: "导入 GPX"
            ) {
                importing = true
            }
        }
        .zIndex(2)
    }

    /// Other tabs stay mounted; only tuck the home bar while this tab’s search is focused.
    private func publishPeripheralChrome() {
        let next = !isActive || !searchFocused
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

    /// Bordered input box on a white strip. The strip keeps the first card flush below it.
    private var topSearchBar: some View {
        let shape = RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous)
        return HStack(spacing: RouteSearchBox.iconGap) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.secondary)
                .frame(width: RouteSearchBox.iconWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            RouteListSearchField(
                text: $searchQuery,
                isFocused: $searchFocused
            )
        }
        .padding(.horizontal, RouteSearchBox.inset)
        .frame(maxWidth: .infinity)
        .frame(height: RouteSearchBox.height)
        .background {
            // Behind the field, so taps on the icon and padding focus it without touching its own gestures.
            shape
                .fill(SkyTheme.Color.card)
                .onTapGesture { searchFocused = true }
                .accessibilityHidden(true)
        }
        .overlay {
            shape
                .strokeBorder(
                    searchFocused ? SkyTheme.Color.primary : SkyTheme.Color.secondary,
                    lineWidth: searchFocused ? 1.5 : 1
                )
                .allowsHitTesting(false)
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .padding(.vertical, SkyTheme.Spacing.related)
        .background(SkyTheme.Color.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("搜索路线名称")
        .zIndex(1)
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
        SkyTopBar {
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
        }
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
                        .padding(.horizontal, SkyTheme.Spacing.screenInset)
                }
                ForEach(routes) { route in
                    RouteSwipeCard(
                        route: route,
                        selected: draft.routeID == route.id,
                        revealedID: $revealedRouteID,
                        onDelete: { delete(route) },
                        onToggleFavorite: { app.toggleRouteFavorite(id: route.id) }
                    )
                }
            }
            .padding(.horizontal, RouteCardLayout.listHorizontalInset)
            .padding(.bottom, SkyTheme.Spacing.screenInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollDismissesKeyboard(.immediately)
        .skyCollapseLeftTools(expanded: $leftToolsExpanded)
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
            guard let start = RouteTrackStore.points(for: route).first else {
                app.storeRouteStartRegion(id: route.id, region: RouteStartRegion(province: nil, city: nil))
                continue
            }
            if let region = await RouteStartRegionLookup.lookup(
                latitude: start.latitude,
                longitude: start.longitude
            ) {
                // Skip list animations so a region write during scroll does not hitch the feed.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    app.storeRouteStartRegion(id: route.id, region: region)
                }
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

private enum RouteSearchBox {
    static let height: CGFloat = 40
    static let inset: CGFloat = 12
    static let iconWidth: CGFloat = 18
    static let iconGap: CGFloat = 8
    /// Distance from the box's leading edge to the text field.
    static var fieldLeading: CGFloat { inset + iconWidth + iconGap }
    /// Selection handles reach a little past the box.
    static let touchSlop: CGFloat = 6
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
        field.inputAccessoryView = closeBar(context.coordinator)
        context.coordinator.field = field
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingChanged(_:)),
            for: .editingChanged
        )
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityLabel = "搜索路线名称"
        return field
    }

    /// Fills the rest of the box, so the box edges follow from the field's frame.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.intrinsicContentSize.width
        return CGSize(width: width, height: RouteSearchBox.height)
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

    static func dismantleUIView(_ field: UITextField, coordinator: Coordinator) {
        coordinator.stopWatchingOutsideTouches()
    }

    /// Same 关闭 bar as the community search keyboard. The 搜索 key stays.
    private func closeBar(_ coordinator: Coordinator) -> UIToolbar {
        let bar = UIToolbar()
        let close = UIBarButtonItem(
            title: "关闭",
            style: .done,
            target: coordinator,
            action: #selector(Coordinator.closeKeyboard)
        )
        close.accessibilityLabel = "关闭键盘"
        bar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            close
        ]
        bar.sizeToFit()
        return bar
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        var isFocused: Binding<Bool>
        weak var field: UITextField?
        private var outsideTouches: RouteSearchOutsideTouchObserver?

        init(text: Binding<String>, isFocused: Binding<Bool>) {
            self.text = text
            self.isFocused = isFocused
        }

        @objc func editingChanged(_ field: UITextField) {
            text.wrappedValue = field.text ?? ""
        }

        @objc func closeKeyboard() {
            if let field, field.isFirstResponder {
                field.resignFirstResponder()
            }
            if isFocused.wrappedValue {
                isFocused.wrappedValue = false
            }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused.wrappedValue = true
            watchOutsideTouches(around: textField)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            stopWatchingOutsideTouches()
            isFocused.wrappedValue = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            isFocused.wrappedValue = false
            return true
        }

        private func watchOutsideTouches(around field: UITextField) {
            stopWatchingOutsideTouches()
            guard let host = Self.hostView(of: field) else { return }
            let observer = RouteSearchOutsideTouchObserver()
            observer.cancelsTouchesInView = false
            observer.delaysTouchesBegan = false
            observer.delaysTouchesEnded = false
            observer.isOutside = { [weak field, weak host] touch in
                guard let field, let host else { return false }
                return Self.isOutside(touch, field: field, host: host)
            }
            observer.onOutsideTouch = { [weak self] in
                // Let the tapped control finish with this touch first.
                DispatchQueue.main.async {
                    guard let self, self.field?.isFirstResponder == true else { return }
                    self.closeKeyboard()
                }
            }
            host.addGestureRecognizer(observer)
            outsideTouches = observer
        }

        func stopWatchingOutsideTouches() {
            guard let observer = outsideTouches else { return }
            observer.view?.removeGestureRecognizer(observer)
            outsideTouches = nil
        }

        /// The page that hosts the field. The keyboard and the system edit menu
        /// live outside it, so their touches never reach the observer.
        private static func hostView(of field: UITextField) -> UIView? {
            var responder = field.next
            while let current = responder {
                if let controller = current as? UIViewController {
                    return controller.view
                }
                responder = current.next
            }
            return field.window
        }

        private static func isOutside(_ touch: UITouch, field: UITextField, host: UIView) -> Bool {
            let frame = field.convert(field.bounds, to: host)
            let box = CGRect(
                x: frame.minX - RouteSearchBox.fieldLeading,
                y: frame.minY,
                width: frame.width + RouteSearchBox.fieldLeading + RouteSearchBox.inset,
                height: frame.height
            ).insetBy(dx: -RouteSearchBox.touchSlop, dy: -RouteSearchBox.touchSlop)
            if box.contains(touch.location(in: host)) { return false }

            var view = touch.view
            while let current = view, current !== host {
                if current === field || current === field.inputAccessoryView { return false }
                let name = String(describing: type(of: current))
                if name.contains("EditMenu") || name.contains("ContextMenu") || name.contains("TextSelection") {
                    return false
                }
                view = current.superview
            }
            return true
        }
    }
}

/// Reports a touch outside the search box when the finger lifts or starts to drag.
/// It never recognizes, so card taps, swipes, and list scrolling keep that touch.
private final class RouteSearchOutsideTouchObserver: UIGestureRecognizer {
    var isOutside: ((UITouch) -> Bool)?
    var onOutsideTouch: (() -> Void)?
    private var start: CGPoint?

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard start == nil else { return }
        guard let touch = touches.first, isOutside?(touch) == true else {
            state = .failed
            return
        }
        start = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let start, let touch = touches.first else { return }
        let point = touch.location(in: view)
        let dx = point.x - start.x
        let dy = point.y - start.y
        if dx * dx + dy * dy > 100 {
            report()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        report()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        report()
    }

    override func reset() {
        super.reset()
        start = nil
    }

    private func report() {
        guard start != nil else { return }
        start = nil
        state = .failed
        onOutsideTouch?()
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
    var onToggleFavorite: () -> Void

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

    private var deleteHitHeight: CGFloat {
        rowHeight > 0 ? rowHeight : RouteCardLayout.height
    }

    /// Trailing strip kept out of the pan: 删除 when open (full height), otherwise only the
    /// top-right favorite heart so a swipe lower on the trailing edge can still reveal delete.
    private var panExcludedTrailingWidth: CGFloat {
        if deleteArmed {
            return RouteSwipeMetrics.buttonWidth
        }
        if offset == 0 {
            return SkyTheme.Spacing.touchMin
        }
        return 0
    }

    private var panExcludedTrailingHeight: CGFloat {
        if deleteArmed { return 0 }
        if offset == 0 {
            return SkyTheme.Spacing.touchMin + 4
        }
        return 0
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            NavigationLink(value: MapRoute.detail(route.id)) {
                RouteSummaryCard(route: route, selected: selected)
                    .equatable()
                    .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 1)
            }
            .buttonStyle(.plain)
            // Hit testing, not disabled: disabled would fade the card while the finger is down.
            .allowsHitTesting(!suppressNavigation && offset == 0)
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: RouteSwipeHeightKey.self, value: geo.size.height)
                }
            }

            if offset == 0 {
                favoriteButton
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
                        .frame(width: RouteSwipeMetrics.revealed)
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .trailing) {
            if deleteArmed {
                Button(action: onDelete) {
                    Color.clear
                        .frame(width: RouteSwipeMetrics.buttonWidth, height: deleteHitHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除")
            }
        }
        .contentShape(Rectangle())
        // Attach the representable with gesture(_:). simultaneousGesture would fight the scroll.
        .gesture(deletePan)
        .accessibilityAction(named: Text("删除")) {
            onDelete()
        }
        .accessibilityAction(named: Text(route.isFavorite ? "取消收藏" : "收藏")) {
            onToggleFavorite()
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

    private var favoriteButton: some View {
        Button {
            // Skip inherited list animations so the heart fill is not delayed by reorder.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                onToggleFavorite()
            }
        } label: {
            Image(systemName: route.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.danger)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.trailing, 2)
        .padding(.top, 2)
        .accessibilityLabel(route.isFavorite ? "取消收藏" : "收藏")
    }

    private var deleteButton: some View {
        Text("删除")
            .font(SkyTheme.Font.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(SkyTheme.Color.onPrimary)
            .frame(width: RouteSwipeMetrics.buttonWidth)
            .frame(height: deleteHitHeight)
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
            // Keep 删除 / 收藏 taps out of the pan so cancelsTouchesInView cannot eat them.
            excludedTrailingWidth: panExcludedTrailingWidth,
            excludedTrailingHeight: panExcludedTrailingHeight,
            onBegan: {
                dragBase = offset
                gestureToken += 1
                deleteArmed = false
                // Only a horizontal pan reaches here. A vertical scroll never sets this.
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
                // Arm immediately when open. A settle delay used to swallow the first tap on 删除.
                deleteArmed = RecordCardSwipe.deleteControlArmed(open: open, offset: resting)
                if open {
                    suppressNavigation = true
                    return
                }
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
        )
    }

    private func close() {
        gestureToken += 1
        withAnimation(snap) { offset = 0 }
        deleteArmed = false
        // Keep the link cold briefly so closing the swipe cannot open detail.
        suppressNavigation = true
        if revealedID == route.id {
            revealedID = nil
        }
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

struct RouteSummaryCard: View, Equatable {
    var route: SavedRoute
    var selected: Bool

    static func == (lhs: RouteSummaryCard, rhs: RouteSummaryCard) -> Bool {
        lhs.route == rhs.route && lhs.selected == rhs.selected
    }

    private var startPlaceLabel: String? {
        route.startRegion?.label
    }

    var body: some View {
        HStack(alignment: .center, spacing: RouteCardLayout.trackToContent) {
            if route.listPointCount >= 2 {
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
                    metric(RouteCardText.distanceMeters(route.trackDistanceMeters), SkyTheme.Color.Metric.distance)
                    metric(RouteCardText.climbMeters(route.trackAscentMeters), SkyTheme.Color.Metric.elevation)
                }
                if let startPlaceLabel {
                    Text(startPlaceLabel)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            // Trailing inset leaves room for the favorite heart overlay on the list card.
            .padding(.trailing, SkyTheme.Spacing.touchMin - RouteCardLayout.horizontalInset)
            .frame(maxWidth: .infinity, maxHeight: RouteCardLayout.trackHeight, alignment: .leading)
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, minHeight: RouteCardLayout.height, maxHeight: RouteCardLayout.height, alignment: .leading)
        .clipped()
        // Match record-list cards: flat white fill, no shadow, square corners.
        .background(SkyTheme.Color.card)
        .overlay {
            if selected {
                Rectangle().strokeBorder(SkyTheme.Color.primary, lineWidth: 1.5)
            }
        }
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
            Spacer(minLength: 0)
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
            "距离 \(RouteCardText.distanceMeters(route.trackDistanceMeters))",
            "爬升 \(RouteCardText.climbMeters(route.trackAscentMeters))"
        ]
        if let startPlaceLabel {
            parts.append(startPlaceLabel)
        }
        if selected {
            parts.append("已用于训练")
        }
        if route.isFavorite {
            parts.append("已收藏")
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

    static func distanceMeters(_ meters: Double) -> String {
        "\(Format.kilometers(meters))公里"
    }

    static func climbMeters(_ meters: Double) -> String {
        "\(Int(meters.rounded()))米"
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
    @State private var editTarget: RouteFactEditTarget?
    @State private var summaryHeight: CGFloat = 0
    @State private var leftToolsExpanded = true
    /// True after the summary 距离 figure has fully left the top of the scroll view.
    @State private var showsPersistentMileage = false
    /// Kilometers text for the fixed chip. Kept off the scroll path so a long track is not remeasured every frame.
    @State private var persistentKilometers: String?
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
                .coordinateSpace(name: TrackMileageSpace.name)
                .ignoresSafeArea(.container, edges: .bottom)
                .skyCollapseLeftTools(expanded: $leftToolsExpanded)
                .onPreferenceChange(TrackMileageAnchorKey.self) { maxY in
                    showsPersistentMileage = TrackMileageSpace.shown(anchorMaxY: maxY)
                }
                .background(SkyTheme.Color.grouped)
                .overlay(alignment: .top) {
                    Group {
                        if showsPersistentMileage, let kilometers = persistentKilometers {
                            PersistentTrackMileageChip(kilometers: kilometers)
                                .padding(.top, SkyTheme.Spacing.related)
                                .transition(.opacity)
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: showsPersistentMileage)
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
                    if route != nil {
                        toolColumn(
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
                // Last overlay: hit-test the back target before segment cards that
                // scroll underneath and open the edit sheet on tap.
                .overlay(alignment: .topLeading) {
                    SkyMapBackButton {
                        dismiss()
                    }
                    .padding(.leading, SkyTheme.Spacing.screenInset)
                    .padding(.top, SkyTheme.Spacing.related)
                    .zIndex(3)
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
        .onChange(of: routeID) { _, newID in
            multiplier = 1
            zoomArmed = false
            zoomDragBase = nil
            fitToken = 0
            leftToolsExpanded = true
            // Scroll position is unchanged, and the summary does not appear again,
            // so keep the chip’s visibility and refresh its figure here.
            if let route = app.importedRoutes.first(where: { $0.id == newID }) {
                rememberMileage(RouteFacts.displayTotals(route).distanceMeters)
            } else {
                persistentKilometers = nil
            }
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
        let points = RouteTrackStore.points(for: route)
        let layout = RouteCheckpoints.layout(
            waypoints: route.waypoints,
            points: points,
            method: route.climbMethod ?? .step
        )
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
            points: RouteTrackStore.points(for: route),
            checkpoints: layout.marks,
            showsKilometerMarkers: true,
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
                summaryMetric(
                    "距离",
                    routeKilometers(totals.distanceMeters),
                    SkyTheme.Color.primary,
                    anchorsMileage: true
                )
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
        .onAppear {
            rememberMileage(totals.distanceMeters)
        }
        .onChange(of: totals.distanceMeters) { _, meters in
            rememberMileage(meters)
        }
    }

    private func rememberMileage(_ meters: Double) {
        let text: String? = meters > 1 ? Format.kilometers(meters) : nil
        guard text != persistentKilometers else { return }
        persistentKilometers = text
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
        // Y-axis numbers share the section accent's leading edge (same card pad as the title).
        return VStack(alignment: .leading, spacing: 12) {
            RouteDetailSectionTitle(title: "海拔信息")
            ElevationProfileChart(route: route)
                .frame(height: RouteDetailChrome.elevationChartHeight)
                .padding(.leading, SkyTheme.Spacing.cardPadding)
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

    private func summaryMetric(
        _ title: String,
        _ value: String,
        _ valueColor: Color,
        anchorsMileage: Bool = false
    ) -> some View {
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
        .trackMileageAnchor(anchorsMileage)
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
                .foregroundStyle(SkyTheme.Color.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .skyControlGlass(in: Capsule())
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
        in geo: GeometryProxy,
        onSegments: @escaping () -> Void,
        onLocate: @escaping () -> Void
    ) -> some View {
        let gap = CGFloat(StartMapChrome.toolGap)
        let floor = topInset + SkyTheme.Spacing.related + SkyTheme.Spacing.touchMin
        let screenBottom = geo.size.height + geo.safeAreaInsets.bottom
        let plate = summaryHeight > 1 ? summaryHeight : RouteDetailChrome.summaryFallback
        // Clear the drawn card top (layout plate + sheet overlap). Same seating as workout detail.
        let cardTop = screenBottom - plate - SkyTheme.Radius.sheet
        let band = cardTop - SkyTheme.Spacing.related - floor
        // Zoom, segments, locate. Kilometer discs stay on the track, so there is no toggle.
        let fixedHeight = CGFloat(
            StartMapChrome.leftToolColumnHeight(toolCount: 3)
        )
        let sliderHeight = zoomArmed
            ? min(RouteDetailChrome.zoomTrackHeight, max(RouteDetailChrome.zoomTrackMinHeight, band - fixedHeight - gap))
            : 0
        let extraZoom: CGFloat = zoomArmed ? sliderHeight + gap : 0
        return SkyLeftNavigation(
            expanded: leftToolsExpanded,
            screenSize: geo.size,
            toolCount: 3,
            leadingChromeHeight: extraZoom,
            minimumTop: floor,
            bottomLimit: cardTop,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            if zoomArmed {
                zoomScaleLine(height: sliderHeight)
            }
            SkyLeftToolButton(
                surface: .map,
                glyph: zoomArmed ? .symbol("plus.magnifyingglass") : .text(zoomScaleText),
                label: "缩放",
                hint: zoomArmed ? "再点一次结束滑动" : "点按后上下滑动调整比例",
                active: zoomArmed
            ) {
                zoomDragBase = nil
                zoomArmed.toggle()
            }
            .accessibilityValue(String(format: "%.1f倍", multiplier))
            SkyLeftToolButton(
                surface: .map,
                glyph: .symbol("list.number"),
                label: "分段信息",
                hint: "查看检查点分段"
            ) {
                onSegments()
            }
            SkyLeftToolButton(
                surface: .map,
                glyph: .symbol("location.viewfinder"),
                label: "定位",
                hint: "回到顶部并重新框住整条轨迹"
            ) {
                onLocate()
            }
        }
        .zIndex(2)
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

    /// Fits four-digit meter labels at 10pt; keep tight against the plot.
    private static let yAxisWidth: CGFloat = 28
    private static let yAxisPlotGap: CGFloat = 2
    private static let axisSpacing: CGFloat = 4
    private static let tickBandHeight: CGFloat = 7
    private static let axisTextRowHeight: CGFloat = 16
    private static let checkpointLaneHeight: CGFloat = 44
    private static let checkpointTopPad: CGFloat = 4

    private var points: [GeoPoint] { RouteTrackStore.points(for: route) }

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
            HStack(alignment: .top, spacing: Self.yAxisPlotGap) {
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
