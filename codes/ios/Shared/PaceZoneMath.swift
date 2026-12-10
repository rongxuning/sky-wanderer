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

  /// Slow→fast membership cutoffs as multiples of FTPa (sec/km; larger = slower).
  /// Left-closed / right-open at the next slower edge (or ∞ / 0.001).
  private static let fiveSlowEdges: [Double] = [1.29, 1.14, 1.06, 0.99]
  private static let sevenFastEdges: [Double] = [1.00, 0.97, 0.90]

  /// Signed-off closed % tops for middle-band captions (not membership edges).
  /// Five: Z2…Z4 use 129 / 113 / 105. Seven adds Z5a/Z5b at 100 / 96.
  private static let fiveLabelClosedTops: [Double] = [1.29, 1.13, 1.05]
  private static let sevenLabelClosedTops: [Double] = [1.29, 1.13, 1.05, 1.00, 0.96]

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
    let labelTops = fiveLabelClosedTops.map { ftpa * $0 }
    var bands: [ZoneBand] = []
    for index in 0..<5 {
      let lower = index == 4 ? 0.001 : lowers[index]
      let upper = index == 0 ? Double.infinity : lowers[index - 1]
      let labelUpper: Double
      if index == 0 {
        labelUpper = .infinity
      } else if index == 4 {
        // Open fast caption: ceil(membership upper) so in-band whole seconds stay included.
        labelUpper = lowers[3]
      } else {
        labelUpper = labelTops[index - 1]
      }
      bands.append(
        ZoneBand(
          name: fiveZoneNames[index],
          range: rangeLabel(lower: lower, labelUpper: labelUpper, fastestBand: index == 4),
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
    let labelTops = sevenLabelClosedTops.map { ftpa * $0 }
    var bands: [ZoneBand] = []
    for index in 0..<4 {
      let lower = slow[index]
      let upper = index == 0 ? Double.infinity : slow[index - 1]
      let labelUpper = index == 0 ? Double.infinity : labelTops[index - 1]
      bands.append(
        ZoneBand(
          name: frielNames[index],
          range: rangeLabel(lower: lower, labelUpper: labelUpper, fastestBand: false),
          lower: lower,
          upper: upper
        ))
    }
    // Z5a / Z5b: membership stays on sevenFastEdges; captions use closed 100% / 96%.
    bands.append(
      ZoneBand(
        name: frielNames[4],
        range: rangeLabel(lower: fast[1], labelUpper: labelTops[3], fastestBand: false),
        lower: fast[1],
        upper: fast[0]
      ))
    bands.append(
      ZoneBand(
        name: frielNames[5],
        range: rangeLabel(lower: fast[2], labelUpper: labelTops[4], fastestBand: false),
        lower: fast[2],
        upper: fast[1]
      ))
    bands.append(
      ZoneBand(
        name: frielNames[6],
        range: rangeLabel(lower: 0.001, labelUpper: fast[2], fastestBand: true),
        lower: 0.001,
        upper: fast[2]
      ))
    return bands
  }

  /// Captions use signed-off closed % tops for middle bands; membership `lower`/`upper` stay exclusive-edge.
  /// Closed tops are rounded to the nearest second so 113%/105%/96% match the design fixture (±1 s).
  /// Open fastest band uses `ceil(labelUpper − ε)` so a whole second still inside `contains` is not shown as excluded.
  private static func rangeLabel(lower: Double, labelUpper: Double, fastestBand: Bool) -> String {
    let eps = 1e-9
    if labelUpper.isInfinite {
      return "≥\(paceClock(Int(ceil(lower - eps))))"
    }
    if fastestBand && lower < 1 {
      return "<\(paceClock(Int(ceil(labelUpper - eps))))"
    }
    let low = Int(ceil(lower - eps))
    let high = Int(labelUpper.rounded())
    return "\(paceClock(low))–\(paceClock(high))"
  }

  private static func paceClock(_ totalSeconds: Int) -> String {
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return "\(minutes)'\(String(format: "%02d", seconds))\""
  }
}
