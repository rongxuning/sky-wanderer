import Foundation

/// Detail-map weather stack. Icon and value share one band color per reading.
/// Boundaries are upper-inclusive after colder / drier / cleaner bands claim the shared edge.
enum WeatherConditionScale {
    /// sRGB `0xRRGGBB`. Nil when the reading is missing.
    static func temperatureHex(_ celsius: Double?) -> UInt32? {
        guard let celsius, celsius.isFinite else { return nil }
        switch celsius {
        case ...(-10): return 0x4B0082 // 极寒
        case ...(-5): return 0x6A5ACD // 严寒
        case ...0: return 0x1E90FF // 寒冷
        case ...10: return 0x00CED1 // 凉
        case ...20: return 0x32CD32 // 温和
        case ...30: return 0xFFA500 // 炎热
        default: return 0xDC143C // 酷热
        }
    }

    /// sRGB `0xRRGGBB`. Nil when the reading is missing or out of 0…100.
    static func humidityHex(_ percent: Double?) -> UInt32? {
        guard let percent, percent.isFinite, percent >= 0, percent <= 100 else { return nil }
        switch percent {
        case ...30: return 0xF5E6A3 // 极干燥
        case ...50: return 0xA8D5A2 // 偏干燥
        case ...70: return 0x4CAF50 // 舒适
        case ...85: return 0x2196F3 // 偏潮湿
        default: return 0x0D47A1 // 极潮湿
        }
    }

    /// China / US AQI display palette. Nil when the index is missing or negative.
    /// 优绿 / 良黄 / 轻度橙 / 中度红 / 重度紫 / 严重褐红.
    static func airQualityHex(index: Int?) -> UInt32? {
        guard let index, index >= 0 else { return nil }
        switch index {
        case 0...50: return 0x00E400 // 优
        case 51...100: return 0xFFD600 // 良
        case 101...150: return 0xFF7E00 // 轻度
        case 151...200: return 0xFF0000 // 中度
        case 201...300: return 0x99004C // 重度
        default: return 0x7E0023 // 严重
        }
    }
}
