import MapKit
import SwiftUI

struct RouteMap: View {
    var route: [GeoPoint]
    var planned: [GeoPoint] = []
    var teammates: [TeammateLive] = []
    /// Full-kilometer pins. The watch live map shows these as black discs.
    var kilometers: [KilometerMarker] = []
    var showsUser: Bool = false
    var userCoordinate: CLLocationCoordinate2D? = nil
    /// Live workout puck. When set with `showsUser`, replaces the system blue dot.
    var liveUserMarker: Bool = false
    var userCourseDegrees: Double? = nil
    /// Horizontal accuracy in meters for the live puck signal fan.
    var userAccuracyMeters: Double? = nil
    var userName: String = ""
    #if canImport(UIKit)
    var userAvatar: UIImage? = nil
    #endif
    var cornerRadius: CGFloat = 0
    /// Recorded-route stroke. Other screens keep the historical cobalt default.
    var routeColor: Color = Color.omniCobalt
    /// Planned-route stroke. Other screens keep the historical ice default.
    var plannedColor: Color = Color.omniIce
    var routeLineWidth: CGFloat = 4
    /// Pushes the legal label above a bottom sheet. `0` leaves the map's own safe area.
    var bottomInset: CGFloat = 0
    /// Fraction of the map covered from the bottom. Shifts the camera so the track stays visible.
    var obscuredBottomFraction: Double = 0
    /// Fraction of the map covered from the top. With the bottom fraction, fits the track
    /// into the clear band between a toolbar and a sheet.
    var obscuredTopFraction: Double = 0
    /// Start dot and end square. Off unless a detail screen asks for them.
    var showsEndpoints: Bool = false
    /// Hides the compass and other Map controls. The legal label stays.
    var hidesMapControls: Bool = false
    /// Increment to fit the camera back to the route.
    var fitToken: Int = 0
    /// Detail can switch styles. Other screens keep the standard map.
    var style: MapStyle = .standard
    /// Live watch map. Route growth must not yank the camera while the person is panning.
    var refitsOnChange: Bool = true
    /// After a pan or zoom, keep that camera until `fitToken` bumps.
    var suspendRefitAfterGesture: Bool = false

    @State private var position: MapCameraPosition = .automatic
    @State private var framedUser = false
    /// A finger or the Digital Crown moved the camera.
    @State private var holdCamera = false
    @State private var adjustingCamera = false
    /// Updated as soon as layout reports a size, so a later fit in the same turn sees it.
    @State private var mapSize = RouteMapSizeBox()

