import MapKit
import SwiftUI
import UIKit

enum TrackCreditPlacement {
    /// Start map. The round button owns the bottom center.
    case topCenter
    /// Live, record, and the library. Sits above the sheet or the tool card.
    case bottomLeading
}

struct TrackVertex: Equatable, Identifiable {
    var id: Int
    var latitude: Double
    var longitude: Double
    var label: String
}

/// How kilometer discs look and cull on `SkyTrackMap`.
enum TrackKilometerStyle: Equatable {
    /// Live workout: black disc, newest-first when discs collide.
    case workout
    /// Route / record detail: white disc with primary border, lifted, same cull as `OfflineRouteMap`.
    case route
}

/// Phone map for start, live, record detail, and the route library.
/// The track is `TrackOverlay`. Tiles are Tianditu, or the system map after fallback.
struct SkyTrackMap: UIViewRepresentable {
    var route: [GeoPoint]
    var planned: [GeoPoint] = []
    var teammates: [TeammateLive] = []
    /// Live workout / record detail. One disc per finished kilometer.
    var kilometers: [KilometerMarker] = []
    /// Record detail uses `.route` so discs match the route-detail page.
    var kilometerStyle: TrackKilometerStyle = .workout
    /// Start-map selected course. Same pins as the route-detail map.
    var checkpoints: [RouteCheckpointMark] = []
    var showsUser: Bool = false
    var userCoordinate: CLLocationCoordinate2D? = nil
    /// Start map. Degrees clockwise from true north for the signal fan.
    var userHeadingDegrees: Double? = nil
    /// Start map. Horizontal accuracy in meters; drives green / yellow / red fan color.
    var userAccuracyMeters: Double? = nil
    /// Training start / live workout. Custom avatar + GPS signal fan instead of the system blue dot.
    var liveUserMarker: Bool = false
    var userCourseDegrees: Double? = nil
    var userName: String = ""
    var userAvatar: UIImage? = nil
    var showsEndpoints: Bool = false
    /// When set, overrides `showsEndpoints` for the 起 pin alone.
    var showsStartEndpoint: Bool? = nil
    /// When set, overrides `showsEndpoints` for the 终 pin alone.
    var showsEndEndpoint: Bool? = nil
    /// Pins use these points when non-empty so a progressive draw can keep full-route 起/终.
    var endpointSource: [GeoPoint] = []
    /// When non-empty, the camera fits this path instead of the drawn `route` (track replay).
    var fitSource: [GeoPoint] = []
    /// Workout detail paints the route by pace. Other screens keep the solid primary stroke.
    var paintsPace: Bool = false
    /// Start-map selected course. Elevation gradient like the route-detail map.
    var paintsElevation: Bool = false
    var basemapMode: SkyBasemapMode
    var bottomInset: CGFloat = 0
    var obscuredTopFraction: Double = 0
    var obscuredBottomFraction: Double = 0
    var fitToken: Int = 0
    var creditPlacement: TrackCreditPlacement = .bottomLeading
    var creditBottomInset: CGFloat = 8
    var scrollEnabled: Bool = true
    var vertices: [TrackVertex] = []
    /// Library editing fits once. The other maps follow `RouteMap`'s refit.
    var refitsOnChange: Bool = true
    /// Detail playback. A new value starts from the beginning; nil restores the full pace stroke.
    var replayToken: Int? = nil
    var onReplayFinished: (() -> Void)? = nil
    /// Live workout. After a pinch or drag, the camera stays put until locate.
    var suspendRefitAfterGesture: Bool = false
    /// Locate. Keeps the user in the middle of the map area above `bottomInset`.
    var followsUser: Bool = false
    /// Bumps when locate is tapped so a held camera recenters once.
    var locateToken: Int = 0
    /// Start map. Locate always restores the street-level span instead of keeping a pinch zoom.
    var resetsSpanOnLocate: Bool = false
    /// Start map. A locate waits for a fix and a laid-out map. Without `followsUser`
    /// it frames the course with the user, and refits if the user drifts out of view.
    var keepsUserVisible: Bool = false
    /// False jumps straight to the user, for a locate that runs as the page opens.
    var animatesLocate: Bool = true
    var onUserCameraChange: (() -> Void)? = nil
    var onTap: ((CLLocationCoordinate2D) -> Void)? = nil
    var onVertexDrag: ((Int, CLLocationCoordinate2D) -> Void)? = nil

    func makeCoordinator() -> SkyTrackMapCoordinator {
        SkyTrackMapCoordinator()
    }

