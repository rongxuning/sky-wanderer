import SwiftUI

/// Date, weekday, lunar day, and weather. Shared by the analysis and records top bars.
struct BannerDateCluster: View {
    @StateObject private var location = SolarLocation()
    @State private var weatherCode: Int?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(BannerDateText.solarLine(context.date))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let symbol = BannerWeatherSymbol.name(code: weatherCode) {
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                    }
                }
                Text(BannerDateText.lunarLine(context.date))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(Color.black)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "\(BannerDateText.solarLine(context.date)) \(BannerDateText.lunarLine(context.date))"
            )
        }
        .onAppear { location.start() }
        .task(id: locationKey) {
            let fetched = await BannerWeatherLoader.code(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
            guard !Task.isCancelled else { return }
            weatherCode = BannerWeatherSymbol.keptCode(
                current: weatherCode,
                fetched: fetched,
                cancelled: false
            )
        }
    }

    private var locationKey: String {
        String(format: "%.3f,%.3f", location.coordinate.latitude, location.coordinate.longitude)
    }
}

/// Analysis top-bar content. Height and background come from `SkyTopBar`.
struct AnalysisBannerBar: View {
    var onToday: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            BannerDateCluster()
            Spacer(minLength: 8)
            Button(action: onToday) {
                Text("今天")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到今天所在的周期")
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .contain)
    }
}

enum BannerWeatherLoader {
    static func code(latitude: Double, longitude: Double) async -> Int? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), longitude)),
            URLQueryItem(name: "current", value: "weather_code"),
            URLQueryItem(name: "timezone", value: "Asia/Shanghai")
        ]
        guard let url = components?.url else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return BannerWeatherSymbol.code(from: data)
    }
}