    var body: some View {
        map
    }

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            if showsUser, liveUserMarker, let userCoordinate {
                Annotation("当前位置", coordinate: userCoordinate, anchor: .center) {
                    // `#if` is illegal inside a call's argument list. Keep each call complete.
                    #if canImport(UIKit)
                    LiveUserMarker(
                        name: userName,
                        image: userAvatar,
                        courseDegrees: userCourseDegrees,
                        accuracyMeters: userAccuracyMeters,
                        diameter: 26
                    )
                    #else
                    LiveUserMarker(
                        name: userName,
                        courseDegrees: userCourseDegrees,
                        accuracyMeters: userAccuracyMeters,
                        diameter: 26
                    )
                    #endif
                }
                .annotationTitles(.hidden)
            } else if showsUser {
                UserAnnotation()
            }
            if planned.count >= 2 {
                MapPolyline(coordinates: planned.map(\.coordinate))
                    .stroke(plannedColor, lineWidth: 4)
            }
            if route.count >= 2 {
                MapPolyline(coordinates: route.map(\.coordinate))
                    .stroke(routeColor, lineWidth: routeLineWidth)
            }
            if showsEndpoints, let start = route.first {
                Annotation("起点", coordinate: start.coordinate, anchor: .center) {
                    endpointMark(square: false)
                        .accessibilityLabel("起点")
                }
                .annotationTitles(.hidden)
            }
            if showsEndpoints, route.count >= 2, let end = route.last {
                Annotation("终点", coordinate: end.coordinate, anchor: .center) {
                    endpointMark(square: true)
                        .accessibilityLabel("终点")
                }
                .annotationTitles(.hidden)
            }
            ForEach(kilometers) { mark in
                Annotation("第 \(mark.kilometer) 公里", coordinate: CLLocationCoordinate2D(
                    latitude: mark.latitude,
                    longitude: mark.longitude
                ), anchor: .center) {
                    kilometerMark(mark.kilometer)
                        .accessibilityLabel("第 \(mark.kilometer) 公里")
                }
                .annotationTitles(.hidden)
            }
            ForEach(teammates) { mate in
                Annotation(mate.name, coordinate: mate.coordinate) {
                    VStack(spacing: 2) {
                        Text(mate.name)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.omniInk)
                        Circle()
                            .fill(Color.omniCobalt)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    }
                }
            }
        }
        .mapStyle(style)
        .modifier(RouteMapControlModifier(hidden: hidesMapControls))
        .modifier(RouteMapBottomInset(length: bottomInset))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RouteMapSizeKey.self, value: geo.size)
            }
        }
        .onPreferenceChange(RouteMapSizeKey.self) { size in
            guard size.width > 1, size.height > 1, size != mapSize.value else { return }
            mapSize.value = size
            if obscuredTopFraction > 0.02 {
                frameCamera()
            }
        }
        .onAppear {
            frameCamera()
            if userCoordinate != nil {
                framedUser = true
            }
        }
        .onMapCameraChange(frequency: .onEnd) { _ in
            // Swallow the settle from our own frameCamera / first fit so
            // suspendRefitAfterGesture maps (watch live) stay free to follow
            // until the wearer actually pans or pinches.
            if adjustingCamera {
                adjustingCamera = false
                return
            }
            guard suspendRefitAfterGesture else { return }
            holdCamera = true
        }
        .onChange(of: route.count) { _, _ in refitIfAllowed() }
        .onChange(of: planned) { _, _ in refitIfAllowed() }
        .onChange(of: kilometers.count) { _, _ in refitIfAllowed() }
        .onChange(of: userCoordinate?.latitude) { _, _ in frameUserOnce() }
        .onChange(of: userCoordinate?.longitude) { _, _ in frameUserOnce() }
        .onChange(of: fitToken) { _, _ in
            holdCamera = false
            frameCamera()
        }
        .onChange(of: obscuredTopFraction) { _, _ in refitIfAllowed() }
        .onChange(of: obscuredBottomFraction) { _, _ in refitIfAllowed() }
    }

    private func refitIfAllowed() {
        guard !holdCamera else { return }
        guard refitsOnChange else { return }
        frameCamera()
    }

    private func endpointMark(square: Bool) -> some View {
        let side: CGFloat = 14
        return Group {
            if square {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(routeColor)
                    .frame(width: side, height: side)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(Color.white, lineWidth: 2)
                    )
            } else {
                Circle()
                    .fill(routeColor)
                    .frame(width: side, height: side)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
            }
        }
        .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
    }

    /// Matches the phone live-map kilometer discs: black fill, white number.
    private func kilometerMark(_ kilometer: Int) -> some View {
        let side: CGFloat = kilometer >= 10 ? 18 : 16
        return Text("\(kilometer)")
            .font(.system(size: kilometer >= 10 ? 9 : 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color.black, in: Circle())
            .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
    }

    /// The first user fix is part of the frame. Later fixes do not move the camera.
    private func frameUserOnce() {
        guard showsUser, userCoordinate != nil, !framedUser, !holdCamera else { return }
        framedUser = true
        frameCamera()
    }

    private func frameCamera() {
        adjustingCamera = true
        var coords = route.map(\.coordinate) + planned.map(\.coordinate) + teammates.map(\.coordinate)
        coords.append(contentsOf: kilometers.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        })
        let hasLine = !route.isEmpty || !planned.isEmpty || !teammates.isEmpty || !kilometers.isEmpty
        if showsUser, let userCoordinate, hasLine {
            coords.append(userCoordinate)
        }
        if showsUser, !hasLine {
            position = .userLocation(fallback: .automatic)
            return
        }
        guard let region = GeoFit.region(coords) else {
            if showsUser {
                position = .userLocation(fallback: .automatic)
            }
            return
        }
        position = .region(biased(region))
    }

    /// Bottom sheet keeps the original latitude-only shift. A top obstruction fits the
    /// track into the clear band, using the measured map size so a wide route stays centered.
    private func biased(_ region: MKCoordinateRegion) -> MKCoordinateRegion {
        if obscuredTopFraction > 0.02 {
            return GeoFit.visibleRegion(
                region,
                in: mapSize.value,
                topFraction: obscuredTopFraction,
                bottomFraction: obscuredBottomFraction
            )
        }
        let fraction = obscuredBottomFraction
        guard fraction > 0.05, fraction < 0.85 else { return region }
        let visible = 1 - fraction
        guard visible > 0.1 else { return region }
        var shifted = region
        shifted.span.latitudeDelta = region.span.latitudeDelta / visible
        shifted.center.latitude = region.center.latitude - shifted.span.latitudeDelta * fraction / 2
        return shifted
    }
}