    func makeUIView(context: Context) -> SkyMapContainer {
        let container = SkyMapContainer()
        let map = container.map
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.insetsLayoutMarginsFromSafeArea = false
        map.accessibilityLabel = "地图"
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(SkyTrackMapCoordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(SkyTrackMapCoordinator.handleVertexPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        map.addGestureRecognizer(pan)
        context.coordinator.tap = tap
        context.coordinator.vertexPan = pan
        let coordinator = context.coordinator
        container.onLayout = { [weak container, weak coordinator] in
            guard let container, let coordinator else { return }
            coordinator.noteLayout(container)
        }
        return container
    }

    func updateUIView(_ container: SkyMapContainer, context: Context) {
        let map = container.map
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.onVertexDrag = onVertexDrag
        coordinator.mode = basemapMode
        coordinator.showsUser = showsUser
        coordinator.userCoordinate = userCoordinate
        coordinator.userHeadingDegrees = userHeadingDegrees
        coordinator.userAccuracyMeters = userAccuracyMeters
        coordinator.liveUserMarker = liveUserMarker
        coordinator.userCourseDegrees = userCourseDegrees
        coordinator.userName = userName
        coordinator.userAvatar = userAvatar
        coordinator.showsEndpoints = showsEndpoints
        coordinator.showsStartEndpoint = showsStartEndpoint
        coordinator.showsEndEndpoint = showsEndEndpoint
        coordinator.endpointSource = endpointSource
        coordinator.fitSource = fitSource
        coordinator.paintsPace = paintsPace
        coordinator.paintsElevation = paintsElevation
        coordinator.kilometerStyle = kilometerStyle
        coordinator.obscuredTopFraction = obscuredTopFraction
        coordinator.obscuredBottomFraction = obscuredBottomFraction
        coordinator.fitToken = fitToken
        coordinator.refitsOnChange = refitsOnChange
        coordinator.replayToken = replayToken
        coordinator.onReplayFinished = onReplayFinished
        coordinator.suspendRefitAfterGesture = suspendRefitAfterGesture
        coordinator.followsUser = followsUser
        coordinator.locateToken = locateToken
        coordinator.resetsSpanOnLocate = resetsSpanOnLocate
        coordinator.keepsUserVisible = keepsUserVisible
        coordinator.animatesLocate = animatesLocate
        coordinator.onUserCameraChange = onUserCameraChange
        coordinator.bottomInset = bottomInset
        container.placement = creditPlacement
        container.creditBottomInset = max(creditBottomInset, bottomInset)
        container.setCredit("")
        map.isScrollEnabled = scrollEnabled
        map.isZoomEnabled = true
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        // Training start and live workout both use the avatar puck + GPS signal fan.
        // Create-route still uses `StartLocationAnnotation`. Never show the system blue dot.
        map.showsUserLocation = false
        map.pointOfInterestFilter = basemapMode == .tianditu ? .excludingAll : nil
        let inset = max(0, bottomInset)
        if abs(map.layoutMargins.bottom - inset) > 0.5 {
            var margins = map.layoutMargins
            margins.bottom = inset
            map.layoutMargins = margins
        }
        coordinator.tap?.isEnabled = onTap != nil
        coordinator.vertexPan?.isEnabled = onVertexDrag != nil
        coordinator.sync(
            route: route,
            planned: planned,
            teammates: teammates,
            kilometers: kilometers,
            checkpoints: checkpoints,
            vertices: vertices,
            map: map
        )
        MapLegalChrome.hideProviderChrome(on: map)
    }
}

final class SkyMapContainer: UIView {
    let map = MKMapView()
    let credit = BasemapCreditLabel()
    var placement: TrackCreditPlacement = .bottomLeading
    var creditBottomInset: CGFloat = 8
    var onLayout: (() -> Void)?
    private var notifying = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.backgroundColor = SkyBasemapInstaller.backdrop
        addSubview(map)
        addSubview(credit)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setCredit(_ text: String) {
        credit.setText(text)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        let size = credit.sizeThatFits(.zero)
        switch placement {
        case .topCenter:
            let top = max(safeAreaInsets.top, 47) + 8
            credit.frame = CGRect(x: (bounds.width - size.width) / 2, y: top, width: size.width, height: size.height)
        case .bottomLeading:
            let y = bounds.height - creditBottomInset - size.height - 8
            credit.frame = CGRect(x: 12, y: max(8, y), width: size.width, height: size.height)
        }
        guard !notifying else { return }
        notifying = true
        onLayout?()
        notifying = false
    }
}

final class ReplayTickProxy: NSObject {
    weak var owner: SkyTrackMapCoordinator?

    @objc func tick(_ link: CADisplayLink) {
        owner?.replayTick(link)
    }
}

final class SkyTrackMapCoordinator: NSObject, MKMapViewDelegate {
    var onTap: ((CLLocationCoordinate2D) -> Void)?
    var onVertexDrag: ((Int, CLLocationCoordinate2D) -> Void)?
    var mode: SkyBasemapMode = .system
    var showsUser = false
    var userCoordinate: CLLocationCoordinate2D?
    var userHeadingDegrees: Double?
    var userAccuracyMeters: Double?
    var liveUserMarker = false
    var userCourseDegrees: Double?
    var userName = ""
    var userAvatar: UIImage?
    var showsEndpoints = false
    var showsStartEndpoint: Bool?
    var showsEndEndpoint: Bool?
    var endpointSource: [GeoPoint] = []
    var fitSource: [GeoPoint] = []
    var paintsPace = false
    var paintsElevation = false
    var kilometerStyle: TrackKilometerStyle = .workout
    var obscuredTopFraction = 0.0
    var obscuredBottomFraction = 0.0
    var fitToken = 0
    var refitsOnChange = true
    var replayToken: Int?
    var onReplayFinished: (() -> Void)?
    var suspendRefitAfterGesture = false
    var followsUser = false
    var locateToken = 0
    var resetsSpanOnLocate = false
    var keepsUserVisible = false
    var animatesLocate = true
    var onUserCameraChange: (() -> Void)?
    var bottomInset: CGFloat = 0
    var tap: UITapGestureRecognizer?
    var vertexPan: UIPanGestureRecognizer?

    private var tiles: [MKTileOverlay] = []
    private var routeOverlay: TrackOverlay?
    private var plannedOverlay: TrackOverlay?
    private var endpointAnnotations: [EndpointAnnotation] = []
    private var teammateAnnotations: [TeammateAnnotation] = []
    private var kilometerAnnotations: [TrackKilometerAnnotation] = []
    private var checkpointAnnotations: [CheckpointAnnotation] = []
    private var vertexAnnotations: [VertexAnnotation] = []
    private var liveUserAnnotation: LiveUserAnnotation?
    private var startUserAnnotation: StartLocationAnnotation?
    private var appliedMode: SkyBasemapMode?
    private var appliedRoute: [GeoPoint] = []
    private var appliedPlanned: [GeoPoint] = []
    private var appliedTeammates: [TeammateLive] = []
    private var appliedKilometers: [KilometerMarker] = []
    private var appliedCheckpoints: [RouteCheckpointMark] = []
    private var appliedKilometerStyle: TrackKilometerStyle = .workout
    private var appliedVertices: [TrackVertex] = []
    private var appliedShowStart = false
    private var appliedShowEnd = false
    private var appliedEndpointSource: [GeoPoint] = []
    private var appliedFitSource: [GeoPoint] = []
    private var appliedPaintsPace = false
    private var appliedPaintsElevation = false
    private var activeReplayToken: Int?
    private var replayLink: CADisplayLink?
    private var replayProxy: ReplayTickProxy?
    private weak var replayMap: MKMapView?
    private var replayEpoch: CFTimeInterval?
    private var replayHoldEpoch: CFTimeInterval?
    private var replayHolding = false
    private var replayStoredMeters = 0.0
    private var replayDuration = 0.0
    private var replayKilometers: [KilometerMarker] = []
    private var replayProgress = 0.0

    deinit {
        replayLink?.invalidate()
    }

    private var resolvedShowStart: Bool { showsStartEndpoint ?? showsEndpoints }
    private var resolvedShowEnd: Bool { showsEndEndpoint ?? showsEndpoints }
    private var framedUser = false
    private var didFit = false
    private var lastFitToken = -1
    private var lastLocateToken = -1
    private var lastSize = CGSize.zero
    private var dragIndex: Int?
    /// A finger moved the camera. Route updates must not call `fit()` until locate.
    private var holdCamera = false
    private var adjustingCamera = false
    private var lastCentered: CLLocationCoordinate2D?
    private var lastCenteredInset: CGFloat = -1
    /// `keepsUserVisible`: a locate that still owes the camera a move.
    private var pendingLocate = false
    /// User position included in the last course fit.
    private var lastFittedUser: CLLocationCoordinate2D?

    func noteLayout(_ container: SkyMapContainer) {
        let size = container.map.bounds.size
        guard size.width > 40, size.height > 40 else { return }
        let sizeChanged = abs(size.width - lastSize.width) > 0.5 || abs(size.height - lastSize.height) > 0.5
        lastSize = size
        guard sizeChanged else { return }
        defer { refreshKilometers(on: container.map) }
        if applyPendingLocate(on: container.map) {
            return
        }
        if frameFirstUserIfNeeded(on: container.map) {
            return
        }
        if followsUser, !holdCamera {
            centerUser(on: container.map, animated: false, forceDefaultSpan: false)
            return
        }
        guard !holdCamera else { return }
        if !didFit || (refitsOnChange && obscuredTopFraction > 0.02) {
            fit(on: container.map)
        }
    }

    func sync(
        route: [GeoPoint],
        planned: [GeoPoint],
        teammates: [TeammateLive],
        kilometers: [KilometerMarker],
        checkpoints: [RouteCheckpointMark],
        vertices: [TrackVertex],
        map: MKMapView
    ) {
        let modeChanged = appliedMode != mode
        let routeDirty = route != appliedRoute
        let plannedDirty = planned != appliedPlanned
        let showStart = resolvedShowStart
        let showEnd = resolvedShowEnd
        let resolvedEndpointSource = endpointSource.isEmpty ? route : endpointSource
        let endpointsDirty =
            appliedShowStart != showStart
            || appliedShowEnd != showEnd
            || appliedEndpointSource != resolvedEndpointSource
        let fitSourceDirty = appliedFitSource != fitSource
        let paceDirty = appliedPaintsPace != paintsPace
        let elevationDirty = appliedPaintsElevation != paintsElevation
        let checkpointsDirty = checkpoints != appliedCheckpoints
        if modeChanged {
            appliedMode = mode
            didFit = false
            tiles = SkyBasemapInstaller.attach(to: map, mode: mode, removing: tiles)
        }
        // Apply before route replace so a growing solid stroke can lock the full-course bounds.
        if fitSourceDirty {
            appliedFitSource = fitSource
        }
        var replacedRoute = false
        if modeChanged || routeDirty || paceDirty || elevationDirty {
            appliedRoute = route
            appliedPaintsPace = paintsPace
            appliedPaintsElevation = paintsElevation
            let style: TrackStyle
            if paintsPace {
                style = .pace
            } else if paintsElevation {
                style = .elevation
            } else {
                style = .solid(TrackPaint.primary)
            }
            replace(route, style: style, existing: &routeOverlay, on: map, locksToCourse: true)
            replacedRoute = true
        }
        syncReplay(kilometers: kilometers, route: route, map: map, replacedRoute: replacedRoute)
        let replayOwnsChrome = replayLink != nil
        if !replayOwnsChrome, modeChanged || endpointsDirty {
            appliedShowStart = showStart
            appliedShowEnd = showEnd
            appliedEndpointSource = resolvedEndpointSource
            replaceEndpoints(on: map)
        }
        if modeChanged || plannedDirty {
            appliedPlanned = planned
            replace(planned, style: .solid(TrackPaint.planned), existing: &plannedOverlay, on: map)
        }
        if modeChanged || teammates != appliedTeammates {
            appliedTeammates = teammates
            replaceTeammates(teammates, on: map)
        }
        if modeChanged || checkpointsDirty {
            appliedCheckpoints = checkpoints
            replaceCheckpoints(checkpoints, on: map)
        }
        if modeChanged || vertices != appliedVertices {
            appliedVertices = vertices
            replaceVertices(vertices, on: map)
        }
        let styleChanged = appliedKilometerStyle != kilometerStyle
        if !replayOwnsChrome, modeChanged || styleChanged || kilometers != appliedKilometers {
            appliedKilometers = kilometers
            appliedKilometerStyle = kilometerStyle
            if (modeChanged || styleChanged), !kilometerAnnotations.isEmpty {
                // Datum or badge style moved every disc. Rebuild from the stored points.
                map.removeAnnotations(kilometerAnnotations)
                kilometerAnnotations = []
            }
            refreshKilometers(on: map)
        }
        if !replayOwnsChrome {
            syncLiveUser(on: map)
            syncStartUser(on: map)
        }
        // Restack above tiles / planned. Replay keeps the pace overlay in place and
        // only changes how far `draw` strokes it.
        if modeChanged || plannedDirty, let routeOverlay {
            map.removeOverlay(routeOverlay)
            map.addOverlay(routeOverlay)
        }
        let tokenChanged = fitToken != lastFitToken
        if tokenChanged {
            lastFitToken = fitToken
            // Detail “回到轨迹” bumps fitToken; clear a held camera so the refit runs.
            if fitToken > 0 {
                holdCamera = false
            }
        }
        let locateJumped = locateToken != lastLocateToken
        if locateJumped {
            lastLocateToken = locateToken
            holdCamera = false
            if keepsUserVisible, locateToken > 0 {
                pendingLocate = true
            }
        }
        if applyPendingLocate(on: map) {
            return
        }
        // First GPS fix: street-level frame before any holdCamera / follow branch.
        // Do not mark framed until bounds are ready and centerUser actually runs.
        if frameFirstUserIfNeeded(on: map) {
            return
        }
        if followsUser && !holdCamera {
            // A basemap switch can move the marker into another datum.
            let datumMoved = keepsUserVisible && modeChanged
            if locateJumped || lastCentered == nil || userMoved() || insetMoved() || datumMoved {
                centerUser(
                    on: map,
                    animated: locateJumped && locateToken > 0 && animatesLocate,
                    forceDefaultSpan: (locateJumped || (keepsUserVisible && lastCentered == nil)) && resetsSpanOnLocate
                )
            }
            return
        }
        guard !holdCamera else { return }
        let followContent = refitsOnChange && (routeDirty || plannedDirty || checkpointsDirty || fitSourceDirty)
        if modeChanged || tokenChanged || followContent || !didFit {
            // Animate only when the user taps locate / 回到轨迹 (fitToken > 0).
            fit(on: map, animated: tokenChanged && fitToken > 0)
        } else if userDriftedOutOfFit(on: map) {
            fit(on: map)
        }
    }

    /// Runs a waiting locate once the map has a size and, when following, a fix.
    private func applyPendingLocate(on map: MKMapView) -> Bool {
        guard keepsUserVisible, pendingLocate, !holdCamera else { return false }
        guard map.bounds.width > 40, map.bounds.height > 40 else { return false }
        if followsUser {
            guard userCoordinate != nil else { return false }
            pendingLocate = false
            let animated = animatesLocate && framedUser
            framedUser = true
            centerUser(on: map, animated: animated, forceDefaultSpan: resetsSpanOnLocate)
            return true
        }
        pendingLocate = false
        if userCoordinate != nil {
            framedUser = true
        }
        fit(on: map)
        return true
    }

    private func userDriftedOutOfFit(on map: MKMapView) -> Bool {
        guard keepsUserVisible, showsUser, hasFramableLine, let stored = userCoordinate else { return false }
        guard map.bounds.width > 40, map.bounds.height > 40 else { return false }
        guard let fitted = lastFittedUser else { return true }
        // About 20 m, so a fit MapKit cannot satisfy is not retried on every update.
        let latitude = stored.latitude - fitted.latitude
        let longitude = stored.longitude - fitted.longitude
        guard latitude * latitude + longitude * longitude > 0.00000004 else { return false }
        let point = map.convert(displayed(stored), toPointTo: map)
        return StartMapLocate.userLeftFrame(
            x: Double(point.x),
            y: Double(point.y),
            width: Double(map.bounds.width),
            height: Double(map.bounds.height)
        )
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        guard suspendRefitAfterGesture, !adjustingCamera, !holdCamera else { return }
        guard userIsGesturing(on: mapView) else { return }
        // Dragging an empty map while the first fix loads must not hide that fix.
        if keepsUserVisible, userCoordinate == nil, !hasFramableLine { return }
        holdCamera = true
        pendingLocate = false
        if mapView.userTrackingMode != .none {
            mapView.setUserTrackingMode(.none, animated: false)
        }
        onUserCameraChange?()
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        adjustingCamera = false
        refreshKilometers(on: mapView)
    }

    private func userIsGesturing(on view: UIView) -> Bool {
        for recognizer in view.gestureRecognizers ?? [] {
            if recognizer === tap || recognizer === vertexPan { continue }
            let movesCamera = recognizer is UIPanGestureRecognizer || recognizer is UIPinchGestureRecognizer
            guard movesCamera else { continue }
            switch recognizer.state {
            case .began, .changed, .ended:
                return true
            default:
                break
            }
        }
        for subview in view.subviews where userIsGesturing(on: subview) {
            return true
        }
        return false
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        TrackMapDrawing.renderer(for: overlay)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        TrackAnnotationViews.view(for: annotation, on: mapView, kilometerStyle: kilometerStyle)
    }

    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
        MapLegalChrome.hideProviderChrome(on: mapView)
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let map = gesture.view as? MKMapView else { return }
        let display = map.convert(gesture.location(in: map), toCoordinateFrom: map)
        onTap?(ChinaCoordinate.stored(fromDisplay: display, basemap: mode))
    }

    @objc func handleVertexPan(_ gesture: UIPanGestureRecognizer) {
        guard let map = gesture.view as? MKMapView else { return }
        let display = map.convert(gesture.location(in: map), toCoordinateFrom: map)
        let stored = ChinaCoordinate.stored(fromDisplay: display, basemap: mode)
        switch gesture.state {
        case .began:
            dragIndex = nearestVertex(to: gesture.location(in: map), on: map)
            guard let dragIndex else { return }
            onVertexDrag?(dragIndex, stored)
        case .changed:
            guard let dragIndex else { return }
            onVertexDrag?(dragIndex, stored)
        default:
            dragIndex = nil
        }
    }

    private func nearestVertex(to point: CGPoint, on map: MKMapView) -> Int? {
        var best: (Int, CGFloat)?
        for note in vertexAnnotations {
            let location = map.convert(note.coordinate, toPointTo: map)
            let distance = hypot(location.x - point.x, location.y - point.y)
            if distance <= 44, best == nil || distance < best!.1 {
                best = (note.index, distance)
            }
        }
        return best?.0
    }

    fileprivate func replayTick(_ link: CADisplayLink) {
        guard replayLink != nil else { return }
        guard let map = replayMap else {
            stopReplayLink()
            let finish = onReplayFinished
            DispatchQueue.main.async { finish?() }
            return
        }
        if replayEpoch == nil {
            replayEpoch = link.timestamp
        }
        if replayHolding {
            let hold = replayHoldEpoch ?? link.timestamp
            if link.timestamp - hold >= 0.45 {
                replayLink?.invalidate()
                replayLink = nil
                replayProxy = nil
                let finish = onReplayFinished
                DispatchQueue.main.async {
                    finish?()
                }
            }
            return
        }
        let elapsed = link.timestamp - (replayEpoch ?? link.timestamp)
        let progress = min(1, elapsed / max(replayDuration, 0.001))
        replayProgress = progress
        if progress >= 1 {
            showReplayFinished(on: map)
            replayHolding = true
            replayHoldEpoch = link.timestamp
            return
        }
        paintReplay(progress: progress, on: map)
    }

    private func syncReplay(
        kilometers: [KilometerMarker],
        route: [GeoPoint],
        map: MKMapView,
        replacedRoute: Bool
    ) {
        if let token = replayToken {
            if token != activeReplayToken {
                beginReplay(token: token, kilometers: kilometers, route: route, map: map)
            } else if replacedRoute, replayLink != nil {
                if replayHolding {
                    routeOverlay?.revealFraction = nil
                    redrawRoute(on: map)
                } else {
                    paintReplay(progress: replayProgress, on: map)
                }
            }
            return
        }
        guard activeReplayToken != nil || replayLink != nil else { return }
        stopReplayLink()
        activeReplayToken = nil
        replayHolding = false
        replayProgress = 0
        if let overlay = routeOverlay {
            overlay.revealFraction = nil
            if !replacedRoute {
                redrawRoute(on: map)
            }
        }
        removeReplayAvatar(on: map)
    }

    private func beginReplay(
        token: Int,
        kilometers: [KilometerMarker],
        route: [GeoPoint],
        map: MKMapView
    ) {
        stopReplayLink()
        activeReplayToken = token
        replayMap = map
        replayKilometers = kilometers
        replayStoredMeters = RouteStats.distance(route)
        replayDuration = TrackReplay.durationSeconds(distanceMeters: replayStoredMeters)
        replayEpoch = nil
        replayHolding = false
        replayHoldEpoch = nil
        replayProgress = 0
        appliedKilometers = []
        if !kilometerAnnotations.isEmpty {
            map.removeAnnotations(kilometerAnnotations)
            kilometerAnnotations = []
        }
        appliedShowStart = false
        appliedShowEnd = false
        let resolvedEndpointSource = endpointSource.isEmpty ? route : endpointSource
        appliedEndpointSource = resolvedEndpointSource
        replaceEndpoints(on: map)
        paintReplay(progress: 0, on: map)
        let proxy = ReplayTickProxy()
        proxy.owner = self
        replayProxy = proxy
        let link = CADisplayLink(target: proxy, selector: #selector(ReplayTickProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        replayLink = link
    }

    private func paintReplay(progress: Double, on map: MKMapView) {
        let clamped = min(1, max(0, progress))
        if let overlay = routeOverlay {
            overlay.revealFraction = clamped
            if map.overlays.contains(where: { $0 === overlay }) == false {
                map.addOverlay(overlay)
            }
            redrawRoute(on: map)
        }
        placeReplayAvatar(atFraction: clamped, on: map)
        let traveled = clamped * replayStoredMeters
        let showStart = traveled >= TrackReplay.startRevealMeters
        if showStart != appliedShowStart || appliedShowEnd {
            appliedShowStart = showStart
            appliedShowEnd = false
            replaceEndpoints(on: map)
        }
        let revealed = TrackReplay.revealedKilometers(replayKilometers, traveledMeters: traveled)
        if revealed.count != appliedKilometers.count {
            appliedKilometers = revealed
            refreshKilometers(on: map)
        }
    }

    private func showReplayFinished(on map: MKMapView) {
        if let overlay = routeOverlay {
            overlay.revealFraction = nil
            redrawRoute(on: map)
        }
        removeReplayAvatar(on: map)
        if !appliedShowStart || !appliedShowEnd {
            appliedShowStart = true
            appliedShowEnd = true
            replaceEndpoints(on: map)
        }
        if appliedKilometers.count != replayKilometers.count {
            appliedKilometers = replayKilometers
            refreshKilometers(on: map)
        }
    }

    private func placeReplayAvatar(atFraction fraction: Double, on map: MKMapView) {
        guard let sample = routeOverlay?.sample(atFraction: fraction) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            if let note = liveUserAnnotation {
                note.coordinate = sample.coordinate
                note.courseDegrees = sample.courseDegrees
                note.accuracyMeters = nil
                note.userName = userName
                note.avatar = userAvatar
                if let view = map.view(for: note) as? LiveUserMarkerAnnotationView {
                    view.apply(
                        name: userName,
                        image: userAvatar,
                        courseDegrees: sample.courseDegrees,
                        accuracyMeters: nil
                    )
                }
            } else {
                let note = LiveUserAnnotation(
                    coordinate: sample.coordinate,
                    courseDegrees: sample.courseDegrees,
                    accuracyMeters: nil,
                    userName: userName,
                    avatar: userAvatar
                )
                liveUserAnnotation = note
                map.addAnnotation(note)
            }
        }
        CATransaction.commit()
    }

    private func removeReplayAvatar(on map: MKMapView) {
        guard let liveUserAnnotation else { return }
        map.removeAnnotation(liveUserAnnotation)
        self.liveUserAnnotation = nil
    }

    private func stopReplayLink() {
        replayLink?.invalidate()
        replayLink = nil
        replayProxy = nil
    }

    private func redrawRoute(on map: MKMapView) {
        guard let overlay = routeOverlay, let renderer = map.renderer(for: overlay) else { return }
        renderer.setNeedsDisplay(overlay.boundingMapRect)
    }

    private func replace(
        _ points: [GeoPoint],
        style: TrackStyle,
        existing: inout TrackOverlay?,
        on map: MKMapView,
        locksToCourse: Bool = false
    ) {
        let shown = TrackDatum.displayed(points, mode: mode)
        let lockedBounds = locksToCourse ? courseBounds(containing: shown) : nil
        if case .solid(let color) = style, let current = existing, current.isSolid,
           let lockedBounds, sameMapRect(current.boundingMapRect, lockedBounds) {
            guard shown.count >= 2 else {
                map.removeOverlay(current)
                existing = nil
                return
            }
            current.updateSolid(points: shown, color: color)
            if let renderer = map.renderer(for: current) {
                renderer.setNeedsDisplay()
            } else {
                map.removeOverlay(current)
                map.addOverlay(current)
            }
            return
        }
        if let existing {
            map.removeOverlay(existing)
        }
        existing = nil
        guard shown.count >= 2 else { return }
        let overlay = TrackOverlay(points: shown, style: style, lockedBounds: lockedBounds)
        map.addOverlay(overlay)
        existing = overlay
    }

    private func sameMapRect(_ lhs: MKMapRect, _ rhs: MKMapRect) -> Bool {
        lhs.origin.x == rhs.origin.x
            && lhs.origin.y == rhs.origin.y
            && lhs.size.width == rhs.size.width
            && lhs.size.height == rhs.size.height
    }

    /// Full-course map rect when `drawn` lies inside `fitSource`. A fixed rect lets a solid
    /// stroke grow in place: MapKit only reads the bounds when the overlay is added.
    private func courseBounds(containing drawn: [GeoPoint]) -> MKMapRect? {
        let course = TrackDatum.displayed(fitSource, mode: mode)
        guard course.count >= 2, drawn.count >= 2 else { return nil }
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for point in course {
            let mapPoint = MKMapPoint(point.coordinate)
            minX = min(minX, mapPoint.x)
            maxX = max(maxX, mapPoint.x)
            minY = min(minY, mapPoint.y)
            maxY = max(maxY, mapPoint.y)
        }
        guard minX <= maxX else { return nil }
        let pad = 512.0
        let rect = MKMapRect(
            x: minX - pad,
            y: minY - pad,
            width: max(maxX - minX, 1) + pad * 2,
            height: max(maxY - minY, 1) + pad * 2
        )
        let contained = drawn.allSatisfy { rect.contains(MKMapPoint($0.coordinate)) }
        return contained ? rect : nil
    }

    private func replaceEndpoints(on map: MKMapView) {
        if !endpointAnnotations.isEmpty {
            map.removeAnnotations(endpointAnnotations)
            endpointAnnotations = []
        }
        let source = appliedEndpointSource
        let showStart = appliedShowStart
        let showEnd = appliedShowEnd
        guard showStart || showEnd, let first = source.first else { return }
        var notes: [EndpointAnnotation] = []
        if showStart {
            notes.append(EndpointAnnotation(coordinate: displayed(first.coordinate), square: false))
        }
        if showEnd, source.count >= 2, let last = source.last {
            notes.append(EndpointAnnotation(coordinate: displayed(last.coordinate), square: true))
        }
        guard !notes.isEmpty else { return }
        endpointAnnotations = notes
        map.addAnnotations(notes)
    }

    private func replaceCheckpoints(_ marks: [RouteCheckpointMark], on map: MKMapView) {
        if !checkpointAnnotations.isEmpty {
            map.removeAnnotations(checkpointAnnotations)
            checkpointAnnotations = []
        }
        let notes = marks.compactMap { mark -> CheckpointAnnotation? in
            guard mark.latitude.isFinite, mark.longitude.isFinite else { return nil }
            let stored = CLLocationCoordinate2D(latitude: mark.latitude, longitude: mark.longitude)
            return CheckpointAnnotation(
                name: mark.name,
                coordinate: displayed(stored)
            )
        }
        checkpointAnnotations = notes
        map.addAnnotations(notes)
    }

    private func replaceTeammates(_ mates: [TeammateLive], on map: MKMapView) {
        if !teammateAnnotations.isEmpty {
            map.removeAnnotations(teammateAnnotations)
        }
        let notes = mates.map { mate in
            TeammateAnnotation(label: TeammateMarkerText.label(for: mate), coordinate: displayed(mate.coordinate))
        }
        teammateAnnotations = notes
        map.addAnnotations(notes)
    }

    private func syncLiveUser(on map: MKMapView) {
        guard liveUserMarker, showsUser, let stored = userCoordinate else {
            if let liveUserAnnotation {
                map.removeAnnotation(liveUserAnnotation)
                self.liveUserAnnotation = nil
            }
            return
        }
        let coordinate = displayed(stored)
        if let liveUserAnnotation {
            liveUserAnnotation.coordinate = coordinate
            liveUserAnnotation.courseDegrees = userCourseDegrees
            liveUserAnnotation.accuracyMeters = userAccuracyMeters
            liveUserAnnotation.userName = userName
            liveUserAnnotation.avatar = userAvatar
            if let view = map.view(for: liveUserAnnotation) as? LiveUserMarkerAnnotationView {
                view.apply(
                    name: userName,
                    image: userAvatar,
                    courseDegrees: userCourseDegrees,
                    accuracyMeters: userAccuracyMeters
                )
            }
            return
        }
        let note = LiveUserAnnotation(
            coordinate: coordinate,
            courseDegrees: userCourseDegrees,
            accuracyMeters: userAccuracyMeters,
            userName: userName,
            avatar: userAvatar
        )
        liveUserAnnotation = note
        map.addAnnotation(note)
    }

    /// Create-route puck: blue breathing disc + 60° heading fan colored by GPS accuracy.
    private func syncStartUser(on map: MKMapView) {
        guard showsUser, !liveUserMarker, let stored = userCoordinate else {
            if let startUserAnnotation {
                map.removeAnnotation(startUserAnnotation)
                self.startUserAnnotation = nil
            }
            return
        }
        let coordinate = displayed(stored)
        if let startUserAnnotation {
            startUserAnnotation.coordinate = coordinate
            startUserAnnotation.headingDegrees = userHeadingDegrees
            startUserAnnotation.accuracyMeters = userAccuracyMeters
            if let view = map.view(for: startUserAnnotation) as? StartLocationAnnotationView {
                view.apply(
                    headingDegrees: userHeadingDegrees,
                    accuracyMeters: userAccuracyMeters
                )
            }
            return
        }
        let note = StartLocationAnnotation(
            coordinate: coordinate,
            headingDegrees: userHeadingDegrees,
            accuracyMeters: userAccuracyMeters
        )
        startUserAnnotation = note
        map.addAnnotation(note)
    }

    /// Zooming changes which discs touch, so this runs on every camera change as well.
    private func refreshKilometers(on map: MKMapView) {
        let wanted = visibleKilometers(on: map)
        let stale = kilometerAnnotations.filter { !wanted.contains($0.marker) }
        if !stale.isEmpty {
            map.removeAnnotations(stale)
            kilometerAnnotations.removeAll { !wanted.contains($0.marker) }
        }
        let shown = kilometerAnnotations.map(\.marker)
        let fresh = wanted.filter { !shown.contains($0) }.map { marker in
            TrackKilometerAnnotation(marker: marker, coordinate: displayed(marker))
        }
        guard !fresh.isEmpty else { return }
        kilometerAnnotations.append(contentsOf: fresh)
        map.addAnnotations(fresh)
    }

    private func visibleKilometers(on map: MKMapView) -> [KilometerMarker] {
        guard !appliedKilometers.isEmpty, map.bounds.width > 40, map.bounds.height > 40 else { return [] }
        let numbers: Set<Int>
        switch kilometerStyle {
        case .workout:
            let discs = appliedKilometers.map { marker in
                let point = map.convert(displayed(marker), toPointTo: map)
                return RouteKilometerLabels.trackDisc(
                    kilometer: marker.kilometer,
                    at: (x: Double(point.x), y: Double(point.y))
                )
            }
            numbers = Set(RouteKilometerLabels.newestFirst(discs: discs))
        case .route:
            let discs = appliedKilometers.map { marker in
                let point = map.convert(displayed(marker), toPointTo: map)
                return RouteKilometerLabels.disc(
                    kilometer: marker.kilometer,
                    at: (x: Double(point.x), y: Double(point.y))
                )
            }
            numbers = Set(RouteKilometerLabels.visible(discs: discs, avoiding: []))
        }
        return appliedKilometers.filter { numbers.contains($0.kilometer) }
    }

    private func displayed(_ marker: KilometerMarker) -> CLLocationCoordinate2D {
        displayed(CLLocationCoordinate2D(latitude: marker.latitude, longitude: marker.longitude))
    }

    private func replaceVertices(_ vertices: [TrackVertex], on map: MKMapView) {
        if !vertexAnnotations.isEmpty {
            map.removeAnnotations(vertexAnnotations)
        }
        let notes = vertices.map { vertex in
            VertexAnnotation(
                index: vertex.id,
                label: vertex.label,
                coordinate: displayed(CLLocationCoordinate2D(latitude: vertex.latitude, longitude: vertex.longitude))
            )
        }
        vertexAnnotations = notes
        map.addAnnotations(notes)
    }

    private func displayed(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        ChinaCoordinate.display(fromStored: coordinate, basemap: mode)
    }

    private func fit(on map: MKMapView, animated: Bool = false) {
        guard map.bounds.width > 40, map.bounds.height > 40 else { return }
        let hasLine = hasFramableLine
        if showsUser, !hasLine {
            // Custom start/live pucks keep `showsUserLocation` off, so `.follow`
            // never zooms. Always frame with an explicit street-level region.
            centerUser(on: map, animated: animated, forceDefaultSpan: false)
            return
        }
        if map.userTrackingMode != .none {
            adjustingCamera = true
            map.setUserTrackingMode(.none, animated: false)
            releaseCameraAdjust()
        }
        guard let region = camera(on: map) else { return }
        didFit = true
        lastFittedUser = userCoordinate
        if keepsUserVisible {
            // The camera left the user, so resuming follow has to center again.
            lastCentered = nil
        }
        if regionClose(map.region, to: region) { return }
        adjustingCamera = true
        map.setRegion(region, animated: animated)
        // Animated camera clears `adjustingCamera` in regionDidChangeAnimated.
        if !animated {
            releaseCameraAdjust()
        }
    }

    /// A full course to frame. `fitSource` covers track replay, where the drawn route is still partial.
    private var hasFramableLine: Bool {
        appliedRoute.count >= 2
            || appliedFitSource.count >= 2
            || appliedPlanned.count >= 2
            || !appliedTeammates.isEmpty
    }

    /// One-shot street-level frame when the first user fix arrives on a free map.
    /// Returns true when this call owns the camera update for this sync/layout pass.
    @discardableResult
    private func frameFirstUserIfNeeded(on map: MKMapView) -> Bool {
        guard showsUser, userCoordinate != nil, !framedUser else { return false }
        if hasFramableLine {
            // Refit so the region includes the puck; a prior route-only fit can leave it off-screen.
            // Live follow mode must stay on the runner, not zoom out to the whole course.
            framedUser = true
            guard map.bounds.width > 40, map.bounds.height > 40, !holdCamera else { return false }
            if followsUser {
                centerUser(on: map, animated: false, forceDefaultSpan: true)
            } else {
                fit(on: map)
            }
            return true
        }
        guard map.bounds.width > 40, map.bounds.height > 40 else { return false }
        if holdCamera {
            // The wearer already panned or pinched while waiting for GPS.
            framedUser = true
            return false
        }
        centerUser(on: map, animated: false, forceDefaultSpan: true)
        framedUser = true
        return true
    }

    /// Puts the user in the middle of the map band above the live sheet.
    ///
    /// Cover height comes from `obscuredBottomFraction` when the live sheet set it,
    /// otherwise from `bottomInset`. `setRegion` still centers on the full view, so
    /// latitude moves south by half the covered band. Callers that also lift the
    /// legal label with a large `layoutMargins.bottom` must not pass that same
    /// height as `bottomInset` here — that double-shifts the blue dot upward.
    private func centerUser(on map: MKMapView, animated: Bool, forceDefaultSpan: Bool) {
        guard map.bounds.width > 40, map.bounds.height > 40 else { return }
        guard let stored = subjectCoordinate(on: map) else { return }
        let point = displayed(stored)
        let height = map.bounds.height
        let cover: CGFloat
        if obscuredBottomFraction > 0.05, obscuredBottomFraction < 0.85 {
            cover = CGFloat(obscuredBottomFraction) * height
        } else {
            cover = bottomInset
        }
        let inset = min(max(0, cover), height * 0.85)
        let current = map.region.span
        let normal = Double(StartMapChrome.userLocateSpanDegrees)
        let span: MKCoordinateSpan
        if StartMapChrome.shouldResetUserSpan(
            latitudeDelta: current.latitudeDelta,
            longitudeDelta: current.longitudeDelta,
            forceDefault: forceDefaultSpan
        ) {
            span = MKCoordinateSpan(latitudeDelta: normal, longitudeDelta: normal)
        } else {
            span = current
        }
        var center = point
        center.latitude -= span.latitudeDelta * Double(inset / (2 * height))
        let region = MKCoordinateRegion(center: center, span: span)
        lastCentered = stored
        lastCenteredInset = cover
        lastFittedUser = nil
        didFit = true
        if regionClose(map.region, to: region) { return }
        adjustingCamera = true
        if map.userTrackingMode != .none {
            map.setUserTrackingMode(.none, animated: false)
        }
        map.setRegion(region, animated: animated)
        releaseCameraAdjust()
    }

    private func subjectCoordinate(on map: MKMapView) -> CLLocationCoordinate2D? {
        if let userCoordinate { return userCoordinate }
        if showsUser, let location = map.userLocation.location, location.horizontalAccuracy >= 0 {
            return location.coordinate
        }
        return nil
    }

    private func userMoved() -> Bool {
        guard let userCoordinate else { return false }
        guard let lastCentered else { return true }
        let latitude = userCoordinate.latitude - lastCentered.latitude
        let longitude = userCoordinate.longitude - lastCentered.longitude
        return latitude * latitude + longitude * longitude > 0.0000000004
    }

    private func insetMoved() -> Bool {
        let height = lastSize.height > 1 ? lastSize.height : 0
        let cover: CGFloat
        if obscuredBottomFraction > 0.05, obscuredBottomFraction < 0.85, height > 1 {
            cover = CGFloat(obscuredBottomFraction) * height
        } else {
            cover = bottomInset
        }
        return abs(cover - lastCenteredInset) > 0.5
    }

    private func releaseCameraAdjust() {
        DispatchQueue.main.async { [weak self] in
            self?.adjustingCamera = false
        }
    }

    private func camera(on map: MKMapView) -> MKCoordinateRegion? {
        let fitRoute = appliedFitSource.count >= 2 ? appliedFitSource : appliedRoute
        var coordinates = TrackDatum.displayed(fitRoute, mode: mode).map(\.coordinate)
        coordinates += TrackDatum.displayed(appliedPlanned, mode: mode).map(\.coordinate)
        coordinates += appliedTeammates.map { displayed($0.coordinate) }
        coordinates += checkpointAnnotations.map(\.coordinate)
        if showsUser, let userCoordinate, !coordinates.isEmpty {
            coordinates.append(displayed(userCoordinate))
        }
        // Workout detail (title chrome + summary card): tighter than route-detail
        // 1.2×, plus a downward bias so the track sits nearer the card.
        if obscuredTopFraction > 0.02 {
            guard let content = RouteBandFit.contentSpan(
                latitudes: coordinates.map(\.latitude),
                longitudes: coordinates.map(\.longitude),
                padding: RouteBandFit.detailContentSpanScale
            ) else { return nil }
            let span = RouteBandFit.visibleRegion(
                content: content,
                viewWidth: Double(map.bounds.size.width),
                viewHeight: Double(map.bounds.size.height),
                topFraction: obscuredTopFraction,
                bottomFraction: obscuredBottomFraction,
                verticalBias: RouteBandFit.detailContentVerticalBias
            )
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: span.centerLatitude,
                    longitude: span.centerLongitude
                ),
                span: MKCoordinateSpan(
                    latitudeDelta: span.latitudeDelta,
                    longitudeDelta: span.longitudeDelta
                )
            )
        }
        guard let region = GeoFit.region(coordinates) else { return nil }
        let fraction = obscuredBottomFraction
        guard fraction > 0.05, fraction < 0.85 else { return region }
        let visible = 1 - fraction
        guard visible > 0.1 else { return region }
        var shifted = region
        shifted.span.latitudeDelta = region.span.latitudeDelta / visible
        shifted.center.latitude = region.center.latitude - shifted.span.latitudeDelta * fraction / 2
        return shifted
    }

    private func regionClose(_ region: MKCoordinateRegion, to camera: MKCoordinateRegion) -> Bool {
        let latitude = max(camera.span.latitudeDelta, 0.0000001)
        let longitude = max(camera.span.longitudeDelta, 0.0000001)
        return abs(region.center.latitude - camera.center.latitude) < 0.000001
            && abs(region.center.longitude - camera.center.longitude) < 0.000001
            && abs(region.span.latitudeDelta - camera.span.latitudeDelta) / latitude < 0.02
            && abs(region.span.longitudeDelta - camera.span.longitudeDelta) / longitude < 0.02
    }
}

