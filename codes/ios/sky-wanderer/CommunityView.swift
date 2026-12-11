import SwiftUI
import UIKit

struct CommunityView: View {
    var isActive: Bool = true
    @Binding var peripheralChromeVisible: Bool

    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.presentLogin) private var presentLogin
    @State private var searchQuery = ""
    @State private var searchFocused = false
    @State private var adding = false
    @State private var addUserID = ""
    @State private var addFocused = false
    @State private var sending = false
    @State private var failure = ""
    @State private var copiedMine = false
    @State private var leftToolsExpanded = true
    @State private var revealedFriendID: String?
    /// How far the keyboard covers this page. The home bar ignores the keyboard, so the add card uses this to sit above the keys.
    @State private var keyboardOverlap: CGFloat = 0
    @ScaledMetric(relativeTo: .title3) private var statsSize: CGFloat = 20

    init(
        isActive: Bool = true,
        peripheralChromeVisible: Binding<Bool> = .constant(true)
    ) {
        self.isActive = isActive
        self._peripheralChromeVisible = peripheralChromeVisible
    }

    private var myUserID: String {
        app.account?.uid ?? ""
    }

    private var visibleFriends: [FriendCard] {
        let people = app.friendBook.friends.map {
            FriendListSearch.Person(userId: $0.userId, uid: $0.uid ?? "", displayName: $0.displayName)
        }
        let matched = Set(FriendListSearch.apply(searchQuery, to: people).map(\.userId))
        return app.friendBook.friends.filter { matched.contains($0.userId) }
    }

    private var visibleIncoming: [FriendRequestCard] {
        filterRequests(app.friendBook.incoming)
    }

    private var visibleOutgoing: [FriendRequestCard] {
        filterRequests(app.friendBook.outgoing)
    }

    private var showsSearch: Bool {
        !app.friendBook.friends.isEmpty
            || !app.friendBook.incoming.isEmpty
            || !app.friendBook.outgoing.isEmpty
    }

    private var searchIsEmpty: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && visibleFriends.isEmpty
            && visibleIncoming.isEmpty
            && visibleOutgoing.isEmpty
    }

    var body: some View {
        Group {
            if !app.isLoggedIn {
                placeholder(count: 0, message: "请先登录", actionTitle: "登录") {
                    presentLogin()
                }
            } else if SkyAuthConfig.usesLocalDirectory {
                placeholder(count: 0, message: "好友需要连接账号服务", actionTitle: nil, action: {})
            } else {
                directory
            }
        }
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarHidden(true)
        .tint(SkyTheme.Color.primary)
        .task {
            guard app.isLoggedIn else { return }
            await app.refreshFriends()
        }
        .onChange(of: searchFocused) { _, _ in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                publishPeripheralChrome()
            }
        }
        .onChange(of: adding) { _, _ in
            withAnimation(.easeOut(duration: Double(StartMapChrome.rouletteOpenCompanionFade))) {
                publishPeripheralChrome()
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                dismissSearchKeyboard()
                closeAdd()
                searchQuery = ""
            } else {
                leftToolsExpanded = true
            }
            publishPeripheralChrome()
        }
        .onChange(of: app.isLoggedIn) { _, loggedIn in
            guard !loggedIn else { return }
            dismissSearchKeyboard()
            closeAdd()
            searchQuery = ""
            publishPeripheralChrome()
        }
        .onDisappear {
            dismissSearchKeyboard()
            publishPeripheralChrome()
        }
    }

    private func placeholder(count: Int, message: String, actionTitle: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            countBar(count)
            Spacer(minLength: 0)
            Text(message)
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: 220)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, SkyTheme.Spacing.section)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var directory: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                countBar(app.friendBook.friends.count)
                    .onTapGesture { dismissSearchKeyboard() }
                if showsSearch {
                    searchBar
                }
                friendList
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                leftToolsChrome(in: geo)
            }
            .overlay {
                if adding {
                    addOverlay
                }
            }
        }
    }

    private func countBar(_ count: Int) -> some View {
        Text("\(count) 位好友")
            .font(.system(size: statsSize, weight: .bold))
            .foregroundStyle(SkyTheme.Color.ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SkyTheme.Spacing.screenInset)
            .frame(height: CGFloat(RecordListCardLayout.headerBarHeight), alignment: .center)
            .background(SkyTheme.Color.grouped, ignoresSafeAreaEdges: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) 位好友")
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.secondary)
                .accessibilityHidden(true)
            SkyLineField(
                text: $searchQuery,
                isFocused: $searchFocused,
                placeholder: "搜索名称或 UID",
                accessibilityLabel: "搜索好友的名称或 UID",
                keyboard: .default,
                returnKey: .search,
                onSubmit: nil
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(SkyTheme.Color.card)
        .padding(.bottom, SkyTheme.Spacing.related)
        .accessibilityElement(children: .contain)
    }

    private var friendList: some View {
        ScrollView {
            LazyVStack(spacing: SkyTheme.Spacing.related) {
                if searchIsEmpty {
                    Text("没有匹配的好友")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SkyTheme.Spacing.screenInset)
                } else if app.friendBook.friends.isEmpty && app.friendBook.incoming.isEmpty && app.friendBook.outgoing.isEmpty {
                    Text("还没有好友")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.top, SkyTheme.Spacing.section)
                }
                if !visibleIncoming.isEmpty {
                    requestBlock(title: "待我处理", rows: visibleIncoming, incoming: true)
                }
                if !visibleOutgoing.isEmpty {
                    requestBlock(title: "等待对方同意", rows: visibleOutgoing, incoming: false)
                }
                ForEach(visibleFriends) { friend in
                    FriendSwipeRow(friend: friend, revealedID: $revealedFriendID) {
                        Task { await app.deleteFriend(friend.userId) }
                    }
                }
            }
            .padding(.top, CGFloat(RecordListCardLayout.firstCardGap))
            .padding(.bottom, SkyTheme.Spacing.screenInset)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(TapGesture().onEnded { dismissSearchKeyboard() })
        .skyCollapseLeftTools(expanded: $leftToolsExpanded)
        .onChange(of: searchQuery) { _, _ in
            revealedFriendID = nil
        }
    }

    private func requestBlock(title: String, rows: [FriendRequestCard], incoming: Bool) -> some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            Text(title)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
            ForEach(rows) { row in
                FriendRequestCardView(row: row, incoming: incoming) {
                    Task { await app.acceptFriend(row.requestId) }
                } onDecline: {
                    Task { await app.declineFriend(row.requestId) }
                }
            }
        }
    }

    private func leftToolsChrome(in geo: GeometryProxy) -> some View {
        let leading = CGFloat(StartMapChrome.toolLeading)
        let top = CGFloat(StartMapChrome.toolColumnOriginY(screenHeight: ChromeLength(geo.size.height)))
        return SkyCollapsibleLeftTools(
            expanded: leftToolsExpanded,
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    leftToolsExpanded = true
                }
            }
        ) {
            Button {
                openAdd()
            } label: {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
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
            .accessibilityLabel("添加好友")
        }
        .padding(.leading, leftToolsExpanded ? leading : 0)
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .zIndex(2)
        .opacity(adding ? 0 : 1)
        .allowsHitTesting(!adding)
    }

    private var addOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { closeAdd() }
            VStack(alignment: .leading, spacing: 12) {
                if !myUserID.isEmpty {
                    HStack(spacing: 4) {
                        Text(myUserID)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Button {
                            copyMine()
                        } label: {
                            Image(systemName: copiedMine ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(SkyTheme.Color.ink)
                                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("复制我的 UID")
                    }
                }
                SkyLineField(
                    text: $addUserID,
                    isFocused: $addFocused,
                    placeholder: "对方 UID",
                    accessibilityLabel: "对方 UID",
                    keyboard: .asciiCapable,
                    returnKey: .done,
                    onSubmit: { Task { await submit() } }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin, alignment: .leading)
                .background(SkyTheme.Color.grouped, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous))
                if !failure.isEmpty {
                    Text(failure)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.danger)
                }
                Button {
                    Task { await submit() }
                } label: {
                    Text(sending ? "发送中" : "添加")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(sending)
            }
            .padding(SkyTheme.Spacing.cardPadding)
            .background(SkyTheme.Color.card, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.sheet, style: .continuous))
            .padding(.horizontal, SkyTheme.Spacing.screenInset)
            .padding(.bottom, 12 + keyboardOverlap)
        }
        .background {
            KeyboardOverlapReader(overlap: $keyboardOverlap)
        }
        .accessibilityAddTraits(.isModal)
    }

    private func filterRequests(_ rows: [FriendRequestCard]) -> [FriendRequestCard] {
        let people = rows.map {
            FriendListSearch.Person(userId: $0.userId, uid: $0.uid ?? "", displayName: $0.displayName)
        }
        let matched = Set(FriendListSearch.apply(searchQuery, to: people).map(\.userId))
        return rows.filter { matched.contains($0.userId) }
    }

    /// Other tabs stay mounted. Hide the home bar while this tab’s field or add layer is open.
    private func publishPeripheralChrome() {
        let next = !isActive || !(searchFocused || adding)
        if peripheralChromeVisible != next {
            peripheralChromeVisible = next
        }
    }

    private func dismissSearchKeyboard() {
        guard searchFocused else { return }
        searchFocused = false
        endEditing()
    }

    private func openAdd() {
        dismissSearchKeyboard()
        failure = ""
        adding = true
        addFocused = true
    }

    private func closeAdd() {
        addFocused = false
        adding = false
        addUserID = ""
        failure = ""
        keyboardOverlap = 0
        endEditing()
    }

    private func copyMine() {
        guard !myUserID.isEmpty else { return }
        UIPasteboard.general.string = myUserID
        copiedMine = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            copiedMine = false
        }
    }

    private func endEditing() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.endEditing(true)
            }
        }
    }

    private func submit() async {
        let trimmed = addUserID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10, trimmed.allSatisfy(\.isNumber) else {
            failure = "UID 是 10 位数字"
            return
        }
        guard !sending else { return }
        sending = true
        failure = ""
        do {
            try await app.requestFriend(uid: trimmed)
            closeAdd()
        } catch let error as SkyAPIError {
            failure = SkyAPIError.localMessage(for: error.code)
        } catch {
            failure = "没有发出申请"
        }
        sending = false
    }
}

