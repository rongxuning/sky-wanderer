import SwiftUI

/// End-of-workout half sheet. Shown while the live session is paused; 「完成」
/// commits the stop, 「返回训练」 dismisses and leaves the pause in place.
struct EndWorkoutSheet: View {
    var sportTitle: String
    var duration: TimeInterval
    var distanceMeters: Double
    var averagePaceSecPerKm: Double
    var averageHeartRate: Double
    var averageCadence: Double
    var elevationGainMeters: Double
    var canKeepRoute: Bool
    var isSaving: Bool
    var onReturn: () -> Void
    var onComplete: (Bool) -> Void

    @State private var keepRoute = false

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.section) {
            Text(sportTitle)
                .font(SkyTheme.Font.title)
                .foregroundStyle(SkyTheme.Color.ink)
            HStack(alignment: .bottom, spacing: 12) {
                primaryColumn(title: "总时间", value: Format.hms(duration))
                distanceColumn
            }
            HStack(alignment: .top, spacing: 8) {
                averageColumn(
                    value: Format.pace(averagePaceSecPerKm),
                    title: "平均配速",
                    unit: "每公里"
                )
                averageColumn(
                    value: Format.integer(averageHeartRate),
                    title: "平均心率",
                    unit: averageHeartRate > 0 ? "次/分" : "无来源"
                )
                averageColumn(
                    value: Format.integer(averageCadence),
                    title: "平均步频",
                    unit: "步/分"
                )
            }
            if let climb {
                Text(climb)
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            Button {
                keepRoute.toggle()
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: keepRoute ? "checkmark.square.fill" : "square")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(canKeepRoute ? SkyTheme.Color.primary : SkyTheme.Color.tertiary)
                    Text("是否保留本次运动轨迹作为路线")
                        .font(SkyTheme.Font.body)
                        .foregroundStyle(canKeepRoute ? SkyTheme.Color.ink : SkyTheme.Color.secondary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            .disabled(!canKeepRoute)
            .accessibilityAddTraits(keepRoute ? .isSelected : [])
            Spacer(minLength: 0)
            HStack(spacing: SkyTheme.Spacing.related) {
                Button(action: onReturn) {
                    Text("返回训练")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.card, in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(SkyTheme.Color.cardBorder, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
                .accessibilityLabel("返回训练")
                .accessibilityHint("结束浮层关闭，训练保持暂停")

                Button {
                    onComplete(keepRoute && canKeepRoute)
                } label: {
                    Text(isSaving ? "保存中" : "完成")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                        .background(SkyTheme.Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
            }
        }
        .padding(SkyTheme.Spacing.screenInset)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SkyTheme.Color.grouped)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var climb: String? {
        let meters = Int(elevationGainMeters.rounded())
        guard meters >= 1 else { return nil }
        return "爬升 \(meters) 米"
    }

    private var distanceColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("总距离")
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
            HStack(alignment: .bottom, spacing: 4) {
                Text(Format.kilometers(distanceMeters))
                    .font(.system(size: 32, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(SkyTheme.Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("公里")
                    .font(SkyTheme.Font.caption)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("总距离 \(Format.kilometers(distanceMeters)) 公里")
    }

    private func primaryColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
            Text(value)
                .font(.system(size: 32, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(SkyTheme.Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Value on top (larger); metric name and unit underneath (smaller).
    private func averageColumn(value: String, title: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(SkyTheme.Font.title2)
                .monospacedDigit()
                .foregroundStyle(SkyTheme.Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(title)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