enum TrackAnnotationViews {
    static func view(
        for annotation: MKAnnotation,
        on map: MKMapView,
        kilometerStyle: TrackKilometerStyle = .workout
    ) -> MKAnnotationView? {
        if let mark = annotation as? LiveUserAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: LiveUserMarkerAnnotationView.reuseID) as? LiveUserMarkerAnnotationView
                ?? LiveUserMarkerAnnotationView(annotation: mark, reuseIdentifier: LiveUserMarkerAnnotationView.reuseID)
            view.annotation = mark
            view.apply(
                name: mark.userName,
                image: mark.avatar,
                courseDegrees: mark.courseDegrees,
                accuracyMeters: mark.accuracyMeters
            )
            return view
        }
        if let mark = annotation as? StartLocationAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: StartLocationAnnotationView.reuseID) as? StartLocationAnnotationView
                ?? StartLocationAnnotationView(annotation: mark, reuseIdentifier: StartLocationAnnotationView.reuseID)
            view.annotation = mark
            view.apply(headingDegrees: mark.headingDegrees, accuracyMeters: mark.accuracyMeters)
            return view
        }
        if let mark = annotation as? EndpointAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: EndpointMarkerView.reuseID) as? EndpointMarkerView
                ?? EndpointMarkerView(annotation: mark, reuseIdentifier: EndpointMarkerView.reuseID)
            view.annotation = mark
            view.apply(square: mark.square)
            return view
        }
        if let mark = annotation as? CheckpointAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: CheckpointMarkerView.reuseID) as? CheckpointMarkerView
                ?? CheckpointMarkerView(annotation: mark, reuseIdentifier: CheckpointMarkerView.reuseID)
            view.annotation = mark
            view.apply(name: mark.title ?? "")
            return view
        }
        if let mark = annotation as? TeammateAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: TeammateMarkerView.reuseID) as? TeammateMarkerView
                ?? TeammateMarkerView(annotation: mark, reuseIdentifier: TeammateMarkerView.reuseID)
            view.annotation = mark
            view.apply(label: mark.title ?? "")
            return view
        }
        if let mark = annotation as? TrackKilometerAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: TrackKilometerMarkerView.reuseID) as? TrackKilometerMarkerView
                ?? TrackKilometerMarkerView(annotation: mark, reuseIdentifier: TrackKilometerMarkerView.reuseID)
            view.annotation = mark
            view.apply(kilometer: mark.marker.kilometer, style: kilometerStyle)
            return view
        }
        if let mark = annotation as? VertexAnnotation {
            let view = map.dequeueReusableAnnotationView(withIdentifier: VertexMarkerView.reuseID) as? VertexMarkerView
                ?? VertexMarkerView(annotation: mark, reuseIdentifier: VertexMarkerView.reuseID)
            view.annotation = mark
            view.apply(label: mark.label)
            return view
        }
        return nil
    }
}

