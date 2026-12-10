import SwiftUI

enum WatchMePush: Hashable {
    case health
    case heartRateZones
    case trainingAuthorization
    case notifications
    case sdkList
}

struct WatchMeHomeView: View {
    @EnvironmentObject private var app: WatchAppState

    private var estimate: TrainingEstimateSummary {
        app.estimate()
    }

    var body: some View {
        List {
            Section("健康与训练") {
                NavigationLink(value: WatchMePush.health) {
                    Label("健康", systemImage: "heart")
                }
                NavigationLink(value: WatchMePush.heartRateZones) {
                    Label("心率区间", systemImage: "waveform.path.ecg")
                }
                NavigationLink(value: WatchMePush.trainingAuthorization) {
                    Label("训练授权", systemImage: "figure.run")
                }
            }
            Section("隐私") {
                NavigationLink(value: WatchMePush.notifications) {
                    Label("通知设置", systemImage: "bell")
                }
                NavigationLink(value: WatchMePush.sdkList) {
                    Label("第三方 SDK 清单", systemImage: "list.bullet.rectangle")
                }
            }
            Section("训练估计") {
                Text("体能储备 \(estimate.reserve)")
                Text("训练负荷 \(estimate.recentLoad)")
                Text(estimate.restHint)
                Text("不是医疗建议")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
        }
        .navigationTitle("我的")
        .navigationDestination(for: WatchMePush.self) { push in
            switch push {
            case .health:
                WatchMeHealthView()
            case .heartRateZones:
                WatchMeHeartRateZonesView()
            case .trainingAuthorization:
                WatchMeTrainingAuthView()
            case .notifications:
                WatchMeNotificationsView()
            case .sdkList:
                WatchMeSDKListView()
            }
        }
    }
}

struct WatchMeHealthView: View {
    @State private var heart = 72.0
    @State private var sleep = 7.4
    @State private var steps = 6420
    @State private var heartSample = true
    @State private var sleepSample = true
    @State private var stepsSample = true
    @State private var note = ""

    var body: some View {
        List {
            if !note.isEmpty {
                Text(note)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
            LabeledContent("心率") {
                Text("\(Int(heart.rounded()))\(heartSample ? " 示例" : "")")
                    .foregroundStyle(Color.skyMetricHeart)
            }
            LabeledContent("睡眠") {
                Text(String(format: "%.1f 小时%@", sleep, sleepSample ? " 示例" : ""))
            }
            LabeledContent("步数") {
                Text("\(steps)\(stepsSample ? " 示例" : "")")
            }
            Button("重新读取") {
                Task { await reload() }
            }
        }
        .navigationTitle("健康")
        .task { await reload() }
    }

    private func reload() async {
        guard AppleHealth.available else {
            note = "这台设备没有健康数据，下面是示例。"
            return
        }
        do {
            try await AppleHealth.authorize()
        } catch {
            note = "健康授权没有完成，下面是示例。"
            return
        }
        note = ""
        let day = await AppleHealth.today()
        if let value = day.heartRate, value > 0 {
            heart = value
            heartSample = false
        }
        if let value = day.sleepHours, value > 0 {
            sleep = value
            sleepSample = false
        }
        if let value = day.steps {
            steps = value
            stepsSample = false
        }
    }
}

struct WatchMeTrainingAuthView: View {
    @State private var status = MeTrainingShareState.notDetermined
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        List {
            Text(status.title)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
            Text(status.detail)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.omniMuted)
            Button(busy ? "请求中" : "请求授权") {
                request()
            }
            .disabled(busy || status == .unavailable)
            if let message {
                Text(message)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniCobalt)
            }
        }
        .navigationTitle("训练授权")
        .task { status = AppleHealth.workoutShareAuthorization() }
    }

    private func request() {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                try await AppleHealth.authorize()
                message = "已向系统请求授权。"
            } catch {
                message = "这台设备没有健康数据，授权请求没有发出。"
            }
            status = AppleHealth.workoutShareAuthorization()
        }
    }
}

