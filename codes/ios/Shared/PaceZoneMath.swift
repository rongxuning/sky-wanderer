import Foundation

enum PaceZoneMath {
  static let draftBands: [ZoneBand] = [
    ZoneBand(name: "有氧基础", range: "≥7'00\"", lower: 420, upper: .infinity),
    ZoneBand(name: "有氧耐力", range: "6'00\"–6'59\"", lower: 360, upper: 420),
    ZoneBand(name: "乳酸阈值", range: "5'30\"–5'59\"", lower: 330, upper: 360),
    ZoneBand(name: "速度耐力", range: "5'00\"–5'29\"", lower: 300, upper: 330),
    ZoneBand(name: "冲刺能力", range: "<5'00\"", lower: 0.001, upper: 300),
  ]

  private static let fiveZoneNames = ["有氧基础", "有氧耐力", "乳酸阈值", "速度耐力", "冲刺能力"]
  private static let frielNames = ["恢复", "有氧", "节奏", "次阈", "超阈", "最大摄氧", "无氧"]

  /// Slow→fast cutoffs as multiples of FTPa (sec/km; larger = slower).
  private static let fiveSlowEdges: [Double] = [1.29, 1.14, 1.06, 0.99]
  private static let sevenFastEdges: [Double] = [1.00, 0.97, 0.90]

  static func bands(method: HeartRateZoneMethod, ftpaSecPerKm: Double?) -> [ZoneBand] {
    guard let ftpa = ftpaSecPerKm, ftpa.isFinite, ftpa > 0 else {
      return draftBands
    }
    switch method {
    case .maxHR, .heartRateReserve:
      return fiveBands(ftpa: ftpa)
    case .lactateThreshold:
      return sevenBands(ftpa: ftpa)
    }
  }

  static func bands(_ profile: HeartRateZoneProfile) -> [ZoneBand] {
    bands(method: profile.method, ftpaSecPerKm: profile.thresholdPace.effective)
  }

  private static func fiveBands(ftpa: Double) -> [ZoneBand] {
    let lowers = fiveSlowEdges.map { ftpa * $0 }
    var bands: [ZoneBand] = []
    for index in 0..<5 {
      let lower = index == 4 ? 0.001 : lowers[index]
      let upper = index == 0 ? Double.infinity : lowers[index - 1]
      bands.append(
        ZoneBand(
          name: fiveZoneNames[index],
          range: rangeLabel(lower: lower, upper: upper, fastestBand: index == 4),
          lower: lower,
          upper: upper
        ))
    }
    return bands
  }

  /// Seven Friel pace zones. Z4 `[0.99, 1.06)×FTPa` overlaps Z5a `[0.97, 1.00)×FTPa` on paper;
  /// `ZoneDwell` and `firstIndex(where: contains)` walk slow→fast so Z4 wins on `[0.99, 1.06)`.
  /// Z5a keeps design bounds `lower = 0.97×FTPa`, `upper = 1.00×FTPa` (effective membership `[0.97, 0.99)`).
  private static func sevenBands(ftpa: Double) -> [ZoneBand] {
    let slow = fiveSlowEdges.map { ftpa * $0 }
    let fast = sevenFastEdges.map { ftpa * $0 }
    var bands: [ZoneBand] = []
    for index in 0..<4 {
      let lower = slow[index]
      let upper = index == 0 ? Double.infinity : slow[index - 1]
      bands.append(
        ZoneBand(
          name: frielNames[index],
          range: rangeLabel(lower: lower, upper: upper, fastestBand: false),
          lower: lower,
          upper: upper
        ))
    }
    bands.append(
      ZoneBand(
        name: frielNames[4],
        range: rangeLabel(lower: fast[1], upper: fast[0], fastestBand: false),
        lower: fast[1],
        upper: fast[0]
      ))
    bands.append(
      ZoneBand(
        name: frielNames[5],
        range: rangeLabel(lower: fast[2], upper: fast[1], fastestBand: false),
        lower: fast[2],
        upper: fast[1]
      ))
    bands.append(
      ZoneBand(
        name: frielNames[6],
        range: rangeLabel(lower: 0.001, upper: fast[2], fastestBand: true),
        lower: 0.001,
        upper: fast[2]
      ))
    return bands
  }

  private static func rangeLabel(lower: Double, upper: Double, fastestBand: Bool) -> String {
    let eps = 1e-9
    if upper.isInfinite {
      return "≥\(paceClock(Int(ceil(lower - eps))))"
    }
    if fastestBand && lower < 1 {
      return "<\(paceClock(Int(floor(upper - eps))))"
    }
    let low = Int(ceil(lower - eps))
    let high = Int(floor(upper - eps))
    return "\(paceClock(low))–\(paceClock(high))"
  }

  private static func paceClock(_ totalSeconds: Int) -> String {
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return "\(minutes)'\(String(format: "%02d", seconds))\""
  }
}
