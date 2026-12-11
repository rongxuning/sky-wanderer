import SwiftUI
import UIKit

struct CommunityView: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.presentLogin) private var presentLogin
    @State private var phone = ""
    @State private var sending = false
    @State private var failure = ""

    private var moduleGap: CGFloat { SkyTheme.Spacing.section / 2 }

    var body: some View {
        Group {
            if !app.isLoggedIn {
                loggedOut
            } else if SkyAuthConfig.usesLocalDirectory {
                offline
            } else {
                list
            }
        }
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationTitle("社区")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarHidden(false)
        .tint(SkyTheme.Color.primary)
        .task {
            guard app.isLoggedIn else { return }
            await app.refreshFriends()
        }
    }

    private var loggedOut: some View {
        VStack(spacing: SkyTheme.Spacing.related) {
            Text("社区")
                .font(SkyTheme.Font.largeTitle)
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.top, SkyTheme.Spacing.related)
            Spacer(minLength: 0)
            Text("请先登录")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
            Button {
                presentLogin()
            } label: {
                Text("登录")
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.onPrimary)
                    .frame(maxWidth: 220)
                    .frame(minHeight: SkyTheme.Spacing.touchMin)
                    .background(SkyTheme.Color.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var offline: some View {
        VStack(spacing: SkyTheme.Spacing.related) {
            Text("社区")
                .font(SkyTheme.Font.largeTitle)
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.top, SkyTheme.Spacing.related)
            Spacer(minLength: 0)
            Text("好友需要连接账号服务")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: moduleGap) {
                Text("社区")
                    .font(SkyTheme.Font.largeTitle)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SkyTheme.Spacing.screenInset)
                addModule
                if !app.friendBook.incoming.isEmpty {
                    requestModule(title: "待我处理", rows: app.friendBook.incoming, incoming: true)
                }
                friendsModule
                if !app.friendBook.outgoing.isEmpty {
                    requestModule(title: "我发出的申请", rows: app.friendBook.outgoing, incoming: false)
                }
            }
            .padding(.top, moduleGap)
            .padding(.bottom, SkyTheme.Spacing.section)
        }
        .scrollIndicators(.hidden)
    }

    private var addModule: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeSectionTitle(title: "添加好友")
            TextField("手机号", text: $phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                .frame(minHeight: SkyTheme.Spacing.touchMin)
            if !failure.isEmpty {
                Text(failure)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.danger)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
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
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .meModule()
    }

    private var friendsModule: some View {
        VStack(alignment: .leading, spacing: 0) {
            MeSectionTitle(title: "已添加")
            if app.friendBook.friends.isEmpty {
                Text("还没有好友")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    .padding(.vertical, SkyTheme.Spacing.related)
            } else {
                ForEach(app.friendBook.friends) { friend in
                    friendRow(friend)
                }
            }
        }
        .meModule()
    }

    private func requestModule(title: String, rows: [FriendRequestCard], incoming: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MeSectionTitle(title: title)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 8) {
                    personLine(name: row.displayName, phone: row.phoneMask, avatar: row.avatar)
                    if incoming {
                        HStack(spacing: 12) {
                            Button("接受") { Task { await app.acceptFriend(row.requestId) } }
                                .buttonStyle(.plain)
                                .font(SkyTheme.Font.subheadline)
                                .foregroundStyle(SkyTheme.Color.primary)
                            Button("拒绝") { Task { await app.declineFriend(row.requestId) } }
                                .buttonStyle(.plain)
                                .font(SkyTheme.Font.subheadline)
                                .foregroundStyle(SkyTheme.Color.secondary)
                        }
                        .padding(.leading, 48)
                    }
                }
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                .padding(.vertical, 10)
            }
        }
        .meModule()
    }

    private func friendRow(_ friend: FriendCard) -> some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            personLine(name: friend.displayName, phone: friend.phoneMask, avatar: friend.avatar)
            Button("删除") { Task { await app.deleteFriend(friend.userId) } }
                .buttonStyle(.plain)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.danger)
        }
        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        .padding(.vertical, 10)
    }

    private func personLine(name: String, phone: String, avatar: AvatarBlob?) -> some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            AccountAvatarFace(
                name: name.isEmpty ? "友" : name,
                image: avatarImage(avatar),
                diameter: 36
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? "好友" : name)
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                if !phone.isEmpty {
                    Text(phone)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func avatarImage(_ blob: AvatarBlob?) -> UIImage? {
        guard let blob, let data = Data(base64Encoded: blob.imageBase64) else { return nil }
        return UIImage(data: data)
    }

    private func submit() async {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            failure = "请填写手机号"
            return
        }
        sending = true
        failure = ""
        do {
            try await app.requestFriend(phone: trimmed)
            phone = ""
        } catch let error as SkyAPIError {
            failure = SkyAPIError.localMessage(for: error.code)
        } catch {
            failure = "没有发出申请"
        }
        sending = false
    }
}
