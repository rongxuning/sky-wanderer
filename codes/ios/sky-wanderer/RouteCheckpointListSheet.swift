import SwiftUI
import UniformTypeIdentifiers

/// Bottom sheet: add row first, then checkpoints with a leading drag handle, then a pinned finish row.
///
/// Rows reorder live while a handle is dragged. The new order is written on any drop inside the list,
/// and again before the sheet closes or hands off to another sheet, so what the list shows is what is saved.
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
                        commitPending()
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
                                delegate: CheckpointRowDropRelay(
                                    rowID: row.id,
                                    rows: $rows,
                                    draggingID: $draggingID,
                                    onCommit: commitPending
                                )
                            )
                    }

                    if let finish = finishTitle {
                        Button {
                            commitPending()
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
            .onDrop(
                of: [UTType.plainText],
                delegate: CheckpointListDropRelay(onCommit: commitPending)
            )
            .navigationTitle("检查点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        commitPending()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear(perform: reload)
        .onDisappear(perform: commitPending)
        .onChange(of: app.savedRoutes) { _, _ in
            guard draggingID == nil else { return }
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
                onEdit(editTargetAfterCommit(for: row))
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
    }

    private var finishTitle: String? {
        guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else { return nil }
        let points = RouteTrackStore.points(for: route)
        guard RouteCheckpoints.finish(waypoints: route.waypoints, points: points) != nil else {
            return nil
        }
        return RouteFinishProgress.title
    }

    private func reload() {
        guard let route = app.savedRoutes.first(where: { $0.id == routeID }) else {
            rows = []
            return
        }
        let points = RouteTrackStore.points(for: route)
        rows = RouteCheckpoints.progress(waypoints: route.waypoints, points: points).map { progress in
            let shown = RouteFacts.displayWaypoint(progress, route: route)
            return CheckpointListRow(id: progress.id, title: shown.name)
        }
    }

    /// Committing a drag renumbers checkpoints by track position, so a row's id before the commit can name
    /// a different checkpoint afterwards. The row's list position is its id after the commit.
    private func editTargetAfterCommit(for row: CheckpointListRow) -> RouteFactEditTarget {
        guard let position = rows.firstIndex(where: { $0.id == row.id }) else {
            return .waypoint(row.id)
        }
        commitPending()
        return .waypoint(position)
    }

    /// Writes the order the list is showing. Row ids are the stored order's indices, so any other
    /// sequence means a drag moved something. Safe to call repeatedly.
    private func commitPending() {
        draggingID = nil
        let ids = rows.map(\.id)
        guard ids != ids.sorted() else { return }
        guard var route = app.savedRoutes.first(where: { $0.id == routeID }) else { return }
        RouteCheckpoints.applyProgressOrder(&route, orderedIDs: ids)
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
}

private struct CheckpointRowDropRelay: DropDelegate {
    var rowID: Int
    @Binding var rows: [CheckpointListRow]
    @Binding var draggingID: Int?
    var onCommit: () -> Void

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
        onCommit()
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

/// Catches a drop that lands on the add row, the finish row, or a gap, so the live order is not left unsaved.
private struct CheckpointListDropRelay: DropDelegate {
    var onCommit: () -> Void

    func performDrop(info: DropInfo) -> Bool {
        onCommit()
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
