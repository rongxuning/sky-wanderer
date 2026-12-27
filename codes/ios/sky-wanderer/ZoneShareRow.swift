import SwiftUI

/// Detail-page heart-rate and pace zone share row.
/// Analysis uses the same bar: name, range, absolute time, and percent.
struct ZoneShareRow: View {
    var name: String
    var range: String
    var seconds: Double
    var fraction: Double
    /// Chart stroke and share-bar fill.
    var mark: Color
    /// Zone name on white. Some marks are too light to read as captions.
    var label: Color

    var body: some View {
        GeometryReader { geo in
            let width = max(0, min(1, fraction.isFinite ? fraction : 0)) * geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SkyTheme.Color.separator.opacity(0.28))
                    .frame(width: geo.size.width, height: geo.size.height)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(mark.opacity(0.35))
                    .frame(width: width, height: geo.size.height)
                HStack(spacing: 8) {
                    Text(name)
                        .font(SkyTheme.Font.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(label)
                        .lineLimit(1)
                    Text(range)
                        .font(SkyTheme.Font.caption)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    // Percent pins to the trailing edge; absolute time sits 2pt to its left.
                    // Percent column is sized to "100%" so absolute times share one left edge across rows.
                    HStack(spacing: 2) {
                        Text(Format.hms(seconds))
                            .foregroundStyle(SkyTheme.Color.secondary)
                        ZStack(alignment: .trailing) {
                            Text("100%")
                                .hidden()
                                .accessibilityHidden(true)
                            Text(percentText)
                        }
                        .foregroundStyle(SkyTheme.Color.ink)
                    }
                    .font(SkyTheme.Font.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(height: 32)
        .accessibilityElement(children: .combine)
    }

    private var percentText: String {
        "\(Int((fraction * 100).rounded()))%"
    }
}
