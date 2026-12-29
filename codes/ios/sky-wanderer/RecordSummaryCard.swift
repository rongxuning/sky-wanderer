import SwiftUI

/// Full-width record card. Fixed map plate on the left — track, start pin, or
/// the default alpine empty illustration when there is no coordinate. 力量训练 /
/// 综合训练 still map a start fix when one exists; without a fix they use the
/// same empty plate as other sports. The metrics stack keeps the same fixed
/// height as the map (`RecordListCardLayout.mapHeight`). Date sits on the right
/// of the title row. Secondary metrics are the value only; load appends TL.
/// Missing values are omitted. One to three cells use equal columns. Four
/// cells (心率、配速、负荷、评分) share the row with equal gaps. Overflowing
/// copy truncates with an ellipsis.
struct RecordSummaryCard: View, Equatable {
    var workout: WorkoutRecord
    var explainSpace: String
    var onExplainMetrics: () -> Void

    static func == (lhs: RecordSummaryCard, rhs: RecordSummaryCard) -> Bool {
        lhs.workout == rhs.workout && lhs.explainSpace == rhs.explainSpace
    }

    @ScaledMetric(relativeTo: .callout) private var sportSize: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) private var dateSize: CGFloat = 13
    /// Two points smaller than the previous 27pt primary figure.
    @ScaledMetric(relativeTo: .title) private var distanceSize: CGFloat = 25
    @ScaledMetric(relativeTo: .subheadline) private var lowerSize: CGFloat = 14

    /// Always one point larger than the date/time on the title row.
    private var durationSize: CGFloat { dateSize + 1 }

    private var secondaryMetrics: [RecordListSecondaryMetric] {
        RecordListSecondaryMetric.visible(in: workout)
    }

    private var mapWidth: CGFloat { CGFloat(RecordListCardLayout.mapWidth) }
    private var mapHeight: CGFloat { CGFloat(RecordListCardLayout.mapHeight) }

    /// Full-width bar. Today uses the pale blue `recordCard` fill; other days stay white.
    private var isToday: Bool { RecordFeedDay.isToday(workout.start) }

    private var cardFill: Color {
        isToday ? SkyTheme.Color.recordCard : SkyTheme.Color.card
    }

    var body: some View {
        HStack(alignment: .top, spacing: CGFloat(RecordListCardLayout.mapToContent)) {
            visual
                .frame(width: mapWidth, height: mapHeight)
            metrics
                .frame(
                    maxWidth: .infinity,
                    minHeight: mapHeight,
                    maxHeight: mapHeight,
                    alignment: .topLeading
                )
        }
        .padding(.leading, CGFloat(RecordListCardLayout.mapLeading))
        .padding(.trailing, CGFloat(RecordListCardLayout.contentTrailing))
        .padding(.vertical, CGFloat(RecordListCardLayout.contentInsetVertical))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(
            minHeight: CGFloat(RecordListCardLayout.standardHeight),
            maxHeight: CGFloat(RecordListCardLayout.standardHeight),
            alignment: .top
        )
        .clipped()
        .background(cardFill)
        .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("指标说明")) {
            onExplainMetrics()
        }
    }

    @ViewBuilder
    private var visual: some View {
        let kind = RecordListThumbnailKind.resolve(routeCount: workout.listThumbnailPointCount)
        // No usable coordinate — alpine empty illustration for every sport,
        // including 力量 / 综合 that would otherwise keep a blank map plate.
        if kind == .swatch {
            RecordSportSwatch(width: mapWidth, height: mapHeight)
        } else {
            RecordRouteThumbnail(
                workoutID: workout.id,
                route: workout.listThumbnailRoute,
                width: mapWidth,
                height: mapHeight,
                routePointCount: workout.listThumbnailPointCount
            )
        }
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleRow
            Spacer()
                .frame(height: CGFloat(RecordListCardLayout.titleToMiddle))
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                if showsRouteMetrics {
                    primaryMetric(
                        distanceText,
                        distanceFont,
                        SkyTheme.Color.ink,
                        alignment: .leading
                    )
                } else {
                    primaryMetric(
                        energyText,
                        distanceFont,
                        SkyTheme.Color.ink,
                        alignment: .leading
                    )
                }
                primaryMetric(
                    RecordListCardText.clock(workout.trainingDuration),
                    durationFont,
                    SkyTheme.Color.secondary,
                    alignment: .trailing
                )
            }
            .frame(height: CGFloat(RecordListCardLayout.upperLine), alignment: .bottom)
            Spacer()
                .frame(height: CGFloat(RecordListCardLayout.middleToBottom))
            secondaryRow
                .frame(height: CGFloat(RecordListCardLayout.lowerBlock), alignment: .top)
        }
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(workout.sport.title)
                .font(sportFont)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(RecordListCardText.started(workout.start))
                .font(dateFont)
                .fontWeight(isToday ? .semibold : .regular)
                .foregroundStyle(SkyTheme.Color.starryGray)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(RecordRowBox(height: RecordListCardLayout.titleLine))
    }

    private func primaryMetric(
        _ text: String,
        _ font: Font,
        _ color: Color,
        alignment: Alignment
    ) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(figureColor(text, color))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private static func frameAlignment(_ align: RecordListSecondaryColumnAlign) -> Alignment {
        switch align {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    /// One to three cells: equal columns, first leading, middles centered, last trailing.
    /// Four cells: intrinsic widths and equal gaps, so 心率 / 配速 / 负荷 / 评分
    /// are not pulled together in the middle. `RecordListEvenGapLayout` places
    /// them with `RecordListSecondarySpacing.evenGapFrames`.
    @ViewBuilder
    private var secondaryRow: some View {
        let metrics = secondaryMetrics
        if RecordListSecondaryDistribution.resolve(count: metrics.count) == .evenGaps {
            RecordListEvenGapLayout {
                ForEach(metrics) { item in
                    secondaryCell(item, expands: false)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(metrics.enumerated()), id: \.element.id) { index, item in
                    secondaryCell(
                        item,
                        expands: true,
                        alignment: Self.frameAlignment(
                            RecordListSecondaryColumnAlign.resolve(
                                index: index,
                                count: metrics.count
                            )
                        )
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func secondaryCell(
        _ item: RecordListSecondaryMetric,
        expands: Bool,
        alignment: Alignment = .leading
    ) -> some View {
        let content = secondaryWidth(
            HStack(alignment: .center, spacing: 4) {
                RecordListMetricIcon(column: item.column)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(item.value)
                        .font(lowerFont)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if item.column == .load {
                        Text(item.unit)
                            .font(lowerFont)
                            .foregroundStyle(SkyTheme.Color.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            },
            expands: expands,
            alignment: alignment
        )

        if item.column == .load || item.column == .score {
            Button(action: onExplainMetrics) {
                content
            }
            .buttonStyle(.borderless)
            .contentShape(Rectangle())
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: RecordExplainFramesKey.self,
                        value: [proxy.frame(in: .named(explainSpace))]
                    )
                }
            }
            .accessibilityHidden(true)
        } else {
            content
        }
    }

    /// Equal columns stretch. Even gaps keep the glyph’s own width so the
    /// leftover track can be split between the cells.
    @ViewBuilder
    private func secondaryWidth<V: View>(
        _ content: V,
        expands: Bool,
        alignment: Alignment
    ) -> some View {
        if expands {
            content.frame(maxWidth: .infinity, alignment: alignment)
        } else {
            content
        }
    }

    private var sportFont: Font {
        .system(size: sportSize, weight: .semibold)
    }

    private var dateFont: Font {
        .system(size: dateSize, weight: .regular)
    }

    private var distanceFont: Font {
        .system(size: distanceSize, weight: .bold)
    }

    private var durationFont: Font {
        .system(size: durationSize, weight: .regular)
    }

    private var lowerFont: Font {
        .system(size: lowerSize, weight: .medium)
    }

    private var distanceText: String {
        RecordListCardText.distance(workout.distanceMeters)
    }

    private var energyText: String {
        RecordListCardText.energy(workout.energyKilocalories)
    }

    private var showsRouteMetrics: Bool { workout.sport.listShowsRouteMetrics }

    private func figureColor(_ text: String, _ color: Color) -> Color {
        text == "—" ? SkyTheme.Color.secondary : color
    }

    private var accessibilitySummary: String {
        let heart = RecordListCardText.heartRate(workout.resolvedAverageHeartRate)
        let spokenHeart = heart == "—" ? heart : "\(heart)次每分"
        var parts: [String] = [
            isToday ? "今天" : nil,
            workout.sport.title,
            RecordListCardText.started(workout.start)
        ].compactMap { $0 }
        if showsRouteMetrics {
            parts.append("距离 \(distanceText)")
        } else {
            parts.append("消耗 \(energyText)")
        }
        parts.append("训练时间 \(RecordListCardText.clock(workout.trainingDuration))")
        for item in secondaryMetrics {
            switch item.column {
            case .heartRate:
                parts.append("平均心率 \(spokenHeart)")
            case .pace:
                parts.append("平均配速 \(item.value)")
            case .load:
                parts.append("训练负荷 \(item.value) \(item.unit)")
            case .score:
                parts.append("训练评分 \(item.value)")
            }
        }
        switch RecordListThumbnailKind.resolve(routeCount: workout.listThumbnailPointCount) {
        case .track:
            parts.append("有轨迹")
        case .startPoint:
            parts.append("有训练地点")
        case .swatch:
            break
        }
        return parts.joined(separator: "，")
    }
}

private struct RecordRowBox: ViewModifier {
    var height: Double

    func body(content: Content) -> some View {
        content.frame(height: CGFloat(height), alignment: .center)
    }
}

/// Equal gaps for the four-metric row. Each cell keeps the width it asks for,
/// and `RecordListSecondarySpacing.evenGapFrames` splits the leftover track
/// so 心率、配速、负荷、评分 sit the same distance apart.
private struct RecordListEvenGapLayout: Layout {
    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache _: inout ()
    ) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = ideals.map(\.height).max() ?? 0
        let width = proposal.width ?? ideals.map(\.width).reduce(0, +)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal _: ProposedViewSize,
        subviews: Subviews,
        cache _: inout ()
    ) {
        let ideals = subviews.map { Double($0.sizeThatFits(.unspecified).width) }
        let frames = RecordListSecondarySpacing.evenGapFrames(
            cellWidths: ideals,
            rowWidth: Double(bounds.width)
        )
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(frame.x), y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: CGFloat(frame.width), height: bounds.height)
            )
        }
    }
}

