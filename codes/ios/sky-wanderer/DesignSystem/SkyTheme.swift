import SwiftUI

/// Light-first Sky 1.0.0 tokens.
///
/// Numbers match `docs/design/tokens.json` and `docs/design/sky-design-system.md`.
/// New screens read `SkyTheme`. `SkyHomeColor` and the `omni*` palette stay until those screens migrate.
enum SkyTheme {
    enum Color {
        static let primary = SkyHex.color(0x1E88FE)
        /// Each RGB channel of `primary` multiplied by 0.92.
        static let primaryPressed = SkyHex.color(0x1C7DEA)
        static let background = SkyHex.color(0xFFFFFF)
        static let grouped = SkyHex.color(0xF5F5F7)
        static let card = SkyHex.color(0xFFFFFF)
        static let cardBorder = SkyHex.color(0xE4F1FF)
        /// Pale blue fill for a record-list card. Not a white `card`.
        static let recordCard = SkyHex.color(0xE6F1FE)
        /// Retained token. Today's record-list card stays white; the date weight marks the day.
        static let recordCardToday = SkyHex.color(0x88ACD8)
        static let ink = SkyHex.color(0x1C1C1E)
        static let secondary = SkyHex.color(0x8E8E93)
        /// Nickname under the detail-hero avatar. Darker than `secondary`.
        static let nickname = SkyHex.color(0x636366)
        static let tertiary = SkyHex.color(0xC6C6C8)
        static let separator = SkyHex.color(0xC6C6C8)
        /// 星空灰. Analysis period capsule, detail summary plates, and
        /// record-list month / start-time text. List left tools use a light plate.
        static let starryGray = SkyHex.color(0x2C2C2E)
        /// Slightly lighter plate on `starryGray` (legacy chip fill; kept for token parity).
        static let starryChip = SkyHex.color(0x3A3A3C)
        /// Icon and label on `starryGray` when unselected. Selected tab uses white circle + `ink`.
        static let onStarryGray = SkyHex.color(0xC6C6C8)
        static let success = SkyHex.color(0x34C759)
        static let warning = SkyHex.color(0xFF9500)
        static let danger = SkyHex.color(0xFF3B30)
        static let onPrimary = SkyHex.color(0xFFFFFF)
        static let chartTrack = SkyHex.color(0x1E88FE)
        static let chartNeutral = SkyHex.color(0x8E8E93)
        static let chartNeutralMuted = SkyHex.color(0xC6C6C8)
        /// Record-list map track stroke.
        static let recordTrack = SkyHex.color(0x1E7DD6)
        /// Detail first-screen summary sheet. Same fill as left tool buttons.
        static let detailSummary = starryGray
        /// Text on the detail summary fill.
        static let onRecordTrack = SwiftUI.Color.white
        static let onRecordTrackMuted = SwiftUI.Color.white.opacity(0.82)
        /// Detail-map weather stack tint from `WeatherConditionScale` hex.
        /// Missing readings fall back to `ink`.
        static func weatherReading(_ hex: UInt32?) -> SwiftUI.Color {
            guard let hex else { return ink }
            return SkyHex.color(hex)
        }
        /// Same blue as the thumbnail track. List distance text uses `ink`.
        static let recordDistance = SkyHex.color(0x1E7DD6)
        /// Pace lightning on the record list. Deep yellow.
        static let recordPaceIcon = SkyHex.color(0xC9A227)
        /// Load debuff triangle on the record list.
        static let recordLoadIcon = SkyHex.color(0x7C3AED)
        /// Score ring on the record list.
        static let recordScoreIcon = SkyHex.color(0xF59E0B)

        /// Per-metric colors for the workout list and workout detail.
        /// Number and unit share the color. Missing values stay `secondary`.
        enum Metric {
            /// 训练时间, 经过时间, list duration.
            static let duration = SkyHex.color(0xA16207)
            /// Distinct from brand `primary` `#1E88FE`.
            static let distance = SkyHex.color(0x0277BD)
            /// Pace chart and pace metric values.
            static let pace = SkyHex.color(0x0B7F7A)
            static let heartRate = SkyHex.color(0xD13924)
            /// Climb and elevation.
            static let elevation = SkyHex.color(0x15803D)
            static let energy = SkyHex.color(0xC2183B)
            static let load = SkyHex.color(0x6D28D9)
            /// Training score stays brand primary.
            static let score = SkyTheme.Color.primary
        }

        /// Sport chip fill and empty-route glass wash on the record list.
        static func sport(_ kind: SportKind) -> SwiftUI.Color {
            SkyHex.color(kind.listAccentHex)
        }