private final class RouteMapSizeBox {
    var value = CGSize.zero
}

private struct RouteMapSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0, next.height > 0 {
            value = next
        }
    }
}

private struct RouteMapBottomInset: ViewModifier {
    var length: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if length > 0 {
            content.safeAreaPadding(.bottom, length)
        } else {
            content
        }
    }
}

private struct RouteMapControlModifier: ViewModifier {
    var hidden: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if hidden {
            content.mapControls { }
        } else {
            content
        }
    }
}

enum GeoFit {
    static func region(_ coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = coordinates.first else { return nil }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for coordinate in coordinates {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude)
            maxLon = max(maxLon, coordinate.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        // 1.6× is the full-screen pad for share, library, and maps without a
        // title/card band. Workout detail and route detail use RouteBandFit (1.2×).
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.008, (maxLat - minLat) * 1.6),
            longitudeDelta: max(0.008, (maxLon - minLon) * 1.6)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    /// The region MapKit should display so `fitted` sits in the vertical band that is not
    /// covered from the top or the bottom. Fractions are of the map view's height.
    /// MapKit aspect-fits a region to the whole view, so latitude grows until that band
    /// contains `fitted`, and the original center lands on the band's center.
    ///
    /// Route detail does not use `region` for this. That 1.6× box is for the other maps.
    /// The band math itself lives in `RouteBandFit.visibleRegion`.
    static func visibleRegion(
        _ fitted: MKCoordinateRegion,
        in viewSize: CGSize,
        topFraction: Double,
        bottomFraction: Double
    ) -> MKCoordinateRegion {
        let span = RouteBandFit.visibleRegion(
            content: RouteSpan(
                centerLatitude: fitted.center.latitude,
                centerLongitude: fitted.center.longitude,
                latitudeDelta: fitted.span.latitudeDelta,
                longitudeDelta: fitted.span.longitudeDelta
            ),
            viewWidth: Double(viewSize.width),
            viewHeight: Double(viewSize.height),
            topFraction: topFraction,
            bottomFraction: bottomFraction
        )
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: span.centerLatitude, longitude: span.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: span.latitudeDelta, longitudeDelta: span.longitudeDelta)
        )
    }
}