struct RecordExplainFramesKey: PreferenceKey {
    static var defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// Leading glyph for a secondary list metric.
struct RecordListMetricIcon: View {
    var column: RecordListMetricColumn

    var body: some View {
        Group {
            switch column {
            case .heartRate:
                Image(systemName: "heart.fill")
                    .foregroundStyle(SkyTheme.Color.Metric.heartRate)
            case .pace:
                Image(systemName: "bolt.fill")
                    .foregroundStyle(SkyTheme.Color.recordPaceIcon)
            case .load:
                ZStack {
                    Image(systemName: "triangle.fill")
                        .foregroundStyle(SkyTheme.Color.recordLoadIcon)
                    VStack(spacing: 1) {
                        Capsule()
                            .fill(SkyTheme.Color.onPrimary)
                            .frame(width: 1.6, height: 4.2)
                        Circle()
                            .fill(SkyTheme.Color.onPrimary)
                            .frame(width: 1.9, height: 1.9)
                    }
                    .offset(y: 0.6)
                }
            case .score:
                ZStack {
                    Circle()
                        .stroke(SkyTheme.Color.recordScoreIcon.opacity(0.22), lineWidth: 2.2)
                    Circle()
                        .trim(from: 0.08, to: 0.78)
                        .stroke(
                            SkyTheme.Color.recordScoreIcon,
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

struct RecordMetricHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: SkyTheme.Spacing.related) {
                Text(RecordMetricHelp.title)
                    .font(SkyTheme.Font.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: SkyTheme.Spacing.related)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.nickname)
                        .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.grouped, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            section(RecordMetricHelp.loadTitle, RecordMetricHelp.loadBody)
            section(RecordMetricHelp.scoreTitle, RecordMetricHelp.scoreBody)
            Text(RecordMetricHelp.missing)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.secondary)
                .padding(.top, 22)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SkyTheme.Color.card)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: bodySize, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.ink)
            Text(body)
                .font(.system(size: bodySize, weight: .regular))
                .foregroundStyle(SkyTheme.Color.nickname)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 18)
        .accessibilityElement(children: .combine)
    }
}