final class LiveUserAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    var courseDegrees: Double?
    var accuracyMeters: Double?
    var userName: String
    var avatar: UIImage?

    init(
        coordinate: CLLocationCoordinate2D,
        courseDegrees: Double?,
        accuracyMeters: Double?,
        userName: String,
        avatar: UIImage?
    ) {
        self.coordinate = coordinate
        self.courseDegrees = courseDegrees
        self.accuracyMeters = accuracyMeters
        self.userName = userName
        self.avatar = avatar
        super.init()
    }
}

final class StartLocationAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    var headingDegrees: Double?
    var accuracyMeters: Double?

    init(coordinate: CLLocationCoordinate2D, headingDegrees: Double?, accuracyMeters: Double?) {
        self.coordinate = coordinate
        self.headingDegrees = headingDegrees
        self.accuracyMeters = accuracyMeters
        super.init()
    }
}

/// Create-route location puck: breathing blue disc + three-arc heading fan.
/// Fan spans 60°; color follows GPS accuracy (green / yellow / red) with no breathe.
final class StartLocationAnnotationView: MKAnnotationView {
    static let reuseID = "start-location"

    private let fan = CAShapeLayer()
    private let halo = UIView()
    private let disc = UIView()
    private let side: CGFloat = 56
    private let discSide: CGFloat = 16
    private var appliedHeading: Double?
    private var appliedAccuracy: Double?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .max
        clipsToBounds = false

