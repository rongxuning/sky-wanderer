import SwiftUI

/// Record-detail score module. Radar for this workout, then each axis with its score and note.
struct SessionScoreCard: View {
    var report: SessionScoreReport

    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 36
    @ScaledMetric(relativeTo: .subheadline) private var scoreWidth: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            AnalysisRadarChart(scores: report.orderedScores)
                .padding(.horizontal, SkyTheme.Spacing.cardPadding)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(report.axes) { axis in
                    axisRow(axis)
                }
            }
            .padding(.horizontal, SkyTheme.Spacing.cardPadding)
        }
        .padding(.vertical, SkyTheme.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SkyTheme.Color.card)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: SkyTheme.Spacing.related) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(SkyTheme.Color.primary)
                .frame(width: 4, height: 16)
                .accessibilityHidden(true)
            Text("训练评分")
                .font(SkyTheme.Font.title3)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Text("\(report.composite)")
                .font(SkyTheme.Font.title2)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.primary)
                .monospacedDigit()
                .padding(.trailing, SkyTheme.Spacing.cardPadding)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("训练评分 \(report.composite)")
        .accessibilityAddTraits(.isHeader)
    }

    private func axisRow(_ axis: SessionScoreAxis) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(axis.dimension.title)
                .font(SkyTheme.Font.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(SkyTheme.Color.ink)
                .lineLimit(1)
                .frame(width: nameWidth, alignment: .leading)
            Text("\(axis.score)")
                .font(SkyTheme.Font.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(SkyTheme.Color.Metric.score)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: scoreWidth, alignment: .trailing)
            Text(axis.note)
                .font(SkyTheme.Font.footnote)
                .foregroundStyle(SkyTheme.Color.nickname)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(axis.dimension.title) \(axis.score)，\(axis.note)")
    }
}
