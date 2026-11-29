import SwiftUI
import UniformTypeIdentifiers

/// Bottom sheet: add row first, then checkpoints with a leading drag handle, then a pinned finish row.
struct RouteCheckpointListSheet: View {
    @EnvironmentObject private var app: PhoneAppState
    @Environment(\.dismiss) private var dismiss

    var routeID: String
    var onEdit: (RouteFactEditTarget) -> Void
    var onCreate: () -> Void

    @State private var rows: [CheckpointListRow] = []
    @State private var draggingID: Int?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        onCreate()
                        dismiss()
                    } label: {
                        Label("添加检查点", systemImage: "plus")
                            .font(SkyTheme.Font.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(SkyTheme.Color.primary)
                    }
                    .accessibilityLabel("添加检查点")
                }

                Section {
                    ForEach(rows) { row in
                        checkpointRow(row)
                            .onDrop(
                                of: [UTType.plainText],
                                delegate: CheckpointDropRelay(
                                    rowID: row.id,
                                    rows: $rows,
                                    draggingID: $draggingID,
                                    onCommit: commitOrder
                                )
                            )
                    }

                    if let finish = finishTitle {
                        Button {
                            onEdit(.finish)
                            dismiss()
                        } label: {
                            HStack(spacing: SkyTheme.Spacing.related) {
                                Color.clear
                                    .frame(width: 22, height: 22)
                                Text(finish)
                                    .font(SkyTheme.Font.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(SkyTheme.Color.ink)
                                Spacer(minLength: 8)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("编辑终点")
                    }
                }
            }
            .navigationTitle("检查点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear(perform: reload)
        .onChange(of: app.savedRoutes) { _, _ in
            reload()
        }
    }

    private func checkpointRow(_ row: CheckpointListRow) -> some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.secondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .onDrag {
                    draggingID = row.id
                    return NSItemProvider(object: String(row.id) as NSString)
                } preview: {
                    Text(row.title)
                        .font(SkyTheme.Font.body)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .accessibilityLabel("拖拽排序")

            Button {
                onEdit(row.target)
                dismiss()
            } label: {
                Text(row.title)
                    .font(SkyTheme.Font.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("编辑此检查点")
        }
        .opacity(draggingID == row.id ? 0.45 : 1)
    }

    private var finishTitle: String? {
        guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else { return nil }
        guard RouteCheckpoints.finish(waypoints: route.waypoints, points: route.points) != nil else {
            return nil
        }
        return RouteFinishProgress.title
    }

    private func reload() {
        guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else {
            rows = []
            return
        }
        rows = RouteCheckpoints.progress(waypoints: route.waypoints, points: route.points).map { progress in
            let shown = RouteFacts.displayWaypoint(progress, route: route)
            return CheckpointListRow(
                id: progress.id,
                title: shown.name,
                target: .waypoint(progress.id)
            )
        }
    }

    private func commitOrder(_ orderedIDs: [Int]) {
        guard var route = app.savedRoutes.first(where: { $0.id == routeID }) else { return }
        RouteCheckpoints.applyProgressOrder(&route, orderedIDs: orderedIDs)
        app.updateRouteWaypoints(
            id: route.id,
            waypoints: route.waypoints,
            factOverrides: route.factOverrides
        )
        reload()
    }
}

private struct CheckpointListRow: Identifiable, Hashable {
    var id: Int
    var title: String
    var target: RouteFactEditTarget
}

private struct CheckpointDropRelay: DropDelegate {
    var rowID: Int
    @Binding var rows: [CheckpointListRow]
    @Binding var draggingID: Int?
    var onCommit: ([Int]) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingID,
              draggingID != rowID,
              let from = rows.firstIndex(where: { $0.id == draggingID }),
              let to = rows.firstIndex(where: { $0.id == rowID }),
              from != to else { return }
        withAnimation(.snappy(duration: 0.18)) {
            rows.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { draggingID = nil }
        onCommit(rows.map(\.id))
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