        fan.fillColor = nil
        fan.lineCap = .round
        fan.lineJoin = .round
        fan.lineWidth = 2.4
        fan.opacity = 0.92
        fan.strokeColor = LocationSignalPaint.color(accuracyMeters: nil).cgColor
        layer.addSublayer(fan)

        halo.backgroundColor = UIColor(red: 30 / 255, green: 136 / 255, blue: 254 / 255, alpha: 0.28)
        halo.layer.cornerRadius = discSide
        addSubview(halo)

        disc.backgroundColor = UIColor(red: 30 / 255, green: 136 / 255, blue: 254 / 255, alpha: 1)
        disc.layer.cornerRadius = discSide / 2
        disc.layer.borderColor = UIColor.white.cgColor
        disc.layer.borderWidth = 2
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = 0.22
        disc.layer.shadowRadius = 2
        disc.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(disc)

        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        centerOffset = .zero
        layoutPieces()
        rebuildFanPath()
        startBreathingIfNeeded()
        accessibilityLabel = "当前位置"
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        appliedHeading = nil
        appliedAccuracy = nil
    }

    func apply(headingDegrees: Double?, accuracyMeters: Double?) {
        let headingChanged = !valuesNearlyEqual(appliedHeading, headingDegrees)
        let accuracyChanged = !valuesNearlyEqual(appliedAccuracy, accuracyMeters)
        appliedHeading = headingDegrees
        appliedAccuracy = accuracyMeters
        if headingChanged {
            let degrees = headingDegrees ?? 0
            // Match live puck: tip / fan points up at 0°, then rotates with course.
            let radians = CGFloat(degrees * .pi / 180)
            fan.setAffineTransform(CGAffineTransform(rotationAngle: radians))
        }
        if accuracyChanged {
            fan.strokeColor = LocationSignalPaint.color(accuracyMeters: accuracyMeters).cgColor
        }
        startBreathingIfNeeded()
    }

    private func layoutPieces() {
        let origin = (side - discSide) / 2
        disc.frame = CGRect(x: origin, y: origin, width: discSide, height: discSide)
        let haloSide = discSide * 2
        halo.frame = CGRect(
            x: (side - haloSide) / 2,
            y: (side - haloSide) / 2,
            width: haloSide,
            height: haloSide
        )
        halo.layer.cornerRadius = haloSide / 2
        fan.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        fan.position = CGPoint(x: side / 2, y: side / 2)
    }

    /// Three arcs open toward the top (device heading). Outermost spans 60°.
    private func rebuildFanPath() {
        let center = CGPoint(x: side / 2, y: side / 2)
        // UIKit angles: 0 = right, clockwise positive for bezier? UIBezierPath uses
        // radians from positive x, clockwise when `clockwise: true`.
        // Point the fan upward (north): center the sweeps on -π/2.
        let mid = -CGFloat.pi / 2
        let arcs = LocationSignalFanGeometry.arcs(radii: (12, 17, 22))
        let path = UIBezierPath()
        for arc in arcs {
            path.move(to: point(center: center, radius: arc.radius, angle: mid - arc.halfSweep))
            path.addArc(
                withCenter: center,
                radius: arc.radius,
                startAngle: mid - arc.halfSweep,
                endAngle: mid + arc.halfSweep,
                clockwise: true
            )
        }
        fan.path = path.cgPath
    }

    private func point(center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private func startBreathingIfNeeded() {
        let reduce = UIAccessibility.isReduceMotionEnabled
        disc.layer.removeAnimation(forKey: "breathe-scale")
        halo.layer.removeAnimation(forKey: "breathe-halo")
        halo.layer.removeAnimation(forKey: "breathe-halo-opacity")
        fan.removeAnimation(forKey: "breathe-opacity")
        fan.opacity = 0.92
        guard !reduce else {
            disc.transform = .identity
            halo.alpha = 0.35
            return
        }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 1.18
        scale.duration = 1.35
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        disc.layer.add(scale, forKey: "breathe-scale")

        let haloScale = CABasicAnimation(keyPath: "transform.scale")
        haloScale.fromValue = 1
        haloScale.toValue = 1.35
        haloScale.duration = 1.35
        haloScale.autoreverses = true
        haloScale.repeatCount = .infinity
        haloScale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let haloAlpha = CABasicAnimation(keyPath: "opacity")
        haloAlpha.fromValue = 0.38
        haloAlpha.toValue = 0.12
        haloAlpha.duration = 1.35
        haloAlpha.autoreverses = true
        haloAlpha.repeatCount = .infinity
        haloAlpha.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        halo.layer.add(haloScale, forKey: "breathe-halo")
        halo.layer.add(haloAlpha, forKey: "breathe-halo-opacity")
    }

    private func valuesNearlyEqual(_ left: Double?, _ right: Double?) -> Bool {
        switch (left, right) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return abs(l - r) < 0.05
        default:
            return false
        }
    }
}

