import Foundation

enum HeartRateZoneMath {
    private static let maxHRFractions = [0.50, 0.60, 0.70, 0.80, 0.90]
    private static let fiveZoneNames = ["有氧基础", "有氧耐力", "乳酸阈值", "速度耐力", "冲刺能力"]
    private static let frielNames = ["恢复", "有氧", "节奏", "次阈", "超阈", "最大摄氧", "无氧"]
    private static let frielFractions = [0.85, 0.90, 0.95, 1.00, 1.03, 1.06]
    private static let edwardsFive = [1.0, 2.0, 3.0, 4.0, 5.0]
    private static let edwardsSeven = [1.0, 2.0, 3.0, 4.0, 5.0, 5.0, 5.0]
    private static let fallbackMaxHR = 190.0

    static func bands(_ profile: HeartRateZoneProfile) -> [ZoneBand] {
        switch profile.method {
        case .maxHR:
            return maxHRBands(resolvedMaxHR(profile))
        case .heartRateReserve:
            guard let rest = profile.resting.effective, let max = profile.max.effective else {
                return maxHRBands(resolvedMaxHR(profile))
            }
            let reserve = max - rest
            let cutoffs = maxHRFractions.map { rest + reserve * $0 }
            return fiveBands(from: cutoffs)
        case .lactateThreshold:
            guard let lthr = profile.lactateThreshold.effective else {
                return maxHRBands(resolvedMaxHR(profile))
            }
            return frielBands(lthr: lthr)
        }
    }

    static func edwardsWeight(bandIndex: Int, method: HeartRateZoneMethod) -> Double {
        let weights = method == .lactateThreshold ? edwardsSeven : edwardsFive
        guard bandIndex >= 0, bandIndex < weights.count else {
            return weights.last ?? 5
        }
        return weights[bandIndex]
    }

    static func methodCopy(_ method: HeartRateZoneMethod) -> (title: String, body: String, use: String) {
        switch method {
        case .maxHR:
            return (
                "最大心率百分比",
                "按实际最大心率切五档（50–100%）。接近手表出厂默认。",
                "日常强度分布；只需最大心率。"
            )
        case .heartRateReserve:
            return (
                "心率储备",
                "（最大 − 静息）的百分比再加回静息。静息低时同百分比 bpm 更高。",
                "大众有氧处方；需稳定静息。"
            )
        case .lactateThreshold:
            return (
                "乳酸阈心率",
                "按阈心率切 Friel 跑步七区，阈上再分超阈 / 最大摄氧 / 无氧。",
                "耐力课表精细对照；需测 thr 或近期硬努力。"
            )
        }
    }

    private static func resolvedMaxHR(_ profile: HeartRateZoneProfile) -> Double {
        profile.max.effective ?? fallbackMaxHR
    }

    private static func maxHRBands(_ hrMax: Double) -> [ZoneBand] {
        let cutoffs = maxHRFractions.map { hrMax * $0 }
        return fiveBands(from: cutoffs)
    }

    private static func fiveBands(from cutoffs: [Double]) -> [ZoneBand] {
        precondition(cutoffs.count == 5)
        var bands: [ZoneBand] = []
        for index in 0..<5 {
            let lower = cutoffs[index]
            let upper = index < 4 ? cutoffs[index + 1] : Double.infinity
            bands.append(
                ZoneBand(
                    name: fiveZoneNames[index],
                    range: rangeLabel(lower: lower, upper: upper, firstRecovery: false),
                    lower: lower,
                    upper: upper
                )
            )
        }
        return bands
    }

    private static func frielBands(lthr: Double) -> [ZoneBand] {
        let cutoffs = frielFractions.map { lthr * $0 }
        var bands: [ZoneBand] = []
        // Z1: recovery below 85% LTHR
        bands.append(
            ZoneBand(
                name: frielNames[0],
                range: rangeLabel(lower: 0.001, upper: cutoffs[0], firstRecovery: true),
                lower: 0.001,
                upper: cutoffs[0]
            )
        )
        for index in 1..<6 {
            bands.append(
                ZoneBand(
                    name: frielNames[index],
                    range: rangeLabel(lower: cutoffs[index - 1], upper: cutoffs[index], firstRecovery: false),
                    lower: cutoffs[index - 1],
                    upper: cutoffs[index]
                )
            )
        }
        bands.append(
            ZoneBand(
                name: frielNames[6],
                range: rangeLabel(lower: cutoffs[5], upper: .infinity, firstRecovery: false),
                lower: cutoffs[5],
                upper: .infinity
            )
        )
        return bands
    }

    /// Integer bpm labels matching open-interval membership (left-closed right-open).
    private static func rangeLabel(lower: Double, upper: Double, firstRecovery: Bool) -> String {
        let eps = 1e-9
        if upper.isInfinite {
            return "≥\(Int(ceil(lower - eps)))"
        }
        if firstRecovery && lower < 1 {
            return "<\(Int(ceil(upper - eps)))"
        }
        let low = Int(ceil(lower - eps))
        let high = Int(floor(upper - eps))
        return "\(low)–\(high)"
    }
}