struct WatchMeNotificationsView: View {
    var body: some View {
        List {
            ForEach(MeNotificationPreference.allCases) { kind in
                Toggle(isOn: binding(kind)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                        Text(kind.detail)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.omniMuted)
                    }
                }
            }
            Text(MeProfileCopy.notificationFootnote)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.omniMuted)
        }
        .navigationTitle("通知设置")
    }

    private func binding(_ kind: MeNotificationPreference) -> Binding<Bool> {
        Binding(
            get: { kind.isOn() },
            set: { kind.setOn($0) }
        )
    }
}

struct WatchMeSDKListView: View {
    var body: some View {
        List {
            Text(MeSDKCatalog.intro)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.omniMuted)
            ForEach(MeSDKCatalog.services) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text(entry.purpose)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniCobalt)
                    Text(entry.data)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniMuted)
                }
            }
        }
        .navigationTitle("第三方 SDK")
    }
}

/// Watch list for the same profile the phone edits. Rows are `HeartRateZoneMath.bands(profile)`.
/// Max HR and heart-rate reserve are 5 rows. Lactate threshold is 7 when an LTHR anchor is set,
/// and falls back to the max-HR table (5) when it is missing.
struct WatchMeHeartRateZonesView: View {
    @EnvironmentObject private var app: WatchAppState
    @State private var recalculating = false
    @State private var notice: String?

    private var profile: HeartRateZoneProfile {
        _ = app.heartRateZoneRevision
        return app.heartRateZones.profile
    }

    var body: some View {
        let bands = HeartRateZoneMath.bands(profile)
        let paceBands = PaceZoneMath.bands(profile)
        List {
            methodSection
            bandSection(bands)
            paceBandSection(paceBands)
            anchorSection
            Section {
                Text("训练估计，不是医疗建议。")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
                Text("更换计算方式或锚点后，训练负荷和心率区间按当前配置重算。")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
        }
        .navigationTitle("心率区间")
        .disabled(recalculating)
        .task { try? await AppleHealth.authorize() }
    }

    private var methodSection: some View {
        Section("计算方式") {
            ForEach(HeartRateZoneMethod.allCases, id: \.self) { method in
                methodRow(method)
            }
            let copy = HeartRateZoneMath.methodCopy(profile.method)
            Text(copy.body)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.omniMuted)
            Text("用途：\(copy.use)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.omniMuted)
        }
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(copy.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.omniCobalt)
                    }
                }
                if let requirement = requirement(method) {
                    Text(requirement)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniMuted)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : AccessibilityTraits())
    }

    private func bandSection(_ bands: [ZoneBand]) -> some View {
        Section {
            if let fallback = fallbackNote {
                Text(fallback)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
            ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                bandRow(band, index: index, count: bands.count)
            }
        } header: {
            HStack {
                Text("当前边界")
                Spacer(minLength: 4)
                Text("\(bands.count) 区")
            }
        }
    }

    private func paceBandSection(_ bands: [ZoneBand]) -> some View {
        Section {
            if let fallback = paceFallbackNote {
                Text(fallback)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
            ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                bandRow(band, index: index, count: bands.count)
            }
        } header: {
            HStack {
                Text("当前配速边界")
                Spacer(minLength: 4)
                Text("\(bands.count) 区")
            }
        }
    }

    private var paceFallbackNote: String? {
        profile.thresholdPace.effective == nil ? "未设置阈配速，按默认边界显示。" : nil
    }

    private func bandRow(_ band: ZoneBand, index: Int, count: Int) -> some View {
        let color = WatchHeartZoneMark.color(index: index, count: count)
        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(band.name)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
            Spacer(minLength: 4)
            Text(band.range)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var anchorSection: some View {
        Section("锚点") {
            ForEach(WatchHeartRateAnchorKind.allCases) { kind in
                WatchHeartRateAnchorRow(kind: kind, anchor: kind.anchor(in: profile)) { updated in
                    var next = profile
                    kind.write(updated, to: &next)
                    commit(next)
                }
            }
            WatchThresholdPaceRow(anchor: profile.thresholdPace) { updated in
                var next = profile
                next.thresholdPace = updated
                commit(next)
            }
            Button(recalculating ? "计算中" : "重新计算") {
                recalculate()
            }
            .disabled(recalculating)
            if let notice {
                Text(notice)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
            }
        }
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
        app.saveHeartRateZoneProfile(next)
    }

    private func recalculate() {
        guard !recalculating else { return }
        recalculating = true
        notice = nil
        let baseline = profile
        Task {
            let saved = await app.recalculateHeartRateZones(keeping: baseline)
            recalculating = false
            let any = saved.resting.computed != nil
                || saved.max.computed != nil
                || saved.lactateThreshold.computed != nil
                || saved.thresholdPace.computed != nil
            notice = any ? "已写入自动计算结果。" : "没有算出可用的锚点。说明里写了原因。"
        }
    }
}

