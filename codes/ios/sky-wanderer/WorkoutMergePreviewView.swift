import MapKit
import SwiftUI

/// Confirms a merge after `WorkoutMerge.preview` has described gaps and overlaps.
struct WorkoutMergePreviewView: View {
    var records: [WorkoutRecord]
    var onCancel: () -> Void
    var onMerged: () -> Void

    @EnvironmentObject private var app: PhoneAppState
    @State private var sport: SportKind = .outdoorRunning
    @State private var preview: WorkoutMerge.Preview?
    @State private var failure: String?

    private var ordered: [WorkoutRecord] {
        records.sorted { $0.start < $1.start }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SkyTheme.Spacing.section) {
                    timeline
                    if let preview {
                        summary(preview)
                        trackMap(preview)
                        warnings(preview)
                        if preview.sportConflict {
                            sportPicker
                        }
                    }
                }
                .padding(SkyTheme.Spacing.screenInset)
            }
            .background(SkyTheme.Color.grouped.ignoresSafeArea())
            .navigationTitle("合并预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("合并为一条") {
                    confirm()
                }
                .disabled(preview?.blockedReason != nil || records.count < 2)
                .buttonStyle(.borderedProminent)
                .padding(SkyTheme.Spacing.screenInset)
            }
        }
        .onAppear {
            let built = WorkoutMerge.preview(records: records, forceLongGap: false)
            preview = built
            sport = built.suggestedSport
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            ForEach(ordered) { workout in
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.sport.title)
                        .font(SkyTheme.Font.subheadline)
                    Text("\(Format.time(workout.start)) – \(Format.time(workout.end))")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
            }
        }
    }

    private func summary(_ preview: WorkoutMerge.Preview) -> some View {
        let built = WorkoutMerge.build(records: records, sport: sport, forceLongGap: false)
        return VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            Text(sport.title)
                .font(SkyTheme.Font.headline)
            if let record = built.record {
                Text("\(Format.kilometers(record.distanceMeters)) 公里")
                Text("训练 \(Format.clock(record.trainingDuration)) · 经过 \(Format.clock(record.elapsedDuration))")
                Text("负荷 \(record.sessionLoad) · 评分 \(AnalysisScore.session(record).composite)")
            }
            if let reason = preview.blockedReason {
                Text(reason)
                    .foregroundStyle(SkyTheme.Color.danger)
            }
        }
        .font(SkyTheme.Font.footnote)
    }

    private func trackMap(_ preview: WorkoutMerge.Preview) -> some View {
        let built = WorkoutMerge.build(records: records, sport: sport, forceLongGap: false)
        let coordinates = built.track.map(\.coordinate)
        return Map {
            if coordinates.count >= 2 {
                MapPolyline(coordinates: coordinates)
                    .stroke(SkyTheme.Color.ink, lineWidth: 3)
            } else if let only = coordinates.first {
                Marker("起点", coordinate: only)
            }
            ForEach(Array(gapChords(preview).enumerated()), id: \.offset) { _, chord in
                MapPolyline(coordinates: chord)
                    .stroke(SkyTheme.Color.secondary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .frame(height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func gapChords(_ preview: WorkoutMerge.Preview) -> [[CLLocationCoordinate2D]] {
        let survivors = preview.survivors
        guard survivors.count >= 2 else { return [] }
        var chords: [[CLLocationCoordinate2D]] = []
        for index in 0..<(survivors.count - 1) {
            let gap = survivors[index + 1].start.timeIntervalSince(survivors[index].end)
            guard gap > WorkoutMerge.gapIgnoreSeconds else { continue }
            guard let left = records.first(where: { $0.id == survivors[index].sourceID }),
                  let right = records.first(where: { $0.id == survivors[index + 1].sourceID }) else { continue }
            let leftPoints = app.routePoints(for: left)
            let rightPoints = app.routePoints(for: right)
            guard let end = leftPoints.last, let start = rightPoints.first else { continue }
            chords.append([end.coordinate, start.coordinate])
        }
        return chords
    }

    private func warnings(_ preview: WorkoutMerge.Preview) -> some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            ForEach(Array(preview.warnings.enumerated()), id: \.offset) { _, warning in
                Text(warning)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
            }
            if let failure {
                Text(failure)
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.danger)
            }
            if hasOverlap {
                Text("有时间重叠，将按规则裁剪")
                    .font(SkyTheme.Font.footnote)
            }
        }
    }

    private var hasOverlap: Bool {
        let rows = ordered
        for index in 0..<rows.count {
            for other in (index + 1)..<rows.count {
                if rows[index].start < rows[other].end && rows[other].start < rows[index].end {
                    return true
                }
            }
        }
        return false
    }

    private var sportPicker: some View {
        Picker("主运动类型", selection: $sport) {
            ForEach(SportKind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
    }

    private func confirm() {
        if app.mergeWorkouts(ids: records.map(\.id), sport: sport, forceLongGap: false) != nil {
            onMerged()
        } else {
            failure = app.banner.isEmpty ? "没有合并" : app.banner
        }
    }
}
