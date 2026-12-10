import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PickedPhoto: Transferable {
    var data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            PickedPhoto(data: data)
        }
    }
}

private enum MeNotice: Equatable {
    case failure(String)
    case success(String)

    var text: String {
        switch self {
        case .failure(let text), .success(let text):
            return text
        }
    }

    var color: Color {
        switch self {
        case .failure: return SkyTheme.Color.danger
        case .success: return SkyTheme.Color.success
        }
    }
}

struct MePushScreen<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(SkyTheme.Color.grouped.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .navigationBarHidden(false)
            .toolbarBackground(SkyTheme.Color.grouped, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .tint(SkyTheme.Color.primary)
    }
}

private struct MeAvatarCropDraft: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct MeAvatarScreen: View {
    @EnvironmentObject private var app: PhoneAppState
    @State private var pickerItem: PhotosPickerItem?
    @State private var cropDraft: MeAvatarCropDraft?
    @State private var busy = false
    @State private var notice: MeNotice?

    var body: some View {
        MePushScreen(title: "头像") {
            ScrollView {
                VStack(spacing: SkyTheme.Spacing.section) {
                    AccountAvatarFace(name: displayName, image: app.accountAvatar, diameter: 120)
                        .padding(.top, SkyTheme.Spacing.section)
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Text(app.account?.avatarFilename == nil ? "从相册选择" : "更换头像")
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.onPrimary)
                            .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                            .background(SkyTheme.Color.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .opacity(busy ? 0.72 : 1)
                    .accessibilityLabel("从相册选择头像")
                    if app.account?.avatarFilename != nil {
                        Button("恢复文字头像", action: clear)
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.primary)
                            .frame(minHeight: SkyTheme.Spacing.touchMin)
                            .disabled(busy)
                    }
                    Text(MeProfileCopy.avatarNote(usesLocalDirectory: SkyAuthConfig.usesLocalDirectory))
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let notice {
                        Text(notice.text)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(notice.color)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await openCrop(item) }
        }
        .fullScreenCover(item: $cropDraft) { draft in
            MeAvatarCropScreen(
                image: draft.image,
                onCancel: {
                    cropDraft = nil
                    pickerItem = nil
                },
                onComplete: { jpeg in
                    cropDraft = nil
                    pickerItem = nil
                    Task { await saveCropped(jpeg) }
                }
            )
        }
    }

    private var displayName: String {
        let name = app.account?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "我" : name
    }

    private func openCrop(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        do {
            guard let photo = try await item.loadTransferable(type: PickedPhoto.self),
                  let image = UIImage(data: photo.data) else {
                notice = .failure("没有读到这张照片")
                pickerItem = nil
                return
            }
            notice = nil
            cropDraft = MeAvatarCropDraft(image: AvatarCropRender.normalized(image))
        } catch {
            notice = .failure("没有读到这张照片")
            pickerItem = nil
        }
    }

    private func saveCropped(_ data: Data) async {
        busy = true
        defer { busy = false }
        do {
            try await app.setAvatarImage(data)
            notice = .success(SkyAuthConfig.usesLocalDirectory ? "已保存在这台手机" : "已同步到账号服务")
        } catch let error as AuthFailure {
            notice = .failure(error.message)
        } catch let error as SkyAPIError {
            notice = .failure(SkyAPIError.localMessage(for: error.code))
        } catch {
            notice = .failure("这张照片没法保存")
        }
    }

    private func clear() {
        Task {
            do {
                try await app.clearAvatar()
                notice = .success("已改回文字头像")
            } catch let error as AuthFailure {
                notice = .failure(error.message)
            } catch {
                notice = .failure("头像没有清除")
            }
        }
    }
}

struct MeUsernameScreen: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var loaded = false
    @State private var notice: MeNotice?
    @FocusState private var focused: Bool

