import SwiftUI

struct WatchRoutesView: View {
    @EnvironmentObject private var app: WatchAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                header
                if app.routes.isEmpty {
                    Text("还没有路线")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                } else {
                    ForEach(Array(app.routes.enumerated()), id: \.element.id) { index, route in
                        NavigationLink(value: WatchRoutePush.detail(route.id)) {
                            WatchRouteCard(route: route, emphasized: index == 0)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
        .background(WatchRecordChrome.canvas.ignoresSafeArea())
        .navigationTitle("路线")
        .navigationDestination(for: WatchRoutePush.self) { push in
            switch push {
            case .detail(let id):
                if let route = app.route(id: id) {
                    WatchRouteDetailView(route: route)
                } else {
                    Text("路线不存在")
                        .foregroundStyle(WatchRecordChrome.muted)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("路线")
                .font(.system(size: 17, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(app.routes.count)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(WatchRecordChrome.pill, in: Capsule())
        }
    }
}

private struct WatchRouteCard: View {
    var route: SavedRoute
    var emphasized: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(route.kind == .presetRunning ? "预设路线" : "导入路线")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
                .lineLimit(1)
            Text(route.name)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundStyle(WatchRecordChrome.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(WatchRouteCopy.listMetrics(route))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchRecordChrome.muted)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WatchRecordChrome.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(emphasized ? WatchRecordChrome.accent : WatchRecordChrome.cardBorder, lineWidth: emphasized ? 1.5 : 1)
        )
    }
}

enum WatchRoutePush: Hashable {
    case detail(String)
}

struct WatchRouteDetailView: View {
    var route: SavedRoute

    private var fullPoints: [GeoPoint] {
        RouteTrackStore.points(for: route)
    }

    private var distanceMeters: Double {
        WatchRouteCopy.distanceMeters(route)
    }

    private var ascentMeters: Double {
        WatchRouteCopy.ascentMeters(route)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(route.name)
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.ink)
                Text(route.kind == .presetRunning ? "预设路线" : "导入路线")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    metric(Format.kilometers(distanceMeters))
                    metric(ascentText)
                }
                RouteMap(
                    route: fullPoints,
                    kilometers: RouteKilometers.markers(along: fullPoints),
                    cornerRadius: 12,
                    routeColor: WatchRecordChrome.accent,
                    hidesMapControls: true
                )
                .frame(height: 110)
                if !route.waypoints.isEmpty {
                    Text("检查点 \(route.waypoints.count)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(WatchRecordChrome.muted)
                    ForEach(Array(route.waypoints.prefix(6).enumerated()), id: \.offset) { index, point in
                        Text("\(index + 1). \(point.name.isEmpty ? "未命名" : point.name)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchRecordChrome.ink)
                    }
                }
                Text("创建者 \(route.creatorLabel)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchRecordChrome.muted)
            }
            .padding(.horizontal, 4)
        }
        .background(WatchRecordChrome.canvas.ignoresSafeArea())
        .navigationTitle("详情")
    }

    private var ascentText: String {
        guard ascentMeters > 0.5 else { return "—" }
        return "\(Int(ascentMeters.rounded()))"
    }

    private func metric(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 22, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(WatchRecordChrome.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .minimumScaleFactor(0.7)
            .lineLimit(1)
    }
}

enum WatchRouteCopy {
    static func distanceMeters(_ route: SavedRoute) -> Double {
        route.trackDistanceMeters > 0
            ? route.trackDistanceMeters
            : RouteStats.distance(RouteTrackStore.points(for: route))
    }

    static func ascentMeters(_ route: SavedRoute) -> Double {
        route.trackAscentMeters > 0
            ? route.trackAscentMeters
            : RouteStats.ascent(RouteTrackStore.points(for: route), method: route.climbMethod ?? .step)
    }

    static func listMetrics(_ route: SavedRoute) -> String {
        let distance = Format.kilometers(distanceMeters(route))
        let climb = Int(ascentMeters(route).rounded())
        return "\(distance) 公里 · 爬升 \(climb) 米"
    }
}
