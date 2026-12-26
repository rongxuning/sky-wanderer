import SwiftUI

/// Apple Fitness–style workout picker: one sport fills the screen, settings sit in the corners.
struct WatchStartView: View {
    @EnvironmentObject private var app: WatchAppState
    @State private var sportIndex = 0
    @State private var crownValue = 0.0
    @State private var liveSport: SportKind?
    @State private var setting: WatchStartSetting?

    private let sports = Array(SportKind.allCases)

    private var sport: SportKind {
        sports[min(max(sportIndex, 0), sports.count - 1)]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            cornerSettings
            startButton
        }
        .focusable(true)
        .digitalCrownRotation(
            $crownValue,
            from: 0,
            through: Double(max(sports.count - 1, 0)),
            by: 1,
            sensitivity: .low
        )
        .onChange(of: crownValue) { _, value in
            let next = min(sports.count - 1, max(0, Int(value.rounded())))
            if next != sportIndex {
                sportIndex = next
            }
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.translation.width < -36 {
                        stepSport(1)
                    } else if value.translation.width > 36 {
                        stepSport(-1)
                    }
                }
        )
        .navigationDestination(item: $liveSport) { sport in
            WatchLiveView(sport: sport, teammates: [])
        }
        .sheet(item: $setting) { item in
            WatchStartSettingSheet(setting: item, sport: sport)
                .environmentObject(app)
        }
        .navigationBarHidden(true)
    }

    private var startButton: some View {
        Button {
            liveSport = sport
        } label: {
            VStack(spacing: 8) {
                Image(systemName: sport.symbol)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(sportAccent)
                    .frame(width: 72, height: 72)
                Text(sport.title)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sport.title)
        .accessibilityHint("开始训练")
    }

    private var cornerSettings: some View {
        VStack {
            HStack {
                cornerButton(.views)
                Spacer(minLength: 0)
                cornerButton(.route)
            }
            Spacer(minLength: 0)
            HStack {
                cornerButton(.team)
                Spacer(minLength: 0)
                cornerButton(.zones)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
    }

    private func cornerButton(_ item: WatchStartSetting) -> some View {
        Button {
            setting = item
        } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }

    private var sportAccent: Color {
        let hex = sport.listAccentHex
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    private func stepSport(_ delta: Int) {
        let next = min(sports.count - 1, max(0, sportIndex + delta))
        guard next != sportIndex else { return }
        sportIndex = next
        crownValue = Double(next)
    }
}

private enum WatchStartSetting: String, Identifiable {
    case views
    case route
    case zones
    case team

    var id: String { rawValue }

    var title: String {
        switch self {
        case .views: return "视图"
        case .route: return "路线"
        case .zones: return "心率区间"
        case .team: return "组队"
        }
    }

    var symbol: String {
        switch self {
        case .views: return "rectangle.split.2x1"
        case .route: return "point.topleft.down.to.point.bottomright.curvepath"
        case .zones: return "heart.fill"
        case .team: return "person.2"
        }
    }
}

private struct WatchStartSettingSheet: View {
    @EnvironmentObject private var app: WatchAppState
    @Environment(\.dismiss) private var dismiss
    var setting: WatchStartSetting
    var sport: SportKind

    var body: some View {
        NavigationStack {
            Group {
                switch setting {
                case .views:
                    viewsList
                case .route:
                    routeList
                case .zones:
                    zoneList
                case .team:
                    WatchTeamView()
                }
            }
            .navigationTitle(setting.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var viewsList: some View {
        List {
            Text(sport.title)
            Label("指标", systemImage: "gauge.with.dots.needle.67percent")
            Label("地图", systemImage: "map")
        }
    }

    private var routeList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if app.routes.isEmpty {
                    Text("还没有路线")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                } else {
                    ForEach(Array(app.routes.enumerated()), id: \.element.id) { index, route in
                        NavigationLink {
                            WatchRouteDetailView(route: route)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(route.name)
                                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                                    .foregroundStyle(WatchRecordChrome.ink)
                                    .lineLimit(1)
                                Text(WatchRouteCopy.listMetrics(route))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(WatchRecordChrome.muted)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(index == 0 ? WatchRecordChrome.accent : WatchRecordChrome.cardBorder, lineWidth: index == 0 ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .background(WatchRecordChrome.canvas)
    }

    private var zoneList: some View {
        let bands = HeartRateZoneMath.bands(HeartRateZoneStore.persisted())
        return List {
            ForEach(Array(bands.enumerated()), id: \.offset) { _, band in
                HStack {
                    Text(band.name)
                    Spacer()
                    Text(band.range)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}
