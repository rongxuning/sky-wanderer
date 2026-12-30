import SwiftUI

enum RouteFactEditTarget: Identifiable, Hashable {
    case totals
    case waypoint(Int)
    case finish
    /// Empty form that inserts a new checkpoint on save.
    case create

    var id: String {
        switch self {
        case .totals:
            return "totals"
        case .waypoint(let index):
            return "waypoint-\(index)"
        case .finish:
            return "finish"
        case .create:
            return "create"
        }
    }
}

/// Edits the fields on one route-detail card. Blank fields clear that override.
/// Segment and cumulative values are saved separately. The GPX file is not changed.
struct RouteFactEditSheet: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss

    var routeID: String
    var target: RouteFactEditTarget

    @State private var routeName = ""
    @State private var name = ""
    @State private var creator = ""
    @State private var cutoff = ""
    @State private var distance = ""
    @State private var ascent = ""
    @State private var descent = ""
    @State private var peak = ""
    @State private var segmentDistance = ""
    @State private var segmentAscent = ""
    @State private var segmentDescent = ""
    @State private var cumulativeDistance = ""
    @State private var cumulativeAscent = ""
    @State private var cumulativeDescent = ""
    @State private var error: String?
    @State private var loaded = false
    /// Open fully expanded so the form and keyboard sit together.
    @State private var detent: PresentationDetent = .large
    @FocusState private var focusedField: Field?
    /// Cancelled if the user dismisses focus or the sheet before the delay fires.
    @State private var openKeyboardTask: Task<Void, Never>?

    private enum Field: Hashable {
        case routeName
        case creator
        case name
        case cutoff
        case distance
        case ascent
        case descent
        case peak
        case segmentDistance
        case segmentAscent
        case segmentDescent
        case cumulativeDistance
        case cumulativeAscent
        case cumulativeDescent
    }

    var body: some View {
        NavigationStack {
            Form {
                switch target {
                case .totals:
                    totalsFields
                case .waypoint, .create:
                    waypointFields(showsName: true)
                case .finish:
                    waypointFields(showsName: false)
                }
                if let error {
                    Text(error)
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.danger)
                }
                Text(footnote)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        endEditing()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        endEditing()
                        save()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        endEditing()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onAppear {
            load()
            openKeyboard()
        }
        .onDisappear {
            cancelOpenKeyboard()
        }
    }

    private var primaryField: Field {
        switch target {
        case .totals:
            return .routeName
        case .waypoint, .create:
            return .name
        case .finish:
            return .cutoff
        }
    }

    /// Focus the first field after the sheet animation so the system keyboard rises with it.
    private func openKeyboard() {
        cancelOpenKeyboard()
        guard focusedField == nil else { return }
        openKeyboardTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            guard focusedField == nil else { return }
            focusedField = primaryField
        }
    }

    private func endEditing() {
        cancelOpenKeyboard()
        focusedField = nil
    }

    private func cancelOpenKeyboard() {
        openKeyboardTask?.cancel()
        openKeyboardTask = nil
    }

    private var title: String {
        switch target {
        case .totals:
            return "编辑总数据"
        case .waypoint(let id):
            guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else { return "编辑检查点" }
            guard let row = RouteFacts.waypointCard(id: id, route: route) else { return "编辑检查点" }
            return "编辑 \(RouteFacts.displayWaypoint(row, route: route).name)"
        case .finish:
            return "编辑终点"
        case .create:
            return "创建检查点"
        }
    }

    private var footnote: String {
        switch target {
        case .totals:
            return "路线名称不能为空。创建人留空显示为未知。指标留空并保存会恢复为轨迹计算值。"
        case .waypoint, .finish:
            return "留空并保存会恢复为轨迹计算值。分段和累积各自保存，改一边不会改另一边。"
        case .create:
            return "名称留空会自动编号。新检查点放在轨迹上最长空段的中点。指标留空使用轨迹计算值。"
        }
    }

    private var totalsFields: some View {
        Group {
            textField("路线名称", text: $routeName, field: .routeName, placeholder: "路线名称")
            textField("创建人", text: $creator, field: .creator, placeholder: "未知")
            numberField("距离", text: $distance, field: .distance, unit: "公里")
            numberField("爬升", text: $ascent, field: .ascent, unit: "米")
            numberField("下降", text: $descent, field: .descent, unit: "米")
            numberField("最高海拔", text: $peak, field: .peak, unit: "米")
        }
    }

    @ViewBuilder
    private func waypointFields(showsName: Bool) -> some View {
        if showsName {
            textField("名称", text: $name, field: .name)
        }
        textField("关门时间", text: $cutoff, field: .cutoff)
        Section("本段") {
            numberField("距离", text: $segmentDistance, field: .segmentDistance, unit: "公里")
            numberField("爬升", text: $segmentAscent, field: .segmentAscent, unit: "米")
            numberField("下降", text: $segmentDescent, field: .segmentDescent, unit: "米")
        }
        Section("累积") {
            numberField("累积距离", text: $cumulativeDistance, field: .cumulativeDistance, unit: "公里")
            numberField("累积爬升", text: $cumulativeAscent, field: .cumulativeAscent, unit: "米")
            numberField("累积下降", text: $cumulativeDescent, field: .cumulativeDescent, unit: "米")
        }
    }

    private func textField(
        _ label: String,
        text: Binding<String>,
        field: Field,
        placeholder: String = "留空恢复"
    ) -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: field)
        }
    }

    private func numberField(
        _ label: String,
        text: Binding<String>,
        field: Field,
        unit: String
    ) -> some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                TextField("留空恢复", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focusedField, equals: field)
                Text(unit)
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else { return }
        switch target {
        case .totals:
            let totals = RouteFacts.displayTotals(route)
            routeName = route.name
            creator = route.creator.trimmingCharacters(in: .whitespacesAndNewlines)
            distance = Format.kilometers(totals.distanceMeters)
            ascent = metersText(totals.ascentMeters)
            descent = metersText(totals.descentMeters)
            peak = totals.maxElevationMeters.map(metersText) ?? ""
        case .waypoint(let id):
            guard let row = RouteFacts.waypointCard(id: id, route: route) else { return }
            let shown = RouteFacts.displayWaypoint(row, route: route)
            name = shown.name
            cutoff = shown.cutoff ?? ""
            segmentDistance = Format.kilometers(shown.segmentDistanceMeters)
            segmentAscent = metersText(shown.segmentAscentMeters)
            segmentDescent = metersText(shown.segmentDescentMeters)
            cumulativeDistance = Format.kilometers(shown.cumulativeDistanceMeters)
            cumulativeAscent = metersText(shown.cumulativeAscentMeters)
            cumulativeDescent = metersText(shown.cumulativeDescentMeters)
        case .create:
            name = ""
            cutoff = ""
            segmentDistance = ""
            segmentAscent = ""
            segmentDescent = ""
            cumulativeDistance = ""
            cumulativeAscent = ""
            cumulativeDescent = ""
        case .finish:
            guard let finish = RouteCheckpoints.finish(
                waypoints: route.waypoints,
                points: RouteTrackStore.points(for: route),
                method: route.climbMethod ?? .step
            ) else { return }
            let shown = RouteFacts.displayFinish(finish, route: route)
            cutoff = shown.cutoff ?? ""
            segmentDistance = Format.kilometers(shown.segmentDistanceMeters)
            segmentAscent = metersText(shown.segmentAscentMeters)
            segmentDescent = metersText(shown.segmentDescentMeters)
            cumulativeDistance = Format.kilometers(shown.cumulativeDistanceMeters)
            cumulativeAscent = metersText(shown.cumulativeAscentMeters)
            cumulativeDescent = metersText(shown.cumulativeDescentMeters)
        }
    }

    private func save() {
        guard var route = app.savedRoutes.first(where: { $0.id == routeID }) else {
            dismiss()
            return
        }
        switch target {
        case .totals:
            let trimmedName = routeName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                error = "请填写路线名称。"
                return
            }
            let distanceChange = RouteFacts.parseMeters(distance, kilometers: true)
            let ascentChange = RouteFacts.parseMeters(ascent, kilometers: false)
            let descentChange = RouteFacts.parseMeters(descent, kilometers: false)
            let peakChange = RouteFacts.parseMeters(peak, kilometers: false)
            guard valid(distanceChange, ascentChange, descentChange, peakChange) else { return }
            RouteFacts.applyTotals(
                &route,
                distance: distanceChange,
                ascent: ascentChange,
                descent: descentChange,
                maxElevation: peakChange
            )
            app.renameRoute(id: route.id, name: trimmedName)
            app.updateRouteCreator(id: route.id, creator: creator)
        case .waypoint(let id):
            guard let row = RouteFacts.waypointCard(id: id, route: route) else {
                dismiss()
                return
            }
            let segmentDistanceChange = RouteFacts.parseMeters(segmentDistance, kilometers: true)
            let segmentAscentChange = RouteFacts.parseMeters(segmentAscent, kilometers: false)
            let segmentDescentChange = RouteFacts.parseMeters(segmentDescent, kilometers: false)
            let cumulativeDistanceChange = RouteFacts.parseMeters(cumulativeDistance, kilometers: true)
            let cumulativeAscentChange = RouteFacts.parseMeters(cumulativeAscent, kilometers: false)
            let cumulativeDescentChange = RouteFacts.parseMeters(cumulativeDescent, kilometers: false)
            guard valid(
                segmentDistanceChange,
                segmentAscentChange,
                segmentDescentChange,
                cumulativeDistanceChange,
                cumulativeAscentChange,
                cumulativeDescentChange
            ) else { return }
            RouteFacts.applyWaypoint(
                &route,
                progress: row,
                name: RouteFacts.parseLabel(name),
                cutoff: RouteFacts.parseLabel(cutoff),
                segmentDistance: segmentDistanceChange,
                segmentAscent: segmentAscentChange,
                segmentDescent: segmentDescentChange,
                cumulativeDistance: cumulativeDistanceChange,
                cumulativeAscent: cumulativeAscentChange,
                cumulativeDescent: cumulativeDescentChange
            )
        case .finish:
            guard RouteCheckpoints.finish(
                waypoints: route.waypoints,
                points: RouteTrackStore.points(for: route),
                method: route.climbMethod ?? .step
            ) != nil else {
                dismiss()
                return
            }
            let segmentDistanceChange = RouteFacts.parseMeters(segmentDistance, kilometers: true)
            let segmentAscentChange = RouteFacts.parseMeters(segmentAscent, kilometers: false)
            let segmentDescentChange = RouteFacts.parseMeters(segmentDescent, kilometers: false)
            let cumulativeDistanceChange = RouteFacts.parseMeters(cumulativeDistance, kilometers: true)
            let cumulativeAscentChange = RouteFacts.parseMeters(cumulativeAscent, kilometers: false)
            let cumulativeDescentChange = RouteFacts.parseMeters(cumulativeDescent, kilometers: false)
            guard valid(
                segmentDistanceChange,
                segmentAscentChange,
                segmentDescentChange,
                cumulativeDistanceChange,
                cumulativeAscentChange,
                cumulativeDescentChange
            ) else { return }
            RouteFacts.applyFinish(
                &route,
                cutoff: RouteFacts.parseLabel(cutoff),
                segmentDistance: segmentDistanceChange,
                segmentAscent: segmentAscentChange,
                segmentDescent: segmentDescentChange,
                cumulativeDistance: cumulativeDistanceChange,
                cumulativeAscent: cumulativeAscentChange,
                cumulativeDescent: cumulativeDescentChange
            )
        case .create:
            let segmentDistanceChange = RouteFacts.parseMeters(segmentDistance, kilometers: true)
            let segmentAscentChange = RouteFacts.parseMeters(segmentAscent, kilometers: false)
            let segmentDescentChange = RouteFacts.parseMeters(segmentDescent, kilometers: false)
            let cumulativeDistanceChange = RouteFacts.parseMeters(cumulativeDistance, kilometers: true)
            let cumulativeAscentChange = RouteFacts.parseMeters(cumulativeAscent, kilometers: false)
            let cumulativeDescentChange = RouteFacts.parseMeters(cumulativeDescent, kilometers: false)
            guard valid(
                segmentDistanceChange,
                segmentAscentChange,
                segmentDescentChange,
                cumulativeDistanceChange,
                cumulativeAscentChange,
                cumulativeDescentChange
            ) else { return }
            let cutoffChange = RouteFacts.parseLabel(cutoff)
            let cutoffValue: String?
            switch cutoffChange {
            case .clear:
                cutoffValue = nil
            case .set(let text):
                cutoffValue = text
            }
            guard let created = RouteCheckpoints.insert(
                &route,
                name: name,
                cutoff: cutoffValue
            ) else {
                SkyTip.show("这条路线没有轨迹点，无法创建检查点。")
                return
            }
            RouteFacts.applyWaypoint(
                &route,
                progress: created,
                name: .clear,
                cutoff: .clear,
                segmentDistance: segmentDistanceChange,
                segmentAscent: segmentAscentChange,
                segmentDescent: segmentDescentChange,
                cumulativeDistance: cumulativeDistanceChange,
                cumulativeAscent: cumulativeAscentChange,
                cumulativeDescent: cumulativeDescentChange
            )
            app.updateRouteWaypoints(
                id: route.id,
                waypoints: route.waypoints,
                factOverrides: route.factOverrides
            )
            dismiss()
            return
        }
        app.saveRouteFactOverrides(id: route.id, overrides: route.factOverrides)
        dismiss()
    }

    private func valid(_ changes: RouteFactFieldChange...) -> Bool {
        if changes.contains(where: { if case .invalid = $0 { return true }; return false }) {
            error = "请填写不小于 0 的数字，或留空恢复计算值。"
            return false
        }
        error = nil
        return true
    }

    private func metersText(_ meters: Double) -> String {
        String(Int(meters.rounded()))
    }
}
