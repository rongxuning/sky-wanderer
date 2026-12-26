import SwiftUI

/// Analysis top banner. Date, weekday, and lunar day come from the current
/// Shanghai clock. The weather mark comes from the current Open-Meteo code.
struct AnalysisBannerBar: View {
    var onToday: () -> Void

    @StateObject private var location = SolarLocation()
    @State private var weatherCode: Int?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let pictured = SkySkinCatalog.backgroundAssetName(for: .topBar, at: context.date) != nil
            let ink = pictured ? Color.white : SkyTheme.Color.ink
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(BannerDateText.solarLine(context.date))
                            .font(.system(size: 15, weight: .semibold))
                        if let symbol = BannerWeatherSymbol.name(code: weatherCode) {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .symbolRenderingMode(.multicolor)
                        }
                    }
                    Text(BannerDateText.lunarLine(context.date))
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.86)
                }
                .foregroundStyle(ink)
                .shadow(color: pictured ? Color.black.opacity(0.35) : .clear, radius: 1, y: 0.5)
                Spacer(minLength: 8)
                Button(action: onToday) {
                    Text("今天")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SkyTheme.Color.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.92), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到今天所在的周期")
            }
            .padding(.horizontal, SkyTheme.Spacing.screenInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(height: CGFloat(RecordListCardLayout.analysisBannerHeight))
        .background {
            SkyTopBarBackground(fallback: SkyTheme.Color.grouped)
                .ignoresSafeArea(edges: .top)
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
        .accessibilityElement(children: .contain)
    }

    private var locationKey: String {
        String(format: "%.3f,%.3f", location.coordinate.latitude, location.coordinate.longitude)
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