/// UIKit field so the keyboard can carry a 关闭 button and resign when focus drops.
private struct SkyLineField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var placeholder: String
    var accessibilityLabel: String
    var keyboard: UIKeyboardType
    var returnKey: UIReturnKeyType
    var onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused, onSubmit: onSubmit)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .none
        field.placeholder = placeholder
        field.font = UIFont.preferredFont(forTextStyle: .body)
        field.textColor = UIColor(SkyTheme.Color.ink)
        field.keyboardType = keyboard
        field.returnKeyType = returnKey
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.clearButtonMode = .whileEditing
        field.delegate = context.coordinator
        field.inputAccessoryView = closeBar(context.coordinator)
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingChanged(_:)),
            for: .editingChanged
        )
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityLabel = accessibilityLabel
        return field
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.intrinsicContentSize.width
        let height = proposal.height ?? max(uiView.intrinsicContentSize.height, 22)
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isFocused = $isFocused
        context.coordinator.onSubmit = onSubmit
        if field.text != text {
            field.text = text
        }
        if field.placeholder != placeholder {
            field.placeholder = placeholder
        }
        if isFocused {
            if !field.isFirstResponder {
                DispatchQueue.main.async {
                    guard context.coordinator.isFocused.wrappedValue else { return }
                    _ = field.becomeFirstResponder()
                }
            }
        } else if field.isFirstResponder {
            field.resignFirstResponder()
        }
    }

    private func closeBar(_ coordinator: Coordinator) -> UIToolbar {
        let bar = UIToolbar()
        let close = UIBarButtonItem(
            title: "关闭",
            style: .done,
            target: coordinator,
            action: #selector(Coordinator.closeKeyboard)
        )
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
        var onSubmit: (() -> Void)?

        init(text: Binding<String>, isFocused: Binding<Bool>, onSubmit: (() -> Void)?) {
            self.text = text
            self.isFocused = isFocused
            self.onSubmit = onSubmit
        }

        @objc func editingChanged(_ field: UITextField) {
            text.wrappedValue = field.text ?? ""
        }

        @objc func closeKeyboard() {
            isFocused.wrappedValue = false
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused.wrappedValue = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            isFocused.wrappedValue = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if let onSubmit {
                onSubmit()
            } else {
                textField.resignFirstResponder()
                isFocused.wrappedValue = false
            }
            return true
        }
    }
}