    var body: some View {
        MePushScreen(title: "用户名") {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TextField(
                        "",
                        text: $name,
                        prompt: Text("用户名").foregroundStyle(SkyTheme.Color.secondary)
                    )
                    .focused($focused)
                    .textContentType(.nickname)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .font(SkyTheme.Font.body)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .tint(SkyTheme.Color.primary)
                    .meInputChrome()
                    .padding(.top, SkyTheme.Spacing.section)
                    .onChange(of: name) { _, _ in notice = nil }
                    Text(MeProfileCopy.displayNameNote(usesLocalDirectory: SkyAuthConfig.usesLocalDirectory))
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, SkyTheme.Spacing.related)
                    if let notice {
                        Text(notice.text)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(notice.color)
                            .padding(.top, SkyTheme.Spacing.related)
                    }
                    MeCapsuleButton(title: "保存", action: save)
                        .padding(.top, SkyTheme.Spacing.section)
                }
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.bottom, SkyTheme.Spacing.section)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = app.account?.name ?? ""
        }
    }

    private func save() {
        focused = false
        Task {
            do {
                try await app.updateDisplayName(name)
                dismiss()
            } catch let error as AuthFailure {
                notice = .failure(error.message)
            } catch let error as SkyAPIError {
                notice = .failure(SkyAPIError.localMessage(for: error.code))
            } catch {
                notice = .failure("用户名没有保存")
            }
        }
    }
}

struct MePasswordScreen: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var notice: MeNotice?
    @State private var busy = false
    @FocusState private var field: Field?

    private enum Field: Hashable {
        case current
        case newPassword
        case confirm
    }

    var body: some View {
        MePushScreen(title: "修改密码") {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(mode.screenNote)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, SkyTheme.Spacing.section)
                    if mode.showsCurrentField {
                        secure("当前密码", text: $current, field: .current, content: .password)
                            .padding(.top, SkyTheme.Spacing.screenInset)
                    }
                    if mode.canSave {
                        secure("新密码", text: $newPassword, field: .newPassword, content: .newPassword)
                            .padding(.top, SkyTheme.Spacing.screenInset)
                        secure("确认新密码", text: $confirm, field: .confirm, content: .newPassword)
                            .padding(.top, SkyTheme.Spacing.related)
                    }
                    if let notice {
                        Text(notice.text)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(notice.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, SkyTheme.Spacing.related)
                    }
                    if mode.canSave {
                        MeCapsuleButton(title: mode.saveTitle, action: save)
                            .padding(.top, SkyTheme.Spacing.section)
                            .disabled(busy)
                            .opacity(busy ? 0.72 : 1)
                    }
                }
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.bottom, SkyTheme.Spacing.section)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
    }

    private var mode: MePasswordMode {
        MePasswordMode.resolve(
            usesLocalDirectory: SkyAuthConfig.usesLocalDirectory,
            hasPassword: app.hasAccountPassword
        )
    }

    private func secure(
        _ placeholder: String,
        text: Binding<String>,
        field: Field,
        content: UITextContentType
    ) -> some View {
        SecureField(
            "",
            text: text,
            prompt: Text(placeholder).foregroundStyle(SkyTheme.Color.secondary)
        )
        .focused($field, equals: field)
        .textContentType(content)
        .submitLabel(field == .confirm ? .done : .next)
        .onSubmit {
            switch field {
            case .current: self.field = .newPassword
            case .newPassword: self.field = .confirm
            case .confirm: save()
            }
        }
        .font(SkyTheme.Font.body)
        .foregroundStyle(SkyTheme.Color.ink)
        .tint(SkyTheme.Color.primary)
        .meInputChrome()
    }

    private func save() {
        field = nil
        guard mode.canSave, !busy else {
            if !mode.canSave {
                notice = .failure(mode.screenNote)
            }
            return
        }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                try await app.changePassword(current: current, newPassword: newPassword, confirm: confirm)
                dismiss()
            } catch let error as AuthFailure {
                notice = .failure(error.message)
            } catch let error as SkyAPIError {
                notice = .failure(SkyAPIError.localMessage(for: error.code))
            } catch {
                notice = .failure("密码没有保存")
            }
        }
    }
}

struct MeHealthScreen: View {
    @EnvironmentObject private var app: PhoneAppState
    @StateObject private var health = MeHealth()