private struct WatchThresholdPaceRow: View {
    var anchor: HeartRateAnchor
    var commit: (HeartRateAnchor) -> Void

    @State private var showsNote = false
    @FocusState private var crownFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("阈配速")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer(minLength: 4)
                if anchor.auto {
                    Text(readOnlyValue)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniCobalt)
                        .monospacedDigit()
                }
            }
            Toggle(isOn: autoBinding) {
                Text("自动")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .tint(Color.omniCobalt)
            if anchor.auto {
                Button(showsNote ? "收起说明" : "计算说明") {
                    showsNote.toggle()
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                if showsNote {
                    Text(anchor.note.isEmpty ? "还没有计算说明。点「重新计算」。" : anchor.note)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniMuted)
                }
            } else {
                Stepper(value: stepperBinding, in: Format.paceManualSecRange) {
                    Text(manualLabel)
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            crownFocused = true
                            if anchor.manual == nil {
                                writeManual(displayedSeconds)
                            }
                        }
                }
                .focusable()
                .focused($crownFocused)
                .digitalCrownRotation(
                    crownBinding,
                    from: Double(Format.paceManualSecRange.lowerBound),
                    through: Double(Format.paceManualSecRange.upperBound),
                    by: 1.0,
                    sensitivity: .low,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )
                .accessibilityHint("用数字表冠或加减调整。点按数字写入当前值。")
            }
        }
    }

    private var readOnlyValue: String {
        guard let sec = anchor.effective else { return "尚未计算" }
        return "\(Format.pace(sec)) /公里"
    }

    private var manualLabel: String {
        guard let manual = anchor.manual else { return "未设置" }
        return "\(Format.pace(manual)) /公里"
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { anchor.auto },
            set: { on in
                var next = anchor
                next.auto = on
                if !on, next.manual == nil {
                    next.manual = next.computed
                }
                commit(next)
            }
        )
    }

    private var stepperBinding: Binding<Int> {
        Binding(
            get: { displayedSeconds },
            set: { newValue in
                guard Format.paceManualSecRange.contains(newValue) else { return }
                writeManual(newValue)
            }
        )
    }

    private var crownBinding: Binding<Double> {
        Binding(
            get: { Double(displayedSeconds) },
            set: { newValue in
                let rounded = Int(newValue.rounded())
                guard Format.paceManualSecRange.contains(rounded) else { return }
                if let manual = anchor.manual, Int(manual.rounded()) == rounded { return }
                if anchor.manual == nil, rounded == displayedSeconds { return }
                writeManual(rounded)
            }
        )
    }

    private var displayedSeconds: Int {
        let current = anchor.manual ?? anchor.computed ?? Double(Format.paceManualSecRange.lowerBound)
        let rounded = Int(current.rounded())
        return min(Format.paceManualSecRange.upperBound, max(Format.paceManualSecRange.lowerBound, rounded))
    }

    private func writeManual(_ seconds: Int) {
        var next = anchor
        next.manual = Double(seconds)
        next.auto = false
        commit(next)
    }
}

private enum WatchHeartRateAnchorKind: String, CaseIterable, Identifiable {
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

private struct WatchHeartRateAnchorRow: View {
    var kind: WatchHeartRateAnchorKind
    var anchor: HeartRateAnchor
    var commit: (HeartRateAnchor) -> Void