/// Green ≤ 20 m, yellow ≤ 50 m, red beyond or unknown. Shared by start and live pucks.
enum LocationSignalPaint {
    static func color(accuracyMeters: Double?) -> UIColor {
        guard let accuracyMeters, accuracyMeters >= 0 else {
            return UIColor(red: 255 / 255, green: 59 / 255, blue: 48 / 255, alpha: 1) // danger
        }
        if accuracyMeters <= 20 {
            return UIColor(red: 52 / 255, green: 199 / 255, blue: 89 / 255, alpha: 1) // success
        }
        if accuracyMeters <= 50 {
            return UIColor(red: 255 / 255, green: 149 / 255, blue: 0 / 255, alpha: 1) // warning
        }
        return UIColor(red: 255 / 255, green: 59 / 255, blue: 48 / 255, alpha: 1)
    }
}

/// Avatar disc with a GPS signal fan. The geographic point sits at the disc center.
/// Training start and live workout share this puck so the location mark stays consistent.
final class LiveUserMarkerAnnotationView: MKAnnotationView {
    static let reuseID = "live-user"

    private let fan = CAShapeLayer()
    private let disc = UIImageView()
    private let initial = UILabel()
    private let diameter: CGFloat = 40
    /// Disc plus outer arc (discRadius+18) and stroke clearance.
    private let side: CGFloat = 84
    private var appliedCourse: Double?
    private var appliedAccuracy: Double?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .max
        clipsToBounds = false