    var body: some View {
        MePushScreen(title: "健康") {
            ScrollView {
                let gap = SkyTheme.Spacing.section / 2
                VStack(alignment: .leading, spacing: gap) {
                    if !health.note.isEmpty {
                        Text(health.note)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        MeSectionTitle(title: "今日")
                        HStack(alignment: .top, spacing: SkyTheme.Spacing.related) {
                            stat("心率", value: "\(Int(health.heartRate.rounded()))", unit: "次/分", sample: health.heartIsSample)
                            stat("睡眠", value: String(format: "%.1f", health.sleepHours), unit: "小时", sample: health.sleepIsSample)
                            stat("步数", value: "\(health.steps)", unit: "步", sample: health.stepsAreSample)
                        }
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    }
                    .meModule()
                    VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                        MeSectionTitle(title: "训练估计")
                        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                            Text("不是医疗建议")
                                .font(SkyTheme.Font.footnote)
                                .foregroundStyle(SkyTheme.Color.secondary)
                            estimate("体能储备", "\(app.estimate.reserve)")
                            estimate("训练负荷", "\(app.estimate.recentLoad)")
                            estimate("休息时间建议", app.estimate.restHint)
                            Text("近 7 日负荷来自每次的训练时间和平均心率。")
                                .font(SkyTheme.Font.footnote)
                                .foregroundStyle(SkyTheme.Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    }
                    .meModule()
                    Button("重新读取", action: reload)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin, alignment: .leading)
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                        .meModule()
                }
                .padding(.top, gap)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .task { await health.refresh() }
    }

    private func reload() {
        Task { await health.refresh() }
    }

    private func stat(_ title: String, value: String, unit: String, sample: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
            Text(value)
                .font(SkyTheme.Font.title2)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
            Text(sample ? "示例" : " ")
                .font(SkyTheme.Font.caption)
                .foregroundStyle(sample ? SkyTheme.Color.primary : Color.clear)
                .accessibilityHidden(!sample)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value) \(unit)\(sample ? "，示例" : "")")
    }