final class LocationPermission: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    /// Where the marker is drawn. With `showsCachedFix`, this may briefly be a recent
    /// cached fix until a fresh one lands.
    @Published var coordinate: CLLocationCoordinate2D?
    /// Degrees clockwise from true north. `nil` until the compass has a fix.
    @Published var headingDegrees: Double?
    /// Horizontal accuracy in meters. Lower is stronger GPS signal for the start puck.
    @Published var horizontalAccuracyMeters: Double?
    /// Latest fix that was taken just now. A cached location must not arm GO or anchor the workout.
    private(set) var latestFix: CLLocation?
    private var shownTimestamp: Date?
    private var wantsUpdates = false
    private var askedPrecise = false
    private var retryGeneration = 0
    private var updatesPaused = false
    /// Off for maps that treat the first coordinate as the live fix.
    private let showsCachedFix: Bool

    init(showsCachedFix: Bool = false) {
        self.showsCachedFix = showsCachedFix
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.headingFilter = 2
    }

    func request() {
        begin(asksPreciseAgain: true, restarts: false)
    }

    /// The training map opened or locate was tapped. Gets a current fix even when
    /// Core Location paused updates or went quiet since the last request.
    func refresh() {
        begin(asksPreciseAgain: false, restarts: true)
    }

    /// Manual locate. Same restart as `refresh()`, and may ask for precise location again.
    func locate() {
        begin(asksPreciseAgain: true, restarts: true)
    }

    private var isAuthorized: Bool {
        let status = manager.authorizationStatus
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }

    private var hasFreshFix: Bool {
        guard let latestFix else { return false }
        return TrackNoise.isFreshFix(timestamp: latestFix.timestamp)
    }

    private func begin(asksPreciseAgain: Bool, restarts: Bool) {
        wantsUpdates = true
        manager.requestWhenInUseAuthorization()
        #if os(iOS)
        if isAuthorized,
           manager.accuracyAuthorization != .fullAccuracy,
           asksPreciseAgain || !askedPrecise {
            askedPrecise = true
            manager.requestTemporaryFullAccuracyAuthorization(
                withPurposeKey: "FullAccuracy"
            ) { _ in }
        }
        #endif
        if restarts, isAuthorized, needsRestart {
            // Calling start again on a running manager sends no new event. Stopping first does.
            manager.stopUpdatingLocation()
        }
        startUpdates()
        if restarts {
            scheduleRetry(attempt: 0)
        }
    }

    private var needsRestart: Bool {
        StartMapLocate.shouldRestartUpdates(hasFreshFix: hasFreshFix, paused: updatesPaused)
    }

    private func startUpdates() {
        manager.startUpdatingLocation()
        if isAuthorized {
            updatesPaused = false
        }
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
        seedFromCache()
    }

    private func seedFromCache() {
        guard showsCachedFix, isAuthorized, let cached = manager.location else { return }
        accept([cached])
    }

    private func scheduleRetry(attempt: Int) {
        retryGeneration += 1
        guard needsRestart, let delay = StartMapLocate.retryDelay(attempt: attempt) else { return }
        let generation = retryGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == self.retryGeneration, self.needsRestart else { return }
            if self.isAuthorized {
                self.manager.stopUpdatingLocation()
                self.startUpdates()
            }
            self.scheduleRetry(attempt: attempt + 1)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard wantsUpdates, isAuthorized else { return }
        startUpdates()
    }

    #if os(iOS)
    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        updatesPaused = true
    }

    func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
        updatesPaused = false
    }
    #endif

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        accept(locations)
    }

    private func accept(_ locations: [CLLocation]) {
        guard let location = locations.last(where: {
            $0.horizontalAccuracy >= 0 && TrackNoise.isFreshFix(timestamp: $0.timestamp)
        }) else {
            showCached(locations)
            return
        }
        retryGeneration += 1
        latestFix = location
        shownTimestamp = location.timestamp
        coordinate = location.coordinate
        horizontalAccuracyMeters = location.horizontalAccuracy
    }

    /// Marker only. `latestFix` and `horizontalAccuracyMeters` keep waiting for a fresh fix.
    private func showCached(_ locations: [CLLocation]) {
        guard showsCachedFix,
              let cached = locations.last(where: { $0.horizontalAccuracy >= 0 }),
              CLLocationCoordinate2DIsValid(cached.coordinate),
              StartMapLocate.acceptsDisplaySeed(
                  timestamp: cached.timestamp,
                  accuracyMeters: cached.horizontalAccuracy,
                  shownTimestamp: shownTimestamp,
                  approximate: manager.accuracyAuthorization == .reducedAccuracy
              ) else { return }
        shownTimestamp = cached.timestamp
        coordinate = cached.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let degrees = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard degrees >= 0 else { return }
        headingDegrees = degrees
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        true
    }
}