/// Distance the keyboard covers `overlap`'s container. Zero when the page already ends above the keys.
private struct KeyboardOverlapReader: View {
    @Binding var overlap: CGFloat

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                    apply(note, in: geo)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
                    apply(note, in: geo)
                }
        }
    }

    private func apply(_ note: Notification, in geo: GeometryProxy) {
        let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
        let covered = geo.frame(in: .global).intersection(frame)
        let next = covered.isNull ? 0 : max(0, covered.height)
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        withAnimation(.easeOut(duration: duration)) {
            overlap = next
        }
    }
}

private struct FriendCardChrome<Trailing: View>: View {
    var name: String
    var email: String
    var userId: String
    var avatar: AvatarBlob?
    var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: RouteCardLayout.trackToContent) {
            AccountAvatarFace(
                name: name.isEmpty ? "友" : name,
                image: Self.avatarImage(avatar),
                diameter: 64
            )
            .frame(width: RouteCardLayout.trackWidth, height: RouteCardLayout.trackHeight)

            VStack(alignment: .leading, spacing: RouteCardLayout.rowSpacing) {
                Text(name.isEmpty ? "好友" : name)
                    .font(SkyTheme.Font.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !email.isEmpty {
                    Text(email)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(userId)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    trailing
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, minHeight: RouteCardLayout.height, alignment: .leading)
        .background(SkyTheme.Color.card)
    }

    private static func avatarImage(_ blob: AvatarBlob?) -> UIImage? {
        guard let blob, let data = Data(base64Encoded: blob.imageBase64) else { return nil }
        return UIImage(data: data)
    }
}

private struct FriendSummaryCard: View {
    var friend: FriendCard

    private var email: String {
        friend.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var scoreText: String {
        guard let score = friend.recentScore, score > 0 else { return "—" }
        return String(score)
    }

    var body: some View {
        FriendCardChrome(
            name: friend.displayName,
            email: email,
            userId: friend.uid ?? "",
            avatar: friend.avatar,
            trailing: Text(scoreText)
                .font(SkyTheme.Font.headline)
                .fontWeight(.bold)
                .foregroundStyle(scoreText == "—" ? SkyTheme.Color.secondary : SkyTheme.Color.Metric.score)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        var parts = [friend.displayName.isEmpty ? "好友" : friend.displayName]
        if !email.isEmpty {
            parts.append(email)
        }
        if let uid = friend.uid, !uid.isEmpty {
            parts.append(uid)
        }
        parts.append("近期评分 \(scoreText)")
        return parts.joined(separator: "，")
    }
}

private struct FriendRequestCardView: View {
    var row: FriendRequestCard
    var incoming: Bool
    var onAccept: () -> Void
    var onDecline: () -> Void

    private var email: String {
        row.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FriendCardChrome(
                name: row.displayName,
                email: email,
                userId: row.uid ?? "",
                avatar: row.avatar,
                trailing: EmptyView()
            )
            if incoming {
                HStack(spacing: 12) {
                    Button("接受", action: onAccept)
                        .buttonStyle(.plain)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .frame(minWidth: SkyTheme.Spacing.touchMin, minHeight: SkyTheme.Spacing.touchMin)
                    Button("拒绝", action: onDecline)
                        .buttonStyle(.plain)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(minWidth: SkyTheme.Spacing.touchMin, minHeight: SkyTheme.Spacing.touchMin)
                }
                .padding(.horizontal, RouteCardLayout.horizontalInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SkyTheme.Color.card)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct FriendSwipeRow: View {
    var friend: FriendCard
    @Binding var revealedID: String?
    var onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var deleteArmed = false
    @State private var dragBase: CGFloat = 0

    private let revealed: CGFloat = 80
    private let buttonWidth: CGFloat = 72

    private var snap: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        FriendSummaryCard(friend: friend)
            .offset(x: offset)
            .background(alignment: .trailing) {
                Text("删除")
                    .font(SkyTheme.Font.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.onPrimary)
                    .frame(width: buttonWidth)
                    .frame(maxHeight: .infinity)
                    .background(SkyTheme.Color.danger)
                    .opacity(offset < -4 ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay {
                if offset != 0 {
                    // The trailing gap stays free so a tap lands on 删除 instead of closing the card.
                    HStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                        Color.clear
                            .frame(width: revealed)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                if deleteArmed {
                    Button(action: onDelete) {
                        Color.clear
                            .frame(width: buttonWidth)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除")
                }
            }
            .contentShape(Rectangle())
            .gesture(deletePan)
            .accessibilityAction(named: Text("删除")) { onDelete() }
            .onChange(of: revealedID) { _, id in
                guard id != friend.id, offset != 0 else { return }
                close()
            }
    }

    private var deletePan: RecordDeletePan {
        RecordDeletePan(
            excludedTrailingWidth: deleteArmed ? buttonWidth : 0,
            onBegan: {
                dragBase = offset
                deleteArmed = false
                revealedID = friend.id
            },
            onChanged: { translation in
                let next = dragBase + translation
                offset = min(0, max(-revealed, next))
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
                    revealed: Double(revealed)
                )
                let open = resting < 0
                withAnimation(snap) {
                    offset = CGFloat(resting)
                }
                if open {
                    revealedID = friend.id
                } else if revealedID == friend.id {
                    revealedID = nil
                }
                deleteArmed = RecordCardSwipe.deleteControlArmed(open: open, offset: resting)
            }
        )
    }

    private func close() {
        withAnimation(snap) { offset = 0 }
        deleteArmed = false
        if revealedID == friend.id {
            revealedID = nil
        }
    }
}