    @State private var showsNote = false
    @FocusState private var crownFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(kind.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer(minLength: 4)
                if anchor.auto {
                    Text(readOnlyValue)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniCobalt)
                        .monospacedDigit()
                }
            }
            Toggle(isOn: autoBinding) {
                Text("自动")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .tint(Color.omniCobalt)
            if anchor.auto {
                Button(showsNote ? "收起说明" : "计算说明") {
                    showsNote.toggle()
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                if showsNote {
                    Text(anchor.note.isEmpty ? "还没有计算说明。点「重新计算」。" : anchor.note)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.omniMuted)
                }
            } else {
                Stepper(value: stepperBinding, in: kind.range) {
                    Text(manualLabel)
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            crownFocused = true
                            if anchor.manual == nil {
                                writeManual(displayedBPM)
                            }
                        }
                }
                .focusable()
                .focused($crownFocused)
                .digitalCrownRotation(
                    crownBinding,
                    from: Double(kind.range.lowerBound),
                    through: Double(kind.range.upperBound),
                    by: 1.0,
                    sensitivity: .low,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )
                .accessibilityHint("用数字表冠或加减调整。点按数字写入当前值。")
            }
        }
    }

    private var readOnlyValue: String {
        guard let bpm = anchor.effective else { return "尚未计算" }
        return "\(Int(bpm.rounded())) 次/分"
    }

    private var manualLabel: String {
        guard let manual = anchor.manual else { return "未设置" }
        return "\(Int(manual.rounded())) 次/分"
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { anchor.auto },
            set: { on in
                var next = anchor
                next.auto = on
                if !on, next.manual == nil {
                    next.manual = next.computed
                }
                commit(next)
            }
        )
    }

    private var stepperBinding: Binding<Int> {
        Binding(
            get: { displayedBPM },
            set: { newValue in
                guard kind.range.contains(newValue) else { return }
                writeManual(newValue)
            }
        )
    }

    private var crownBinding: Binding<Double> {
        Binding(
            get: { Double(displayedBPM) },
            set: { newValue in
                let rounded = Int(newValue.rounded())
                guard kind.range.contains(rounded) else { return }
                if let manual = anchor.manual, Int(manual.rounded()) == rounded { return }
                // The crown reports the current detent when the row focuses. Do not
                // turn the placeholder (range minimum or computed bpm) into a saved manual.
                if anchor.manual == nil, rounded == displayedBPM { return }
                writeManual(rounded)
            }
        )
    }

    private var displayedBPM: Int {
        let current = anchor.manual ?? anchor.computed ?? Double(kind.range.lowerBound)
        let rounded = Int(current.rounded())
        return min(kind.range.upperBound, max(kind.range.lowerBound, rounded))
    }

    private func writeManual(_ bpm: Int) {
        var next = anchor
        next.manual = Double(bpm)
        next.auto = false
        commit(next)
    }
}

/// Same hexes as `SkyTheme.Color.Zone`. The watch target does not compile DesignSystem.
private enum WatchHeartZoneMark {
    static func color(index: Int, count: Int) -> Color {
        let palette = count > 5 ? seven : five
        guard index >= 0, !palette.isEmpty else { return .omniCobalt }
        if index < palette.count { return palette[index] }
        return palette[palette.count - 1]
    }

    private static let five: [Color] = [base, endurance, threshold, speed, sprintB]
    private static let seven: [Color] = [base, endurance, threshold, speed, sprintA, sprintB, sprintC]

    private static let base = Color(red: 30.0 / 255, green: 136.0 / 255, blue: 254.0 / 255)
    private static let endurance = Color(red: 27.0 / 255, green: 158.0 / 255, blue: 75.0 / 255)
    private static let threshold = Color(red: 1, green: 204.0 / 255, blue: 0)
    private static let speed = Color(red: 1, green: 140.0 / 255, blue: 0)
    private static let sprintA = Color(red: 229.0 / 255, green: 57.0 / 255, blue: 53.0 / 255)
    private static let sprintB = Color(red: 198.0 / 255, green: 40.0 / 255, blue: 40.0 / 255)
    private static let sprintC = Color(red: 142.0 / 255, green: 0, blue: 0)
}