    private func estimate(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
            Text(title)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.ink)
            Spacer(minLength: SkyTheme.Spacing.related)
            Text(value)
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.primary)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct MeTrainingAuthorizationScreen: View {
    @State private var status = MeTrainingShareState.notDetermined
    @State private var busy = false
    @State private var notice: MeNotice?

    var body: some View {
        MePushScreen(title: "训练授权") {
            ScrollView {
                VStack(alignment: .leading, spacing: SkyTheme.Spacing.screenInset) {
                    Text(status.title)
                        .font(SkyTheme.Font.title2)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .padding(.top, SkyTheme.Spacing.section)
                    Text(status.detail)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    MeCapsuleButton(title: busy ? "请求中" : "请求授权", action: request)
                        .disabled(busy || status == .unavailable)
                        .opacity(busy || status == .unavailable ? 0.72 : 1)
                    if let notice {
                        Text(notice.text)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(notice.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .task { status = AppleHealth.workoutShareAuthorization() }
    }

    private func request() {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                try await AppleHealth.authorize()
                notice = .success("已向系统请求授权。")
            } catch {
                notice = .failure("这台设备没有健康数据，授权请求没有发出。")
            }
            status = AppleHealth.workoutShareAuthorization()
        }
    }
}

struct MeNotificationScreen: View {
    @EnvironmentObject private var app: PhoneAppState

    var body: some View {
        MePushScreen(title: "通知设置") {
            ScrollView {
                let gap = SkyTheme.Spacing.section / 2
                VStack(alignment: .leading, spacing: gap) {
                    VStack(alignment: .leading, spacing: 0) {
                        MeSectionTitle(title: "通知")
                        ForEach(MeNotificationPreference.allCases) { kind in
                            Toggle(isOn: binding(kind)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(kind.title)
                                        .font(SkyTheme.Font.headline)
                                        .foregroundStyle(SkyTheme.Color.ink)
                                    Text(kind.detail)
                                        .font(SkyTheme.Font.footnote)
                                        .foregroundStyle(SkyTheme.Color.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 4)
                            }
                            .tint(SkyTheme.Color.primary)
                            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                            .frame(minHeight: SkyTheme.Spacing.listRowMin)
                        }
                    }
                    .meModule()
                    Text(MeProfileCopy.notificationFootnote)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                }
                .padding(.top, gap)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .task { await app.refreshNotificationConfig() }
    }

    private func binding(_ kind: MeNotificationPreference) -> Binding<Bool> {
        Binding(
            get: { kind.isOn() },
            set: { on in
                kind.setOn(on)
                Task { await app.syncNotificationConfig() }
            }
        )
    }
}

struct MeSDKListScreen: View {
    var body: some View {
        MePushScreen(title: "第三方 SDK 清单") {
            ScrollView {
                let gap = SkyTheme.Spacing.section / 2
                VStack(alignment: .leading, spacing: gap) {
                    VStack(alignment: .leading, spacing: 12) {
                        MeSectionTitle(title: "说明")
                        Text(MeSDKCatalog.intro)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    }
                    .meModule()
                    VStack(alignment: .leading, spacing: 0) {
                        MeSectionTitle(title: "外部服务")
                        ForEach(MeSDKCatalog.services) { entry in
                            sdkRow(entry, badge: entry.shipsBinary ? nil : "未嵌入")
                        }
                    }
                    .meModule()
                    VStack(alignment: .leading, spacing: 0) {
                        MeSectionTitle(title: "Apple 系统框架")
                        ForEach(MeSDKCatalog.appleFrameworks) { entry in
                            sdkRow(entry, badge: "系统")
                        }
                    }
                    .meModule()
                }
                .padding(.top, gap)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func sdkRow(_ entry: MeSDKEntry, badge: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: SkyTheme.Spacing.related) {
                Text(entry.name)
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                Spacer(minLength: SkyTheme.Spacing.related)
                if let badge {
                    Text(badge)
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
            Text(entry.provider)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
            Text(entry.purpose)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.ink)
            Text(entry.data)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Rows are `HeartRateZoneMath.bands(profile)`.
/// Max HR and heart-rate reserve are 5 rows. Lactate threshold is 7 when an LTHR anchor is set,
/// and falls back to the max-HR table (5) when it is missing.
struct MeHeartRateZonesScreen: View {
    @EnvironmentObject private var app: PhoneAppState
    @State private var profile: HeartRateZoneProfile
    @State private var recalculating = false
    @State private var notice: String?

    init() {
        _profile = State(initialValue: HeartRateZoneStore.persisted())
    }

    var body: some View {
        MePushScreen(title: "心率区间") {
            ScrollView {
                let gap = SkyTheme.Spacing.section / 2
                let bands = HeartRateZoneMath.bands(profile)
                let paceBands = PaceZoneMath.bands(profile)
                VStack(alignment: .leading, spacing: gap) {
                    methodModule
                    bandModule(bands)
                    paceBandModule(paceBands)
                    anchorModule
                    VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                        Text("训练估计，不是医疗建议。")
                        Text("更换计算方式或锚点后，训练负荷和心率区间按当前配置重算。")
                    }
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                }
                .padding(.top, gap)
                .padding(.bottom, SkyTheme.Spacing.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .disabled(recalculating)
        }
        .onAppear { profile = app.heartRateZones.profile }
        .task { try? await AppleHealth.authorize() }
    }

    private var methodModule: some View {
        VStack(alignment: .leading, spacing: 0) {
            MeSectionTitle(title: "计算方式")
            ForEach(HeartRateZoneMethod.allCases, id: \.self) { method in
                methodRow(method)
            }
            let copy = HeartRateZoneMath.methodCopy(profile.method)
            VStack(alignment: .leading, spacing: 4) {
                Text(copy.body)
                Text("用途：\(copy.use)")
            }
            .font(SkyTheme.Font.footnote)
            .foregroundStyle(SkyTheme.Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            .padding(.top, SkyTheme.Spacing.related)
            .padding(.bottom, 4)
        }
        .meModule()
    }

    private func methodRow(_ method: HeartRateZoneMethod) -> some View {
        let copy = HeartRateZoneMath.methodCopy(method)
        let selected = profile.method == method
        return Button {
            guard profile.method != method else { return }
            var next = profile
            next.method = method
            commit(next)
        } label: {
            HStack(alignment: .center, spacing: SkyTheme.Spacing.related) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.title)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                    if let requirement = requirement(method) {
                        Text(requirement)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(SkyTheme.Color.secondary)
                    }
                }
                Spacer(minLength: SkyTheme.Spacing.related)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.primary)
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            .frame(minHeight: SkyTheme.Spacing.listRowMin)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : AccessibilityTraits())
    }

    private func bandModule(_ bands: [ZoneBand]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MeSectionTitle(title: "当前边界", trailing: "\(bands.count) 区")
            if let fallback = fallbackNote {
                Text(fallback)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    .padding(.bottom, 4)
            }
            ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                bandRow(band, index: index, count: bands.count)
            }
        }
        .meModule()
    }

    private func paceBandModule(_ bands: [ZoneBand]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MeSectionTitle(title: "当前配速边界", trailing: "\(bands.count) 区")
            if let fallback = paceFallbackNote {
                Text(fallback)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    .padding(.bottom, 4)
            }
            ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                bandRow(band, index: index, count: bands.count)
            }
        }
        .meModule()
    }

    private var paceFallbackNote: String? {
        profile.thresholdPace.effective == nil ? "未设置阈配速，按默认边界显示。" : nil
    }

    private func bandRow(_ band: ZoneBand, index: Int, count: Int) -> some View {
        let fills = SkyTheme.Color.Zone.marks(forZoneCount: count)
        let labels = SkyTheme.Color.Zone.Label.marks(forZoneCount: count)
        let fill = index < fills.count ? fills[index] : (fills.last ?? SkyTheme.Color.primary)
        let label = index < labels.count ? labels[index] : SkyTheme.Color.ink
        return HStack(spacing: SkyTheme.Spacing.related) {
            Circle()
                .fill(fill)
                .frame(width: 8, height: 8)
            Text(band.name)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(label)
            Spacer(minLength: SkyTheme.Spacing.related)
            Text(band.range)
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.ink)
                .monospacedDigit()
        }
        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    private var anchorModule: some View {
        VStack(alignment: .leading, spacing: 4) {
            MeSectionTitle(title: "锚点")
            ForEach(MeHeartRateAnchorKind.allCases) { kind in
                MeHeartRateAnchorEditor(kind: kind, anchor: kind.anchor(in: profile)) { updated in
                    var next = profile
                    kind.write(updated, to: &next)
                    commit(next)
                }
            }
            MeThresholdPaceEditor(anchor: profile.thresholdPace) { updated in
                var next = profile
                next.thresholdPace = updated
                commit(next)
            }
            MeCapsuleButton(title: recalculating ? "计算中" : "重新计算", action: recalculate)
                .disabled(recalculating)
                .opacity(recalculating ? 0.72 : 1)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                .padding(.top, SkyTheme.Spacing.related)
            if let notice {
                Text(notice)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            }
        }
        .meModule()
    }

    private var fallbackNote: String? {
        switch profile.method {
        case .maxHR:
            return profile.max.effective == nil ? "没有最大心率，边界按 190 显示。" : nil
        case .heartRateReserve:
            guard profile.resting.effective != nil, profile.max.effective != nil else {
                return profile.max.effective == nil
                    ? "需静息与最大心率。暂时按 190 的最大心率百分比显示。"
                    : "需静息与最大心率。暂时按最大心率百分比显示。"
            }
            return nil
        case .lactateThreshold:
            return profile.lactateThreshold.effective == nil
                ? "需乳酸阈心率。暂时按最大心率百分比显示。"
                : nil
        }
    }

    private func requirement(_ method: HeartRateZoneMethod) -> String? {
        switch method {
        case .maxHR:
            return profile.max.effective == nil ? "补全最大心率" : nil
        case .heartRateReserve:
            if profile.resting.effective == nil || profile.max.effective == nil {
                return "需静息与最大心率"
            }
            return nil
        case .lactateThreshold:
            return profile.lactateThreshold.effective == nil ? "需乳酸阈心率" : nil
        }
    }

    private func commit(_ next: HeartRateZoneProfile) {
        profile = app.saveHeartRateZoneProfile(next)
    }

    private func recalculate() {
        guard !recalculating else { return }
        recalculating = true
        notice = nil
        let baseline = profile
        Task {
            let saved = await app.recalculateHeartRateZones(keeping: baseline)
            profile = saved
            recalculating = false
            let any = saved.resting.computed != nil
                || saved.max.computed != nil
                || saved.lactateThreshold.computed != nil
                || saved.thresholdPace.computed != nil
            notice = any ? "已写入自动计算结果。" : "没有算出可用的锚点。说明里写了原因。"
        }
    }
}

private struct MeThresholdPaceEditor: View {
    var anchor: HeartRateAnchor
    var commit: (HeartRateAnchor) -> Void

    @State private var manualText: String
    @State private var showsNote = false
    @FocusState private var paceFieldFocused: Bool

    init(anchor: HeartRateAnchor, commit: @escaping (HeartRateAnchor) -> Void) {
        self.anchor = anchor
        self.commit = commit
        _manualText = State(initialValue: Format.paceInputText(anchor.manual))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: SkyTheme.Spacing.related) {
                Text("阈配速")
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                Spacer(minLength: SkyTheme.Spacing.related)
                if anchor.auto {
                    Text(readOnlyValue)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            Toggle(isOn: autoBinding) {
                Text("自动")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            .tint(SkyTheme.Color.primary)
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            if anchor.auto {
                Button(showsNote ? "收起说明" : "计算说明") {
                    showsNote.toggle()
                }
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.primary)
                .buttonStyle(.plain)
                .frame(minHeight: SkyTheme.Spacing.touchMin, alignment: .leading)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                if showsNote {
                    Text(anchor.note.isEmpty ? "还没有计算说明。点「重新计算」。" : anchor.note)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                }
            } else {
                HStack(spacing: SkyTheme.Spacing.related) {
                    TextField("分'秒\" / 秒", text: $manualText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .meInputChrome()
                        .focused($paceFieldFocused)
                        .onSubmit { commitManualText() }
                    Stepper("配速", value: stepperBinding, in: Format.paceManualSecRange)
                        .labelsHidden()
                }
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: paceFieldFocused) { _, focused in
            if !focused {
                commitManualText()
            }
        }
        .onChange(of: anchor.manual) { _, value in
            guard !paceFieldFocused else { return }
            let text = Format.paceInputText(value)
            if manualText != text {
                manualText = text
            }
        }
    }

    private var readOnlyValue: String {
        guard let sec = anchor.effective else { return "尚未计算" }
        return "\(Format.pace(sec)) /公里"
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { anchor.auto },
            set: { on in
                var next = anchor
                next.auto = on
                if !on, next.manual == nil {
                    next.manual = next.computed
                    manualText = Format.paceInputText(next.manual)
                }
                commit(next)
            }
        )
    }

    private func commitManualText() {
        let trimmed = manualText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard anchor.manual != nil else {
                manualText = ""
                return
            }
            var next = anchor
            next.manual = nil
            commit(next)
            manualText = ""
            return
        }
        guard let sec = Format.parsePaceInput(trimmed, requireCompleteClock: true) else {
            manualText = Format.paceInputText(anchor.manual)
            return
        }
        if anchor.manual == sec {
            manualText = Format.paceInputText(sec)
            return
        }
        var next = anchor
        next.manual = sec
        commit(next)
        manualText = Format.paceInputText(sec)
    }

    private var stepperBinding: Binding<Int> {
        Binding(
            get: {
                // Prefer complete uncommitted field text; incomplete clocks fall back to saved.
                let current = Format.parsePaceInput(manualText, requireCompleteClock: true)
                    ?? anchor.manual
                    ?? anchor.computed
                    ?? Double(Format.paceManualSecRange.lowerBound)
                let rounded = Int(current.rounded())
                return min(Format.paceManualSecRange.upperBound, max(Format.paceManualSecRange.lowerBound, rounded))
            },
            set: { newValue in
                paceFieldFocused = false
                var next = anchor
                next.manual = Double(newValue)
                manualText = Format.paceInputText(next.manual)
                commit(next)
            }
        )
    }
}

private enum MeHeartRateAnchorKind: String, CaseIterable, Identifiable {
    case resting
    case max
    case lactateThreshold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resting: return "静息心率"
        case .max: return "最大心率"
        case .lactateThreshold: return "乳酸阈心率"
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .resting: return 35...100
        case .max: return 120...220
        case .lactateThreshold: return 80...210
        }
    }

    func anchor(in profile: HeartRateZoneProfile) -> HeartRateAnchor {
        switch self {
        case .resting: return profile.resting
        case .max: return profile.max
        case .lactateThreshold: return profile.lactateThreshold
        }
    }

    func write(_ anchor: HeartRateAnchor, to profile: inout HeartRateZoneProfile) {
        switch self {
        case .resting: profile.resting = anchor
        case .max: profile.max = anchor
        case .lactateThreshold: profile.lactateThreshold = anchor
        }
    }
}

private struct MeHeartRateAnchorEditor: View {
    var kind: MeHeartRateAnchorKind
    var anchor: HeartRateAnchor
    var commit: (HeartRateAnchor) -> Void

    @State private var manualText: String
    @State private var showsNote = false

    init(kind: MeHeartRateAnchorKind, anchor: HeartRateAnchor, commit: @escaping (HeartRateAnchor) -> Void) {
        self.kind = kind
        self.anchor = anchor
        self.commit = commit
        _manualText = State(initialValue: Self.bpmText(anchor.manual))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: SkyTheme.Spacing.related) {
                Text(kind.title)
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                Spacer(minLength: SkyTheme.Spacing.related)
                if anchor.auto {
                    Text(readOnlyValue)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            Toggle(isOn: autoBinding) {
                Text("自动")
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            .tint(SkyTheme.Color.primary)
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            if anchor.auto {
                Button(showsNote ? "收起说明" : "计算说明") {
                    showsNote.toggle()
                }
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.primary)
                .buttonStyle(.plain)
                .frame(minHeight: SkyTheme.Spacing.touchMin, alignment: .leading)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                if showsNote {
                    Text(anchor.note.isEmpty ? "还没有计算说明。点「重新计算」。" : anchor.note)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                }
            } else {
                HStack(spacing: SkyTheme.Spacing.related) {
                    TextField("次/分", text: manualBinding)
                        .keyboardType(.numberPad)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .meInputChrome()
                    Stepper("次/分", value: stepperBinding, in: kind.range)
                        .labelsHidden()
                }
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: anchor.manual) { _, value in
            let text = Self.bpmText(value)
            if manualText != text {
                manualText = text
            }
        }
    }

    private var readOnlyValue: String {
        guard let bpm = anchor.effective else { return "尚未计算" }
        return "\(Int(bpm.rounded())) 次/分"
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { anchor.auto },
            set: { on in
                var next = anchor
                next.auto = on
                if !on, next.manual == nil {
                    next.manual = next.computed
                    manualText = Self.bpmText(next.manual)
                }
                commit(next)
            }
        )
    }

    private var manualBinding: Binding<String> {
        Binding(
            get: { manualText },
            set: { newValue in
                let filtered = String(newValue.filter(\.isNumber).prefix(3))
                manualText = filtered
                guard let bpm = Int(filtered), kind.range.contains(bpm) else { return }
                var next = anchor
                next.manual = Double(bpm)
                commit(next)
            }
        )
    }

    private var stepperBinding: Binding<Int> {
        Binding(
            get: {
                let current = anchor.manual ?? anchor.computed ?? Double(kind.range.lowerBound)
                let rounded = Int(current.rounded())
                return min(kind.range.upperBound, max(kind.range.lowerBound, rounded))
            },
            set: { newValue in
                var next = anchor
                next.manual = Double(newValue)
                manualText = String(newValue)
                commit(next)
            }
        )
    }

    private static func bpmText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return "\(Int(value.rounded()))"
    }
}