        fan.fillColor = nil
        fan.lineCap = .round
        fan.lineJoin = .round
        fan.lineWidth = 2.8
        fan.opacity = 0.92
        fan.strokeColor = LocationSignalPaint.color(accuracyMeters: nil).cgColor
        layer.addSublayer(fan)

        disc.contentMode = .scaleAspectFill
        disc.clipsToBounds = true
        disc.layer.borderColor = UIColor.white.cgColor
        disc.layer.borderWidth = 2.5
        // Shadow path is the disc only so the signal fan does not cast a shadow.
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        initial.font = .systemFont(ofSize: 16, weight: .bold)
        initial.textColor = .white
        initial.textAlignment = .center
        initial.backgroundColor = UIColor(red: 2 / 255, green: 132 / 255, blue: 199 / 255, alpha: 1)
        addSubview(disc)
        addSubview(initial)

        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        centerOffset = .zero
        layoutPieces()
        rebuildFanPath()
        accessibilityLabel = "当前位置"
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        appliedCourse = nil
        appliedAccuracy = nil
    }

    func apply(name: String, image: UIImage?, courseDegrees: Double?, accuracyMeters: Double?) {
        layoutPieces()
        if let image {
            disc.image = image
            disc.isHidden = false
            initial.isHidden = true
        } else {
            disc.image = nil
            disc.isHidden = true
            initial.isHidden = false
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            initial.text = trimmed.first.map(String.init) ?? "我"
        }

        let courseChanged = !valuesNearlyEqual(appliedCourse, courseDegrees)
        let accuracyChanged = !valuesNearlyEqual(appliedAccuracy, accuracyMeters)
        appliedCourse = courseDegrees
        appliedAccuracy = accuracyMeters
        // Track replay omits accuracy so the GPS fan stays off; live workout always passes one.
        fan.isHidden = accuracyMeters == nil
        if courseChanged {
            let radians = CGFloat((courseDegrees ?? 0) * .pi / 180)
            fan.setAffineTransform(CGAffineTransform(rotationAngle: radians))
        }
        if accuracyChanged, accuracyMeters != nil {
            fan.strokeColor = LocationSignalPaint.color(accuracyMeters: accuracyMeters).cgColor
        }
        accessibilityLabel = "当前位置"
        isAccessibilityElement = true
    }

    private func layoutPieces() {
        let origin = (side - diameter) / 2
        disc.frame = CGRect(x: origin, y: origin, width: diameter, height: diameter)
        disc.layer.cornerRadius = diameter / 2
        initial.frame = disc.frame
        initial.layer.cornerRadius = diameter / 2
        initial.clipsToBounds = true
        fan.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        fan.position = CGPoint(x: side / 2, y: side / 2)
        layer.shadowPath = UIBezierPath(ovalIn: disc.frame).cgPath
    }

    /// Same 60° three-arc fan as the create-route puck, just outside the avatar disc.
    private func rebuildFanPath() {
        let center = CGPoint(x: side / 2, y: side / 2)
        let discRadius = diameter / 2
        let mid = -CGFloat.pi / 2
        // Create-route puck: disc r=8 with arcs at 12 / 17 / 22. Scale clearances with the larger avatar disc.
        let arcs = LocationSignalFanGeometry.arcs(
            radii: (discRadius + 5, discRadius + 11, discRadius + 18)
        )
        let path = UIBezierPath()
        for arc in arcs {
            path.move(to: point(center: center, radius: arc.radius, angle: mid - arc.halfSweep))
            path.addArc(
                withCenter: center,
                radius: arc.radius,
                startAngle: mid - arc.halfSweep,
                endAngle: mid + arc.halfSweep,
                clockwise: true
            )
        }
        fan.path = path.cgPath
        fan.lineWidth = 2.4
    }

    private func point(center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private func valuesNearlyEqual(_ left: Double?, _ right: Double?) -> Bool {
        switch (left, right) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return abs(l - r) < 0.05
        default:
            return false
        }
    }
}

