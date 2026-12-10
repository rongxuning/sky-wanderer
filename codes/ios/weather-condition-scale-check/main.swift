import Foundation

// swiftc -swift-version 5 codes/ios/Shared/WeatherConditionScale.swift \
//   codes/ios/weather-condition-scale-check/main.swift \
//   -o /tmp/weather-condition-scale-check && /tmp/weather-condition-scale-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

// Temperature bands (upper-inclusive after the colder band).
check(WeatherConditionScale.temperatureHex(nil) == nil, "missing temperature has no color")
check(WeatherConditionScale.temperatureHex(-10) == 0x4B0082, "−10°C is 极寒")
check(WeatherConditionScale.temperatureHex(-10.1) == 0x4B0082, "below −10°C is 极寒")
check(WeatherConditionScale.temperatureHex(-5) == 0x6A5ACD, "−5°C is 严寒")
check(WeatherConditionScale.temperatureHex(0) == 0x1E90FF, "0°C is 寒冷")
check(WeatherConditionScale.temperatureHex(10) == 0x00CED1, "10°C is 凉")
check(WeatherConditionScale.temperatureHex(14.8) == 0x32CD32, "14.8°C is 温和")
check(WeatherConditionScale.temperatureHex(20) == 0x32CD32, "20°C is 温和")
check(WeatherConditionScale.temperatureHex(30) == 0xFFA500, "30°C is 炎热")
check(WeatherConditionScale.temperatureHex(30.1) == 0xDC143C, "above 30°C is 酷热")

// Humidity bands.
check(WeatherConditionScale.humidityHex(nil) == nil, "missing humidity has no color")
check(WeatherConditionScale.humidityHex(-1) == nil, "negative humidity has no color")
check(WeatherConditionScale.humidityHex(101) == nil, "humidity above 100 has no color")
check(WeatherConditionScale.humidityHex(30) == 0xF5E6A3, "30% is 极干燥")
check(WeatherConditionScale.humidityHex(50) == 0xA8D5A2, "50% is 偏干燥")
check(WeatherConditionScale.humidityHex(70) == 0x4CAF50, "70% is 舒适")
check(WeatherConditionScale.humidityHex(77) == 0x2196F3, "77% is 偏潮湿")
check(WeatherConditionScale.humidityHex(85) == 0x2196F3, "85% is 偏潮湿")
check(WeatherConditionScale.humidityHex(85.1) == 0x0D47A1, "above 85% is 极潮湿")

// AQI bands match Format.airQualityGrade cutoffs.
check(WeatherConditionScale.airQualityHex(index: nil) == nil, "missing AQI has no color")
check(WeatherConditionScale.airQualityHex(index: -1) == nil, "negative AQI has no color")
check(WeatherConditionScale.airQualityHex(index: 0) == 0x00E400, "AQI 0 is 优")
check(WeatherConditionScale.airQualityHex(index: 50) == 0x00E400, "AQI 50 is 优")
check(WeatherConditionScale.airQualityHex(index: 51) == 0xFFD600, "AQI 51 is 良")
check(WeatherConditionScale.airQualityHex(index: 100) == 0xFFD600, "AQI 100 is 良")
check(WeatherConditionScale.airQualityHex(index: 101) == 0xFF7E00, "AQI 101 is 轻度")
check(WeatherConditionScale.airQualityHex(index: 150) == 0xFF7E00, "AQI 150 is 轻度")
check(WeatherConditionScale.airQualityHex(index: 166) == 0xFF0000, "AQI 166 is 中度")
check(WeatherConditionScale.airQualityHex(index: 200) == 0xFF0000, "AQI 200 is 中度")
check(WeatherConditionScale.airQualityHex(index: 201) == 0x99004C, "AQI 201 is 重度")
check(WeatherConditionScale.airQualityHex(index: 300) == 0x99004C, "AQI 300 is 重度")
check(WeatherConditionScale.airQualityHex(index: 301) == 0x7E0023, "AQI 301 is 严重")

if failures.isEmpty {
    print("weather-condition-scale-check: ok")
} else {
    fputs("weather-condition-scale-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