        /// Heart-rate and pace zone marks, easy to hard.
        /// Heart cutoffs come from the user's zone profile; pace draft cutoffs stay in `ZoneScale`.
        /// These colors are the chart stroke and the share-bar fill.
        enum Zone {
            /// 有氧基础
            static let base = SkyHex.color(0x1E88FE)
            /// 有氧耐力
            static let endurance = SkyHex.color(0x1B9E4B)
            /// 乳酸阈值
            static let threshold = SkyHex.color(0xFFCC00)
            /// 速度耐力
            static let speed = SkyHex.color(0xFF8C00)
            /// Friel Z5a 超阈
            static let sprintA = SkyHex.color(0xE53935)
            /// Friel Z5b 最大摄氧 / five-zone 冲刺能力
            static let sprintB = SkyHex.color(0xC62828)
            /// Friel Z5c 无氧
            static let sprintC = SkyHex.color(0x8E0000)
            /// Five-zone sprint mark; same as `sprintB`.
            static let sprint = sprintB

            static let ordered: [SwiftUI.Color] = [base, endurance, threshold, speed, sprintA, sprintB, sprintC]
            static let orderedFive: [SwiftUI.Color] = [base, endurance, threshold, speed, sprint]

            /// Marks for `bands.count` zones. Pace stays five; Friel heart uses seven.
            static func marks(forZoneCount count: Int) -> [SwiftUI.Color] {
                count > orderedFive.count ? ordered : orderedFive
            }

            /// Zone names on white. Gold and tangerine marks are too light to read as captions.
            enum Label {
                static let base = SkyHex.color(0x1E88FE)
                static let endurance = SkyHex.color(0x15803D)
                static let threshold = SkyHex.color(0x8A6A00)
                static let speed = SkyHex.color(0xB35A00)
                static let sprintA = SkyHex.color(0xC62828)
                static let sprintB = SkyHex.color(0xB71C1C)
                static let sprintC = SkyHex.color(0x6A0000)
                static let sprint = sprintB

                static let ordered: [SwiftUI.Color] = [base, endurance, threshold, speed, sprintA, sprintB, sprintC]
                static let orderedFive: [SwiftUI.Color] = [base, endurance, threshold, speed, sprint]

                static func marks(forZoneCount count: Int) -> [SwiftUI.Color] {
                    count > orderedFive.count ? ordered : orderedFive
                }
            }
        }
    }

    /// SF Pro through the system font. Text styles follow Dynamic Type.
    enum Font {
        static let fontFamily = "SF Pro"
        static let dynamicType = true

        static let largeTitle = skyFont(.largeTitle, .bold) // 34
        static let title = skyFont(.title, .bold) // 28
        static let title2 = skyFont(.title2, .bold) // 22
        static let title3 = skyFont(.title3, .semibold) // 20
        static let headline = skyFont(.headline, .semibold) // 17
        static let body = skyFont(.body, .regular) // 17
        static let callout = skyFont(.callout, .regular) // 16
        static let subheadline = skyFont(.subheadline, .regular) // 15
        static let footnote = skyFont(.footnote, .regular) // 13
        static let caption = skyFont(.caption, .regular) // 12

        /// Colored workout metrics use `valueWeight` for the number and the unit, in `Color.Metric`.
        /// Labels stay caption in `secondary`. `unitStyle` / `unitColor` remain for uncolored units elsewhere.
        enum Metric {
            static let valueWeight = SwiftUI.Font.Weight.bold
            static let unitStyle = SkyTheme.Font.footnote
            static let unitColor = SkyTheme.Color.secondary
        }
    }

    enum Spacing {
        static let scale: [CGFloat] = [4, 8, 12, 16, 24, 32]
        static let screenInset: CGFloat = 16
        static let cardPadding: CGFloat = 16
        static let related: CGFloat = 8
        static let section: CGFloat = 24
        static let listRowMin: CGFloat = 52
        static let listRowMax: CGFloat = 64
        static let touchMin: CGFloat = 44
        static let controlGap: CGFloat = 8
    }

    /// Point radii use a continuous corner. `button` is a capsule, matching `tokens.json` (`"capsule"`).
    enum Radius {
        static let chip: CGFloat = 12
        static let card: CGFloat = 16
        static let sheet: CGFloat = 24
        static let button = Button.capsule

        enum Button {
            case capsule
        }
    }

    enum Shadow {
        struct Style {
            /// Opaque shadow color. Combine with `opacity` at the call site.
            let color: SwiftUI.Color
            let opacity: Double
            let y: CGFloat
            let radius: CGFloat
        }

        static let card = Style(
            color: SkyHex.color(0x000000),
            opacity: 0.1,
            y: 6,
            radius: 14
        )
    }
}

private enum SkyHex {
    static func color(_ hex: UInt32) -> SwiftUI.Color {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        return SwiftUI.Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }
}

private func skyFont(_ style: SwiftUI.Font.TextStyle, _ weight: SwiftUI.Font.Weight) -> SwiftUI.Font {
    SwiftUI.Font.system(style, design: .default, weight: weight)
}