final class EndpointAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let square: Bool

    init(coordinate: CLLocationCoordinate2D, square: Bool) {
        self.coordinate = coordinate
        self.square = square
        super.init()
    }
}

final class EndpointMarkerView: MKAnnotationView {
    static let reuseID = "track-endpoint"

    private let mark = UIView()
    private let glyph = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        mark.backgroundColor = TrackPaint.primary
        mark.layer.borderColor = UIColor.white.cgColor
        mark.layer.borderWidth = 2
        mark.isUserInteractionEnabled = false
        glyph.font = .systemFont(ofSize: 11, weight: .bold)
        glyph.textColor = .white
        glyph.textAlignment = .center
        glyph.isUserInteractionEnabled = false
        mark.addSubview(glyph)
        addSubview(mark)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .max
    }

    required init?(coder: NSCoder) {
        nil
    }

    func apply(square: Bool) {
        let side: CGFloat = 22
        mark.frame = CGRect(x: 0, y: 0, width: side, height: side)
        mark.layer.cornerRadius = square ? 5 : side / 2
        glyph.text = square ? "终" : "起"
        glyph.frame = mark.bounds
        bounds = mark.bounds
        centerOffset = .zero
        accessibilityLabel = square ? "终点" : "起点"
        isAccessibilityElement = true
    }
}

final class TeammateAnnotation: NSObject, MKAnnotation {
    let title: String?
    let coordinate: CLLocationCoordinate2D

    init(label: String, coordinate: CLLocationCoordinate2D) {
        title = label
        self.coordinate = coordinate
        super.init()
    }
}

final class TeammateMarkerView: MKAnnotationView {
    static let reuseID = "track-teammate"

    private let nameLabel = UILabel()
    private let dot = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        nameLabel.font = .systemFont(ofSize: 10, weight: .bold)
        nameLabel.textColor = UIColor(red: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 1)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        dot.backgroundColor = UIColor(red: 2 / 255, green: 132 / 255, blue: 199 / 255, alpha: 1)
        dot.layer.borderColor = UIColor.white.cgColor
        dot.layer.borderWidth = 2
        addSubview(nameLabel)
        addSubview(dot)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
    }

    required init?(coder: NSCoder) {
        nil
    }

    func apply(label: String) {
        nameLabel.text = label
        let text = nameLabel.sizeThatFits(CGSize(width: 168, height: 28))
        let width = max(10, ceil(text.width))
        let height = max(12, ceil(text.height))
        nameLabel.frame = CGRect(x: 0, y: 0, width: width, height: height)
        dot.frame = CGRect(x: (width - 10) / 2, y: height + 2, width: 10, height: 10)
        dot.layer.cornerRadius = 5
        bounds = CGRect(x: 0, y: 0, width: width, height: height + 12)
        centerOffset = CGPoint(x: 0, y: -bounds.midY)
        accessibilityLabel = label
        isAccessibilityElement = true
    }
}

final class TrackKilometerAnnotation: NSObject, MKAnnotation {
    let marker: KilometerMarker
    let coordinate: CLLocationCoordinate2D

    init(marker: KilometerMarker, coordinate: CLLocationCoordinate2D) {
        self.marker = marker
        self.coordinate = coordinate
        super.init()
    }
}

/// Kilometer disc. `.workout` is a black badge on the point; `.route` matches
/// `KilometerMarkerView` on the route-detail map (white, primary border, lifted).
final class TrackKilometerMarkerView: MKAnnotationView {
    static let reuseID = "track-kilometer"

    private let badge = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        badge.font = .systemFont(ofSize: 12, weight: .bold)
        badge.textAlignment = .center
        badge.clipsToBounds = true
        badge.isUserInteractionEnabled = false
        addSubview(badge)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 1.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.masksToBounds = false
        canShowCallout = false
        isEnabled = false
        isUserInteractionEnabled = false
        collisionMode = .none
        displayPriority = .required
        backgroundColor = .clear
        // Below the user dot and teammates, which arrive at the same point.
        zPriority = .min
    }

    required init?(coder: NSCoder) {
        nil
    }

    func apply(kilometer: Int, style: TrackKilometerStyle) {
        let side = CGFloat(RouteKilometerLabels.discSide(for: kilometer))
        badge.text = String(kilometer)
        badge.frame = CGRect(x: 0, y: 0, width: side, height: side)
        badge.layer.cornerRadius = side / 2
        switch style {
        case .workout:
            badge.textColor = .white
            badge.backgroundColor = .black
            badge.layer.borderWidth = 0
            centerOffset = .zero
            zPriority = .min
        case .route:
            badge.textColor = UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
            badge.backgroundColor = .white
            badge.layer.borderColor = UIColor(red: 0x1E / 255, green: 0x88 / 255, blue: 0xFE / 255, alpha: 1).cgColor
            badge.layer.borderWidth = 1.5
            // Disc sits above the coordinate, same lift as the route-detail map.
            centerOffset = CGPoint(x: 0, y: -CGFloat(RouteKilometerLabels.discLift(for: kilometer)))
            zPriority = .defaultUnselected
        }
        bounds = badge.bounds
        isAccessibilityElement = true
        accessibilityLabel = "第 \(kilometer) 公里"
    }
}

final class VertexAnnotation: NSObject, MKAnnotation {
    let index: Int
    let label: String
    let coordinate: CLLocationCoordinate2D

    init(index: Int, label: String, coordinate: CLLocationCoordinate2D) {
        self.index = index
        self.label = label
        self.coordinate = coordinate
        super.init()
    }
}

final class VertexMarkerView: MKAnnotationView {
    static let reuseID = "track-vertex"

    private let badge = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        badge.font = .systemFont(ofSize: 10, weight: .bold)
        badge.textColor = UIColor(red: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 1)
        badge.textAlignment = .center
        badge.backgroundColor = UIColor(red: 125 / 255, green: 211 / 255, blue: 252 / 255, alpha: 1)
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 2
        badge.clipsToBounds = true
        addSubview(badge)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .max
    }

    required init?(coder: NSCoder) {
        nil
    }

    func apply(label: String) {
        badge.text = label
        badge.frame = CGRect(x: 0, y: 0, width: 22, height: 22)
        badge.layer.cornerRadius = 11
        bounds = badge.bounds
        centerOffset = .zero
        isAccessibilityElement = true
        accessibilityLabel = label
    }
}
