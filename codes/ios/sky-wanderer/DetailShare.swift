import Photos
import PhotosUI
import SwiftUI
import UIKit

enum DetailShareKind: CaseIterable, Identifiable {
    /// Map plus the first-screen summary card.
    case screen
    /// Map, summary, and every section below the fold.
    case full
    /// User photo with selected workout metrics burned in.
    case custom

    var id: Self { self }

    var title: String {
        switch self {
        case .screen: return "首屏"
        case .full: return "全图"
        case .custom: return "自定义"
        }
    }

    var accessibilityHint: String {
        switch self {
        case .screen: return "地图和这次的主要数据，轨迹含起终点和公里点"
        case .full: return "地图、主要数据，以及下面的分段和图表"
        case .custom: return "自选照片，预览后再叠这次能展示的数据"
        }
    }
}

enum DetailCustomShareColor: String, CaseIterable, Identifiable {
    case white
    case black
    case primary
    case yellow

    var id: Self { self }

    var title: String {
        switch self {
        case .white: return "白"
        case .black: return "黑"
        case .primary: return "蓝"
        case .yellow: return "黄"
        }
    }

    var swatch: Color {
        switch self {
        case .white: return .white
        case .black: return SkyTheme.Color.ink
        case .primary: return SkyTheme.Color.primary
        case .yellow: return Color(red: 1, green: 0.84, blue: 0.04)
        }
    }
}

enum DetailPhotoSaveResult {
    case saved
    case denied
    case failed
}

enum DetailPhotoLibrary {
    static func save(_ image: UIImage) async -> DetailPhotoSaveResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, _ in
                continuation.resume(returning: success ? .saved : .failed)
            }
        }
    }
}

/// Share export is offscreen. `.thinMaterial` blurs an empty buffer there and
/// comes back black, so the full-page snapshot uses the solid wash instead.
private struct DetailShareSnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var detailShareSnapshot: Bool {
        get { self[DetailShareSnapshotKey.self] }
        set { self[DetailShareSnapshotKey.self] = newValue }
    }
}

/// Builds a share image without the map overlay buttons.
/// The map is the same `MKMapView` and `TrackOverlay` as the screen, drawn offscreen.
/// The summary and charts are the SwiftUI views the page shows.
enum DetailShareImage {
    /// Fallback width : height when a custom photo has no usable size.
    static let customAspect: CGFloat = DetailCustomShareCanvas.fallbackAspect
    static let customCanvasWidth: CGFloat = DetailCustomShareCanvas.exportWidth

    private static let canvasColor = UIColor(red: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)

    @MainActor
    static func mapImage(
        route: [GeoPoint],
        size: CGSize,
        overlap: CGFloat = SkyTheme.Radius.sheet
    ) async -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        // Match the on-screen detail: no usable track → empty-track art, not a blank map.
        if route.count < 2 {
            return emptyTrackImage(size: size)
        }
        if let first = await TrackMapImage.render(route: route, size: size, overlap: overlap) {
            return first
        }
        // Second pass: tiles sometimes miss the first paint window (solid black).
        try? await Task.sleep(nanoseconds: 400_000_000)
        return await TrackMapImage.render(route: route, size: size, overlap: overlap)
    }

    /// Aspect-fills `DetailEmptyTrack` into the share map frame.
    @MainActor
    private static func emptyTrackImage(size: CGSize) -> UIImage? {
        guard let source = UIImage(named: "DetailEmptyTrack"), source.size.width > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = currentScale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            let fitted = aspectFillRect(for: source.size, in: size)
            source.draw(in: fitted)
        }
    }

    /// Frame of the SwiftUI content. Without `backdrop` the frame stays transparent,
    /// so the map shows through the summary’s rounded top corners when `assemble`
    /// overlaps them. Charts pass the page canvas color.
    ///
    /// A full-page chart stack is taller than the renderer can paint in one
    /// buffer, and taller than the screen, so a single pass comes back black.
    /// The scale stays inside `DetailShareBitmap.maxPixelLength`. When that
    /// plate still has an unpainted black band, the stack is snapshotted in
    /// screen-height strips.
    @MainActor
    static func render<Content: View>(
        _ content: Content,
        width: CGFloat,
        backdrop: UIColor? = nil
    ) async -> UIImage? {
        guard width > 1 else { return nil }
        let measuring = prepared(content, width: width)
        let painted = measuring.background {
            if let backdrop {
                Color(uiColor: backdrop)
            }
        }
        let screenScale = currentScale
        guard let measured = measure(measuring, width: width) else {
            // sizeThatFits can come back empty offscreen. A short plate still
            // exports through the single renderer pass.
            return singlePass(painted, width: width, scale: screenScale, backdrop: backdrop)
        }
        let bitmapScale = DetailShareBitmap.renderScale(
            pointSize: max(width, measured),
            screenScale: screenScale
        )
        // Summary and the first-screen plate fit on screen at 3×. Keep that path:
        // an explicit height from `sizeThatFits` can clip the avatar lift.
        let onScreen = DetailShareBitmap.maxSlicePoints(
            screenHeight: currentScreenHeight,
            pixelScale: screenScale
        )
        let tall = measured > onScreen || measured * screenScale > DetailShareBitmap.maxPixelLength
        if !tall, let image = singlePass(painted, width: width, scale: screenScale, backdrop: backdrop) {
            return image
        }
        let framed = painted
            .frame(width: width, height: measured, alignment: .topLeading)
        if tall,
           let image = renderWithImageRenderer(
               framed,
               width: width,
               height: measured,
               scale: bitmapScale,
               opaque: backdrop != nil
           ),
           image.size.height + 2 >= measured,
           accept(image, lightBackdrop: backdrop != nil) {
            return image
        }
        return await renderTiled(
            framed,
            width: width,
            height: measured,
            scale: bitmapScale,
            backdrop: backdrop
        )
    }

    @MainActor
    private static func singlePass<Content: View>(
        _ content: Content,
        width: CGFloat,
        scale: CGFloat,
        backdrop: UIColor?
    ) -> UIImage? {
        guard let image = renderWithImageRenderer(
            content,
            width: width,
            height: nil,
            scale: scale,
            opaque: backdrop != nil
        ), accept(image, lightBackdrop: backdrop != nil) else { return nil }
        return image
    }

    static func assemble(map: UIImage, summary: UIImage, charts: UIImage?, overlap: CGFloat) -> UIImage {
        let width = max(map.size.width, summary.size.width, charts?.size.width ?? 0)
        // Bound to image sizes only — a 45% cap would drop the sheet-radius tuck
        // on short plates once weather chrome is included in the overlap.
        let overlapUsed = DetailShareLayout.clampedAssembleOverlap(
            requested: overlap,
            mapHeight: map.size.height,
            summaryHeight: summary.size.height
        )
        let chartsHeight = charts?.size.height ?? 0
        let height = map.size.height - overlapUsed + summary.size.height + chartsHeight
        let preferredScale = max(map.scale, summary.scale, charts?.scale ?? 0, 1)
        // Keep the phone's scale. The old 8192px cap turned a normal full page
        // into a 1× bitmap, which is the soft photo in the library.
        let scale = DetailShareBitmap.renderScale(
            pointSize: max(width, height),
            screenScale: preferredScale
        )
        return plate(size: CGSize(width: width, height: height), scale: scale, opaque: true) {
            canvasColor.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()
            map.draw(in: CGRect(x: 0, y: 0, width: width, height: map.size.height))
            let summaryY = map.size.height - overlapUsed
            summary.draw(in: CGRect(x: 0, y: summaryY, width: width, height: summary.size.height))
            if let charts {
                charts.draw(in: CGRect(x: 0, y: summaryY + summary.size.height, width: width, height: charts.size.height))
            }
        }
    }

    /// One metric burned onto the custom photo. Center is a fraction of the canvas.
    struct CustomMetricStamp {
        var value: String
        var unit: String
        var normalizedCenter: CGPoint
    }

    /// Map or bare track pasted onto the custom photo.
    struct CustomStickerStamp {
        var image: UIImage
        var normalizedCenter: CGPoint
        var pointSize: CGSize
    }

    /// Full photo with each selected metric, and optional map / track, at its own center.
    @MainActor
    static func assembleCustom(
        photo: UIImage,
        metrics: [CustomMetricStamp],
        color: Color,
        stickers: [CustomStickerStamp] = []
    ) -> UIImage? {
        let upright = uprightPhoto(photo)
        let canvas = DetailCustomShareCanvas.size(
            photoWidth: upright.size.width,
            photoHeight: upright.size.height,
            width: customCanvasWidth
        )
        let size = CGSize(width: canvas.width, height: canvas.height)
        let scale = DetailShareBitmap.renderScale(
            pointSize: max(size.width, size.height),
            screenScale: currentScale
        )
        var overlays: [(image: UIImage, center: CGPoint)] = []
        for metric in metrics {
            let overlayRenderer = ImageRenderer(
                content: DetailCustomShareMetricChip(
                    value: metric.value,
                    unit: metric.unit,
                    color: color
                )
                .fixedSize()
                .environment(\.colorScheme, .light)
            )
            overlayRenderer.scale = scale
            overlayRenderer.isOpaque = false
            guard let overlay = overlayRenderer.uiImage, overlay.size.width > 1 else { return nil }
            overlays.append((overlay, metric.normalizedCenter))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let overlayScale = DetailCustomShareCanvas.overlayScale(canvasWidth: size.width)
        return renderer.image { _ in
            let bounds = CGRect(origin: .zero, size: size)
            UIColor.black.setFill()
            UIBezierPath(rect: bounds).fill()
            let fitted = aspectFitRect(for: upright.size, in: bounds.size)
            upright.draw(in: fitted)
            for sticker in stickers {
                let origin = customOverlayOrigin(
                    center: CGPoint(
                        x: sticker.normalizedCenter.x * size.width,
                        y: sticker.normalizedCenter.y * size.height
                    ),
                    overlaySize: sticker.pointSize,
                    canvas: size
                )
                sticker.image.draw(in: CGRect(origin: origin, size: sticker.pointSize))
            }
            for item in overlays {
                let drawn = CGSize(
                    width: item.image.size.width * overlayScale,
                    height: item.image.size.height * overlayScale
                )
                let origin = customOverlayOrigin(
                    center: CGPoint(x: item.center.x * size.width, y: item.center.y * size.height),
                    overlaySize: drawn,
                    canvas: size
                )
                item.image.draw(in: CGRect(origin: origin, size: drawn))
            }
        }
    }

    /// Map plate for the custom photo. Same basemap and track as the detail share.
    @MainActor
    static func customMapImage(route: [GeoPoint], side: CGFloat) async -> UIImage? {
        await mapImage(route: route, size: CGSize(width: side, height: side), overlap: 0)
    }

    /// Bare track on a transparent plate, using the share ink color.
    /// `canvasWidth` scales padding and stroke with the export plate.
    @MainActor
    static func customTrackImage(
        route: [GeoPoint],
        side: CGFloat,
        canvasWidth: CGFloat,
        color: UIColor
    ) -> UIImage? {
        guard route.count >= 2, side > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = currentScale
        format.opaque = false
        let size = CGSize(width: side, height: side)
        let inset = DetailCustomShareSticker.scaledTrackInset(canvasWidth: canvasWidth)
        let spots = DetailCustomShareTrackPath.projected(
            latitudes: route.map(\.latitude),
            longitudes: route.map(\.longitude),
            width: side,
            height: side,
            inset: inset
        )
        guard spots.count >= 2 else { return nil }
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: spots[0].x, y: spots[0].y))
            for spot in spots.dropFirst() {
                path.addLine(to: CGPoint(x: spot.x, y: spot.y))
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = DetailCustomShareSticker.scaledTrackLineWidth(canvasWidth: canvasWidth)
            color.setStroke()
            path.stroke()
        }
    }

    /// Top-left of the chip when its center is `center`, kept fully inside the canvas.
    /// The editor preview and the saved image both use this, so placement matches.
    static func customOverlayOrigin(center: CGPoint, overlaySize: CGSize, canvas: CGSize) -> CGPoint {
        let origin = DetailCustomShareCanvas.overlayOrigin(
            center: DetailCustomSharePoint(x: center.x, y: center.y),
            overlay: DetailCustomShareSize(width: overlaySize.width, height: overlaySize.height),
            canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
        )
        return CGPoint(x: origin.x, y: origin.y)
    }

    /// Draw the photo with orientation applied so size and pixels agree.
    static func uprightPhoto(_ photo: UIImage) -> UIImage {
        guard photo.size.width > 1, photo.size.height > 1 else { return photo }
        if photo.imageOrientation == .up { return photo }
        let format = UIGraphicsImageRendererFormat()
        format.scale = photo.scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: photo.size, format: format).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: photo.size))
        }
    }

    private static func isPaintedFrame(_ image: UIImage) -> Bool {
        guard let flat = flattened(image, over: canvasColor),
              let stats = RecordListThumbnailQuality.lumaStats(flat)
        else { return false }
        return RecordListThumbnailQuality.isUsable(
            meanLuma: stats.meanLuma,
            darkPixelFraction: stats.darkPixelFraction,
            lumaSpread: stats.lumaSpread
        )
    }

    /// Summary plates are dark on purpose. Chart plates are light, so a tall
    /// near-black run is an unpainted plot, not content.
    private static func accept(_ image: UIImage, lightBackdrop: Bool) -> Bool {
        guard isPaintedFrame(image) else { return false }
        guard lightBackdrop else { return true }
        return !containsUnpaintedBlack(image)
    }

    private static func containsUnpaintedBlack(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return true }
        let pixelWidth = cgImage.width
        let pixelHeight = cgImage.height
        guard pixelWidth > 1, pixelHeight > 1, pixelWidth <= 16384, pixelHeight <= 16384 else { return true }
        let sampleWidth = min(48, pixelWidth)
        let bytesPerPixel = 4
        var bytes = [UInt8](repeating: 0, count: sampleWidth * pixelHeight * bytesPerPixel)
        guard let context = CGContext(
            data: &bytes,
            width: sampleWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: sampleWidth * bytesPerPixel,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return true }
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleWidth, height: pixelHeight))
        let scale = image.scale > 0 ? image.scale : 1
        let minBandRows = max(1, Int((28 * scale).rounded(.up)))
        return RecordListThumbnailQuality.containsSolidBlackBand(
            bytes: bytes,
            bytesPerPixel: bytesPerPixel,
            width: sampleWidth,
            height: pixelHeight,
            minBandRows: minBandRows
        )
    }

    @MainActor
    private static func prepared<Content: View>(_ content: Content, width: CGFloat) -> some View {
        content
            .frame(width: width, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, .light)
            // Lock type size so weather / metrics match `DetailShareLayout` reserves.
            .environment(\.sizeCategory, .large)
            .environment(\.detailShareSnapshot, true)
    }

    @MainActor
    private static func measure<Content: View>(_ content: Content, width: CGFloat) -> CGFloat? {
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        let fit = host.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        let height = ceil(fit.height)
        guard height > 1, fit.width > 1 else { return nil }
        return height
    }

    private static func flattened(_ image: UIImage, over color: UIColor) -> UIImage? {
        guard image.size.width > 1, image.size.height > 1, image.scale > 0 else { return nil }
        // The same renderer limit as the plate. A 3× chart stack is taller than
        // 8192px; redrawing it here used to come back black and fail the export.
        return plate(size: image.size, scale: image.scale, opaque: true) {
            color.setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: image.size)).fill()
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    @MainActor
    private static func renderWithImageRenderer<Content: View>(
        _ content: Content,
        width: CGFloat,
        height: CGFloat?,
        scale: CGFloat,
        opaque: Bool
    ) -> UIImage? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        renderer.isOpaque = opaque
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        guard let image = renderer.uiImage, image.size.width > 1, image.size.height > 1 else {
            return nil
        }
        return image
    }

    /// Screen-height strips. Chart plots and blurs only paint inside the window
    /// that is actually on screen; one bitmap of the whole page is black.
    @MainActor
    private static func renderTiled<Content: View>(
        _ content: Content,
        width: CGFloat,
        height: CGFloat,
        scale: CGFloat,
        backdrop: UIColor?
    ) async -> UIImage? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return nil
        }
        let maxSlice = DetailShareBitmap.maxSlicePoints(
            screenHeight: scene.screen.bounds.height,
            pixelScale: scale
        )
        let slices = DetailShareBitmap.sliceHeights(contentHeight: height, maxSlice: maxSlice)
        guard !slices.isEmpty else { return nil }

        let clip = UIView()
        clip.clipsToBounds = true
        clip.backgroundColor = backdrop ?? .clear
        clip.insetsLayoutMarginsFromSafeArea = false

        let container = UIViewController()
        container.view = clip

        let host = UIHostingController(rootView: content)
        // Device insets would otherwise pad and clip the snapshot.
        host.safeAreaRegions = []
        host.view.backgroundColor = backdrop ?? .clear
        host.view.insetsLayoutMarginsFromSafeArea = false
        // A hosting view stretches with its parent by default, which would
        // throw away the strip offset on the next layout.
        host.view.translatesAutoresizingMaskIntoConstraints = true
        host.view.autoresizingMask = []

        let window = UIWindow(windowScene: scene)
        // Behind the app window so the strips paint without covering the page.
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue - 1)
        window.backgroundColor = backdrop ?? .clear
        window.isUserInteractionEnabled = false
        window.rootViewController = container
        container.addChild(host)
        clip.addSubview(host.view)
        host.didMove(toParent: container)
        defer {
            window.isHidden = true
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            window.rootViewController = nil
        }

        // A second, longer settle if the first strips still contain an unpainted plot.
        for settle in [UInt64(80_000_000), UInt64(180_000_000)] {
            if let image = await captureStrips(
                slices: slices,
                window: window,
                clip: clip,
                host: host,
                width: width,
                height: height,
                scale: scale,
                backdrop: backdrop,
                settleNanoseconds: settle
            ), accept(image, lightBackdrop: backdrop != nil) {
                return image
            }
        }
        return nil
    }

    @MainActor
    private static func captureStrips<Content: View>(
        slices: [CGFloat],
        window: UIWindow,
        clip: UIView,
        host: UIHostingController<Content>,
        width: CGFloat,
        height: CGFloat,
        scale: CGFloat,
        backdrop: UIColor?,
        settleNanoseconds: UInt64
    ) async -> UIImage? {
        var images: [UIImage] = []
        var offset: CGFloat = 0
        for slice in slices {
            let sliceHeight = max(slice, 1)
            window.frame = CGRect(x: 0, y: 0, width: width, height: sliceHeight)
            window.isHidden = false
            window.layoutIfNeeded()
            clip.frame = CGRect(x: 0, y: 0, width: width, height: sliceHeight)
            host.view.frame = CGRect(x: 0, y: -offset, width: width, height: height)
            host.view.layoutIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: settleNanoseconds)
            host.view.autoresizingMask = []
            host.view.frame = CGRect(x: 0, y: -offset, width: width, height: height)
            guard let image = captureSlice(
                window: window,
                size: CGSize(width: width, height: sliceHeight),
                scale: scale,
                backdrop: backdrop
            ) else { return nil }
            images.append(image)
            offset += slice
        }
        return stitch(images, width: width, scale: scale, backdrop: backdrop)
    }

    private static func captureSlice(
        window: UIWindow,
        size: CGSize,
        scale: CGFloat,
        backdrop: UIColor?
    ) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = backdrop != nil
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            if let backdrop {
                backdrop.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        // Height may be exactly 1 when a short tail is captured on its own.
        // Rejecting that strip used to fail the whole full-page export.
        return image.size.width > 1 && image.size.height >= 1 ? image : nil
    }

    private static func stitch(
        _ slices: [UIImage],
        width: CGFloat,
        scale: CGFloat,
        backdrop: UIColor?
    ) -> UIImage? {
        guard !slices.isEmpty else { return nil }
        if slices.count == 1 { return slices[0] }
        let height = slices.reduce(CGFloat(0)) { $0 + $1.size.height }
        guard height > 1 else { return nil }
        return plate(size: CGSize(width: width, height: height), scale: scale, opaque: backdrop != nil) {
            if let backdrop {
                backdrop.setFill()
                UIBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()
            }
            var y: CGFloat = 0
            for slice in slices {
                slice.draw(in: CGRect(x: 0, y: y, width: width, height: slice.size.height))
                y += slice.size.height
            }
        }
    }

    /// `UIGraphicsImageRenderer` can return a black image once an edge passes
    /// 8192px. A 3× full page is taller than that and still sharp, so the tall
    /// plate is a CPU bitmap. Shorter plates stay on the renderer.
    private static let rendererPixelEdge: CGFloat = 8192

    private static func plate(
        size: CGSize,
        scale: CGFloat,
        opaque: Bool,
        draw: () -> Void
    ) -> UIImage {
        let pixelW = max(1, Int((size.width * scale).rounded(.up)))
        let pixelH = max(1, Int((size.height * scale).rounded(.up)))
        if CGFloat(max(pixelW, pixelH)) <= rendererPixelEdge {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = opaque
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }
        }
        if let image = cpuPlate(
            size: size,
            scale: scale,
            opaque: opaque,
            pixelW: pixelW,
            pixelH: pixelH,
            draw: draw
        ) {
            return image
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }
    }

    private static func cpuPlate(
        size: CGSize,
        scale: CGFloat,
        opaque: Bool,
        pixelW: Int,
        pixelH: Int,
        draw: () -> Void
    ) -> UIImage? {
        let bytesPerRow = pixelW * 4
        guard pixelH > 0, bytesPerRow > 0, pixelH <= Int.max / bytesPerRow else { return nil }
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * pixelH)
        return bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: pixelW,
                    height: pixelH,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            // UIKit draws in points with the origin at the top.
            context.translateBy(x: 0, y: CGFloat(pixelH))
            context.scaleBy(x: scale, y: -scale)
            context.interpolationQuality = .high
            if opaque {
                context.setFillColor(canvasColor.cgColor)
                context.fill(CGRect(origin: .zero, size: size))
            }
            UIGraphicsPushContext(context)
            draw()
            UIGraphicsPopContext()
            // Copy the pixels out. The context's buffer dies with this closure,
            // and `makeImage` sometimes aliases that buffer.
            let owned = Data(bytes: base, count: bytesPerRow * pixelH)
            guard let provider = CGDataProvider(data: owned as CFData) else { return nil }
            guard let cgImage = CGImage(
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            ) else { return nil }
            return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        }
    }

    private static func aspectFillRect(for imageSize: CGSize, in canvas: CGSize) -> CGRect {
        guard imageSize.width > 1, imageSize.height > 1 else {
            return CGRect(origin: .zero, size: canvas)
        }
        let scale = max(canvas.width / imageSize.width, canvas.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (canvas.width - width) / 2,
            y: (canvas.height - height) / 2,
            width: width,
            height: height
        )
    }

    /// Whole image inside the canvas. Custom share uses this so no edge is cropped.
    private static func aspectFitRect(for imageSize: CGSize, in canvas: CGSize) -> CGRect {
        let fitted = DetailCustomShareCanvas.fitRect(
            imageWidth: imageSize.width,
            imageHeight: imageSize.height,
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        return CGRect(x: fitted.x, y: fitted.y, width: fitted.width, height: fitted.height)
    }

    private static var currentScale: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scale = scenes.first?.screen.scale ?? 0
        return scale > 0 ? scale : 3
    }

    private static var currentScreenHeight: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let height = scenes.first?.screen.bounds.height ?? 0
        return height > 1 ? height : 844
    }
}

/// Half sheet: three share layouts with wireframe previews.
struct DetailSharePickerSheet: View {
    var exporting: Bool
    var onPick: (DetailShareKind) -> Void

    var body: some View {
        VStack(spacing: SkyTheme.Spacing.section) {
            Text("分享图片")
                .font(SkyTheme.Font.headline)
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .top, spacing: SkyTheme.Spacing.related) {
                ForEach(DetailShareKind.allCases) { kind in
                    shareOption(kind)
                }
            }
        }
        .padding(.horizontal, SkyTheme.Spacing.screenInset)
        .padding(.top, SkyTheme.Spacing.related)
        .padding(.bottom, SkyTheme.Spacing.screenInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SkyTheme.Color.background)
    }

    private func shareOption(_ kind: DetailShareKind) -> some View {
        Button {
            onPick(kind)
        } label: {
            VStack(spacing: SkyTheme.Spacing.related) {
                DetailShareKindDiagram(kind: kind)
                    .frame(maxWidth: .infinity)
                    .frame(height: 132)
                    .background(SkyTheme.Color.grouped, in: RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous))
                Text(kind.title)
                    .font(SkyTheme.Font.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(exporting)
        .opacity(exporting ? 0.55 : 1)
        .accessibilityLabel(kind.title)
        .accessibilityHint(kind.accessibilityHint)
    }
}

/// Wireframe for each share layout — layout reads without extra captions.
struct DetailShareKindDiagram: View {
    var kind: DetailShareKind

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let inset: CGFloat = 10
            switch kind {
            case .screen:
                screenDiagram(width: w, height: h, inset: inset)
            case .full:
                fullDiagram(width: w, height: h, inset: inset)
            case .custom:
                customDiagram(width: w, height: h, inset: inset)
            }
        }
        .padding(8)
        .accessibilityHidden(true)
    }

    private func screenDiagram(width: CGFloat, height: CGFloat, inset: CGFloat) -> some View {
        let frameW = width - inset * 2
        let frameH = height - inset * 2
        let mapH = frameH * 0.58
        let cardH = frameH - mapH + 6
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SkyTheme.Color.card)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(SkyTheme.Color.tertiary.opacity(0.55), lineWidth: 1)
                }
                .frame(width: frameW, height: frameH)
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(SkyTheme.Color.cardBorder.opacity(0.85))
                    Path { path in
                        path.move(to: CGPoint(x: frameW * 0.18, y: mapH * 0.72))
                        path.addQuadCurve(
                            to: CGPoint(x: frameW * 0.82, y: mapH * 0.28),
                            control: CGPoint(x: frameW * 0.55, y: mapH * 0.12)
                        )
                    }
                    .stroke(SkyTheme.Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .frame(width: frameW - 8, height: mapH)
                .padding(.top, 4)
                Spacer(minLength: 0)
            }
            VStack {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SkyTheme.Color.detailSummary)
                    .frame(width: frameW, height: cardH)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(SkyTheme.Color.primary).frame(width: 36, height: 6)
                            Capsule().fill(Color.white.opacity(0.35)).frame(width: 48, height: 4)
                            HStack(spacing: 6) {
                                Capsule().fill(Color.white.opacity(0.55)).frame(width: 18, height: 4)
                                Capsule().fill(Color.white.opacity(0.55)).frame(width: 18, height: 4)
                                Capsule().fill(Color.white.opacity(0.55)).frame(width: 18, height: 4)
                            }
                        }
                        .padding(8)
                    }
            }
            .frame(width: frameW, height: frameH)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fullDiagram(width: CGFloat, height: CGFloat, inset: CGFloat) -> some View {
        let frameW = width - inset * 2
        let frameH = height - inset * 2
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SkyTheme.Color.card)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(SkyTheme.Color.tertiary.opacity(0.55), lineWidth: 1)
                }
                .frame(width: frameW, height: frameH)
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SkyTheme.Color.cardBorder.opacity(0.85))
                    Path { path in
                        path.move(to: CGPoint(x: 6, y: frameH * 0.16))
                        path.addLine(to: CGPoint(x: frameW * 0.55, y: 8))
                        path.addLine(to: CGPoint(x: frameW - 10, y: frameH * 0.14))
                    }
                    .stroke(SkyTheme.Color.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
                .frame(height: frameH * 0.34)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(SkyTheme.Color.detailSummary)
                    .frame(height: frameH * 0.22)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 4) {
                            Capsule().fill(SkyTheme.Color.primary).frame(width: 22, height: 4)
                            Capsule().fill(Color.white.opacity(0.4)).frame(width: 14, height: 3)
                        }
                        .padding(.horizontal, 6)
                    }
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(SkyTheme.Color.primary.opacity(0.35 + Double(index) * 0.15))
                            .frame(height: 5)
                            .padding(.trailing, CGFloat(18 - index * 6))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: frameW, height: frameH)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func customDiagram(width: CGFloat, height: CGFloat, inset: CGFloat) -> some View {
        let frameW = width - inset * 2
        let frameH = height - inset * 2
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            SkyTheme.Color.cardBorder,
                            SkyTheme.Color.primary.opacity(0.35),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(SkyTheme.Color.tertiary.opacity(0.55), lineWidth: 1)
                }
                .frame(width: frameW, height: frameH)
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.onPrimary.opacity(0.9))
            VStack {
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    metricChipSketch()
                    metricChipSketch()
                    metricChipSketch()
                }
                .padding(6)
            }
            .frame(width: frameW, height: frameH)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metricChipSketch() -> some View {
        VStack(spacing: 2) {
            Capsule().fill(Color.white.opacity(0.92)).frame(width: 20, height: 5)
            Capsule().fill(Color.white.opacity(0.55)).frame(width: 14, height: 3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// One metric the custom share editor can place on the photo.
struct DetailCustomShareMetric: Identifiable, Equatable {
    var kind: DetailCustomShareMetricKind
    var value: String
    var unit: String

    var id: String { kind.rawValue }
}

private struct CustomChipSizeKey: PreferenceKey {
    static var defaultValue: [String: CGSize] = [:]

    static func reduce(value: inout [String: CGSize], nextValue: () -> [String: CGSize]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Preview / edit custom share: toggle metrics, drag each one, pick color.
struct DetailCustomShareEditor: View {
    var metrics: [DetailCustomShareMetric]
    var route: [GeoPoint]
    var onSave: (UIImage) -> Void
    var onCancel: () -> Void

    @State private var layout: DetailCustomShareLayout = .horizontal
    @State private var presetColor: DetailCustomShareColor? = .white
    @State private var pickedColor: Color = .white
    @State private var selected: Set<DetailCustomShareMetricKind>
    /// Chip centers as fractions of the preview canvas.
    @State private var normalizedCenters: [DetailCustomShareMetricKind: CGPoint]
    @State private var dragStartCenter = CGPoint(x: 0.5, y: 0.82)
    @State private var chipSizes: [String: CGSize] = [:]
    @State private var dragging: DetailCustomShareMetricKind?
    @State private var draggingSticker: CustomShareSticker?
    @State private var hasDragged = false
    /// Late chips placed before they were measured. Replaced once the real size arrives.
    @State private var pendingMeasuredPlacement: Set<DetailCustomShareMetricKind> = []
    @State private var previewCanvas = CGSize.zero
    @State private var verticalGuide: CGFloat?
    @State private var horizontalGuide: CGFloat?
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var showMap = false
    @State private var showTrack = false
    @State private var mapCenter = CGPoint(
        x: DetailCustomShareSticker.defaultMapCenter.x,
        y: DetailCustomShareSticker.defaultMapCenter.y
    )
    @State private var trackCenter = CGPoint(
        x: DetailCustomShareSticker.defaultTrackCenter.x,
        y: DetailCustomShareSticker.defaultTrackCenter.y
    )
    @State private var mapImage: UIImage?

    private let upright: UIImage

    init(
        photo: UIImage,
        metrics: [DetailCustomShareMetric],
        route: [GeoPoint] = [],
        onSave: @escaping (UIImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.metrics = metrics
        self.route = route
        self.onSave = onSave
        self.onCancel = onCancel
        upright = DetailShareImage.uprightPhoto(photo)
        let kinds = metrics.map(\.kind)
        _selected = State(initialValue: Set(kinds))
        _normalizedCenters = State(
            initialValue: Self.centers(
                for: kinds,
                layout: .horizontal,
                canvas: DetailCustomShareCanvas.size(
                    photoWidth: upright.size.width,
                    photoHeight: upright.size.height
                ),
                sizes: [:]
            )
        )
    }

    private var hasTrack: Bool { route.count >= 2 }

    private var ink: Color {
        presetColor?.swatch ?? pickedColor
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { ink },
            set: { next in
                let previous = ink
                pickedColor = next
                if UIColor(previous) != UIColor(next) {
                    presetColor = nil
                }
            }
        )
    }

    private enum CustomShareSticker: Equatable {
        case map
        case track
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let previewWidth = max(geo.size.width - SkyTheme.Spacing.screenInset * 2, 1)
                let previewHeight = previewWidth / max(photoAspect, 0.01)
                ScrollView {
                    VStack(spacing: 0) {
                        preview
                            .frame(width: previewWidth, height: previewHeight)
                            .padding(.top, SkyTheme.Spacing.related)
                            .allowsHitTesting(!saving)
                        controls
                            .padding(.horizontal, SkyTheme.Spacing.screenInset)
                            .padding(.vertical, SkyTheme.Spacing.section)
                            .disabled(saving)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .background(SkyTheme.Color.grouped.ignoresSafeArea())
            .onChange(of: metrics.map(\.id)) { previous, current in
                adoptArrivedMetrics(previous: previous, current: current)
            }
            .navigationTitle("自定义分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        save()
                    }
                    .disabled(saving)
                    .fontWeight(.semibold)
                }
            }
            .alert(
                errorMessage ?? "",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) {}
            }
        }
    }

    private var photoAspect: CGFloat {
        DetailCustomShareCanvas.aspect(
            photoWidth: upright.size.width,
            photoHeight: upright.size.height
        )
    }

    private var selectedMetrics: [DetailCustomShareMetric] {
        metrics.filter { selected.contains($0.kind) }
    }

    private var preview: some View {
        GeometryReader { geo in
            let canvas = geo.size
            ZStack {
                Color.black
                Image(uiImage: upright)
                    .resizable()
                    .scaledToFit()
                    .frame(width: canvas.width, height: canvas.height)
                if let verticalGuide {
                    Rectangle()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 1, height: canvas.height)
                        .position(x: verticalGuide, y: canvas.height / 2)
                }
                if let horizontalGuide {
                    Rectangle()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: canvas.width, height: 1)
                        .position(x: canvas.width / 2, y: horizontalGuide)
                }
                if showMap, let mapImage {
                    sticker(
                        Image(uiImage: mapImage)
                            .resizable()
                            .scaledToFill()
                            .frame(
                                width: mapSide(canvas),
                                height: mapSide(canvas)
                            )
                            .clipped(),
                        size: CGSize(width: mapSide(canvas), height: mapSide(canvas)),
                        center: mapCenter,
                        canvas: canvas,
                        sticker: .map
                    )
                }
                if showTrack {
                    sticker(
                        DetailCustomShareTrackMark(
                            route: route,
                            color: ink,
                            side: trackSide(canvas),
                            canvasWidth: canvas.width
                        ),
                        size: CGSize(width: trackSide(canvas), height: trackSide(canvas)),
                        center: trackCenter,
                        canvas: canvas,
                        sticker: .track
                    )
                }
                ForEach(selectedMetrics) { metric in
                    chip(metric, canvas: canvas)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous))
            .onAppear {
                previewCanvas = canvas
                if !hasDragged {
                    applyLayout(layout)
                }
            }
            .onChange(of: canvas) { _, newCanvas in
                previewCanvas = newCanvas
                if !hasDragged {
                    applyLayout(layout)
                }
            }
            .onPreferenceChange(CustomChipSizeKey.self) { sizes in
                guard sizes != chipSizes else { return }
                chipSizes = sizes
                if !hasDragged {
                    applyLayout(layout)
                } else {
                    replaceMeasuredLateChips()
                }
            }
            .task(id: showMap) {
                await loadMapIfNeeded(canvas: canvas)
            }
        }
        .accessibilityLabel("预览图，拖动数据和贴图可调整位置")
    }

    private func mapSide(_ canvas: CGSize) -> CGFloat {
        DetailCustomShareSticker.mapSize(
            canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
        ).width
    }

    private func trackSide(_ canvas: CGSize) -> CGFloat {
        DetailCustomShareSticker.trackSize(
            canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
        ).width
    }

    private func mapRenderSide(_ canvas: CGSize) -> CGFloat {
        DetailCustomShareSticker.mapRenderSide(
            canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
        )
    }

    @MainActor
    private func loadMapIfNeeded(canvas: CGSize) async {
        guard showMap, hasTrack else {
            mapImage = nil
            return
        }
        let side = mapRenderSide(canvas)
        let image = await DetailShareImage.customMapImage(route: route, side: side)
        guard !Task.isCancelled, showMap else { return }
        mapImage = image
    }

    private func chip(_ metric: DetailCustomShareMetric, canvas: CGSize) -> some View {
        let size = chipSizes[metric.id] ?? .zero
        let center = normalizedCenters[metric.kind] ?? CGPoint(x: 0.5, y: 0.82)
        let origin = DetailShareImage.customOverlayOrigin(
            center: CGPoint(x: center.x * canvas.width, y: center.y * canvas.height),
            overlaySize: size,
            canvas: canvas
        )
        return DetailCustomShareMetricChip(
            value: metric.value,
            unit: metric.unit,
            color: ink
        )
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: CustomChipSizeKey.self, value: [metric.id: proxy.size])
            }
        }
        .position(
            x: origin.x + size.width / 2,
            y: origin.y + size.height / 2
        )
        .highPriorityGesture(
            DragGesture()
                .onChanged { value in
                    if dragging != metric.kind {
                        dragging = metric.kind
                        draggingSticker = nil
                        hasDragged = true
                        pendingMeasuredPlacement.remove(metric.kind)
                        dragStartCenter = center
                    }
                    let proposed = CGPoint(
                        x: dragStartCenter.x * canvas.width + value.translation.width,
                        y: dragStartCenter.y * canvas.height + value.translation.height
                    )
                    let others = snapItems(canvas: canvas, excludingMetric: metric.kind, excludingSticker: nil)
                    let snapped = DetailCustomShareSnap.snap(
                        proposedCenter: DetailCustomSharePoint(x: proposed.x, y: proposed.y),
                        movingSize: DetailCustomShareSize(width: size.width, height: size.height),
                        others: others,
                        canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
                    )
                    verticalGuide = snapped.verticalGuide
                    horizontalGuide = snapped.horizontalGuide
                    normalizedCenters[metric.kind] = CGPoint(
                        x: snapped.center.x / max(canvas.width, 1),
                        y: snapped.center.y / max(canvas.height, 1)
                    )
                }
                .onEnded { _ in
                    dragging = nil
                    verticalGuide = nil
                    horizontalGuide = nil
                }
        )
        .accessibilityLabel("\(metric.kind.chipTitle) \(metric.value)")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.section) {
            VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                Text("颜色")
                    .font(SkyTheme.Font.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                HStack(spacing: SkyTheme.Spacing.related) {
                    ForEach(DetailCustomShareColor.allCases) { option in
                        Button {
                            presetColor = option
                            pickedColor = option.swatch
                        } label: {
                            Circle()
                                .fill(option.swatch)
                                .frame(width: 32, height: 32)
                                .overlay {
                                    Circle()
                                        .stroke(
                                            SkyTheme.Color.ink.opacity(presetColor == option ? 0.9 : 0.15),
                                            lineWidth: presetColor == option ? 2.5 : 1
                                        )
                                }
                                .shadow(color: Color.black.opacity(0.12), radius: 2, y: 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(presetColor == option ? .isSelected : [])
                    }
                    ColorPicker("自定义颜色", selection: customColorBinding, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 32, height: 32)
                        .overlay {
                            Circle()
                                .stroke(
                                    SkyTheme.Color.ink.opacity(presetColor == nil ? 0.9 : 0.15),
                                    lineWidth: presetColor == nil ? 2.5 : 1
                                )
                        }
                        .accessibilityLabel("自定义颜色")
                        .accessibilityAddTraits(presetColor == nil ? .isSelected : [])
                }
            }
            HStack(alignment: .center, spacing: SkyTheme.Spacing.related) {
                Text("排列")
                    .font(SkyTheme.Font.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                HStack(spacing: 0) {
                    ForEach(DetailCustomShareLayout.allCases) { option in
                        Button {
                            layout = option
                            hasDragged = false
                            applyLayout(option)
                        } label: {
                            Text(option.title)
                                .font(SkyTheme.Font.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(layout == option ? SkyTheme.Color.ink : SkyTheme.Color.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    layout == option ? SkyTheme.Color.card : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(layout == option ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(SkyTheme.Color.card.opacity(0.7), in: Capsule())
                .background(SkyTheme.Color.grouped, in: Capsule())
                Spacer(minLength: 8)
                if hasTrack {
                    compactToggle("地图", on: showMap) {
                        showMap.toggle()
                    }
                    compactToggle("轨迹", on: showTrack) {
                        showTrack.toggle()
                    }
                }
            }
            if !metrics.isEmpty {
                VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                    Text("数据")
                        .font(SkyTheme.Font.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(SkyTheme.Color.ink)
                    metricChips
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metricChips: some View {
        let rows = stride(from: 0, to: metrics.count, by: 3).map { start in
            Array(metrics[start..<min(start + 3, metrics.count)])
        }
        return VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: SkyTheme.Spacing.related) {
                    ForEach(row) { metric in
                        let on = selected.contains(metric.kind)
                        Button {
                            toggle(metric.kind)
                        } label: {
                            Text(metric.kind.chipTitle)
                                .font(SkyTheme.Font.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(on ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(on ? SkyTheme.Color.ink : SkyTheme.Color.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(metric.kind.chipTitle)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if row.count < 3 {
                        ForEach(0..<(3 - row.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func toggle(_ kind: DetailCustomShareMetricKind) {
        if selected.contains(kind) {
            selected.remove(kind)
        } else {
            selected.insert(kind)
            if normalizedCenters[kind] == nil {
                applyLayout(layout)
            }
        }
    }

    /// Weather can arrive after the editor opens. Newly offered metrics start selected.
    private func adoptArrivedMetrics(previous: [String], current: [String]) {
        let arrived = Set(current).subtracting(previous)
        guard !arrived.isEmpty else { return }
        let kinds = metrics.map(\.kind).filter { arrived.contains($0.rawValue) }
        for kind in kinds {
            selected.insert(kind)
        }
        if hasDragged {
            let canvas: DetailCustomShareSize
            if previewCanvas.width > 1, previewCanvas.height > 1 {
                canvas = DetailCustomShareSize(width: previewCanvas.width, height: previewCanvas.height)
            } else {
                canvas = DetailCustomShareCanvas.size(
                    photoWidth: upright.size.width,
                    photoHeight: upright.size.height
                )
            }
            let placed = metrics.map(\.kind).filter { selected.contains($0) }
            let defaults = Self.centers(for: placed, layout: layout, canvas: canvas, sizes: chipSizes)
            var occupied = occupiedRects(canvas: canvas, excluding: Set(kinds))
            for kind in kinds where normalizedCenters[kind] == nil {
                let measured = chipSizes[kind.rawValue] ?? .zero
                let chipSize = DetailCustomShareSize(width: measured.width, height: measured.height)
                let preferred = defaults[kind] ?? CGPoint(x: 0.5, y: 0.82)
                let center = DetailCustomSharePlacement.vacantNormalizedCenter(
                    chipSize: chipSize,
                    occupied: occupied,
                    canvas: canvas,
                    preferred: DetailCustomSharePoint(x: preferred.x, y: preferred.y)
                )
                normalizedCenters[kind] = CGPoint(x: center.x, y: center.y)
                occupied.append(
                    chipRect(
                        center: CGPoint(x: center.x, y: center.y),
                        size: chipSize,
                        canvas: canvas
                    )
                )
                if chipSizes[kind.rawValue] == nil {
                    pendingMeasuredPlacement.insert(kind)
                }
            }
        } else {
            applyLayout(layout)
        }
    }

    /// After a drag, late chips were placed with an estimated size. Move only those
    /// chips once their real size is known, and leave chips the user already dragged.
    private func replaceMeasuredLateChips() {
        let ready = pendingMeasuredPlacement.filter { kind in
            let size = chipSizes[kind.rawValue] ?? .zero
            return size.width > 1 && size.height > 1
        }
        guard !ready.isEmpty else { return }
        let canvas: DetailCustomShareSize
        if previewCanvas.width > 1, previewCanvas.height > 1 {
            canvas = DetailCustomShareSize(width: previewCanvas.width, height: previewCanvas.height)
        } else {
            canvas = DetailCustomShareCanvas.size(
                photoWidth: upright.size.width,
                photoHeight: upright.size.height
            )
        }
        var occupied = occupiedRects(canvas: canvas, excluding: ready)
        for kind in metrics.map(\.kind) where ready.contains(kind) {
            let measured = chipSizes[kind.rawValue] ?? .zero
            let chipSize = DetailCustomShareSize(width: measured.width, height: measured.height)
            let preferred = normalizedCenters[kind] ?? CGPoint(x: 0.5, y: 0.82)
            let center = DetailCustomSharePlacement.vacantNormalizedCenter(
                chipSize: chipSize,
                occupied: occupied,
                canvas: canvas,
                preferred: DetailCustomSharePoint(x: preferred.x, y: preferred.y)
            )
            normalizedCenters[kind] = CGPoint(x: center.x, y: center.y)
            occupied.append(
                chipRect(
                    center: CGPoint(x: center.x, y: center.y),
                    size: chipSize,
                    canvas: canvas
                )
            )
            pendingMeasuredPlacement.remove(kind)
        }
    }

    private func applyLayout(_ layout: DetailCustomShareLayout) {
        pendingMeasuredPlacement.removeAll()
        let kinds = metrics.map(\.kind).filter { selected.contains($0) }
        let canvas: DetailCustomShareSize
        if previewCanvas.width > 1, previewCanvas.height > 1 {
            canvas = DetailCustomShareSize(width: previewCanvas.width, height: previewCanvas.height)
        } else {
            canvas = DetailCustomShareCanvas.size(
                photoWidth: upright.size.width,
                photoHeight: upright.size.height
            )
        }
        normalizedCenters.merge(
            Self.centers(for: kinds, layout: layout, canvas: canvas, sizes: chipSizes)
        ) { _, new in new }
    }

    private static func centers(
        for kinds: [DetailCustomShareMetricKind],
        layout: DetailCustomShareLayout,
        canvas: DetailCustomShareSize,
        sizes: [String: CGSize]
    ) -> [DetailCustomShareMetricKind: CGPoint] {
        let chipSizes = kinds.map { kind -> DetailCustomShareSize in
            let size = sizes[kind.rawValue] ?? .zero
            return DetailCustomShareSize(width: size.width, height: size.height)
        }
        let points = DetailCustomSharePlacement.defaultNormalizedCenters(
            count: kinds.count,
            layout: layout,
            canvas: canvas,
            sizes: chipSizes
        )
        var result: [DetailCustomShareMetricKind: CGPoint] = [:]
        for (kind, point) in zip(kinds, points) {
            result[kind] = CGPoint(x: point.x, y: point.y)
        }
        return result
    }

    private func compactToggle(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SkyTheme.Font.caption)
                .fontWeight(.semibold)
                .foregroundStyle(on ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(on ? SkyTheme.Color.ink : SkyTheme.Color.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func sticker<Content: View>(
        _ content: Content,
        size: CGSize,
        center: CGPoint,
        canvas: CGSize,
        sticker: CustomShareSticker
    ) -> some View {
        let origin = DetailShareImage.customOverlayOrigin(
            center: CGPoint(x: center.x * canvas.width, y: center.y * canvas.height),
            overlaySize: size,
            canvas: canvas
        )
        return content
            .frame(width: size.width, height: size.height)
            .position(
                x: origin.x + size.width / 2,
                y: origin.y + size.height / 2
            )
            .highPriorityGesture(
                DragGesture()
                    .onChanged { value in
                        if draggingSticker != sticker {
                            draggingSticker = sticker
                            dragging = nil
                            hasDragged = true
                            dragStartCenter = center
                        }
                        let proposed = CGPoint(
                            x: dragStartCenter.x * canvas.width + value.translation.width,
                            y: dragStartCenter.y * canvas.height + value.translation.height
                        )
                        let snapped = DetailCustomShareSnap.snap(
                            proposedCenter: DetailCustomSharePoint(x: proposed.x, y: proposed.y),
                            movingSize: DetailCustomShareSize(width: size.width, height: size.height),
                            others: snapItems(canvas: canvas, excludingMetric: nil, excludingSticker: sticker),
                            canvas: DetailCustomShareSize(width: canvas.width, height: canvas.height)
                        )
                        verticalGuide = snapped.verticalGuide
                        horizontalGuide = snapped.horizontalGuide
                        let next = CGPoint(
                            x: snapped.center.x / max(canvas.width, 1),
                            y: snapped.center.y / max(canvas.height, 1)
                        )
                        switch sticker {
                        case .map: mapCenter = next
                        case .track: trackCenter = next
                        }
                    }
                    .onEnded { _ in
                        draggingSticker = nil
                        verticalGuide = nil
                        horizontalGuide = nil
                    }
            )
            .accessibilityLabel(sticker == .map ? "地图" : "轨迹")
    }

    private func occupiedRects(
        canvas: DetailCustomShareSize,
        excluding: Set<DetailCustomShareMetricKind>
    ) -> [DetailCustomShareRect] {
        var rects = selectedMetrics.compactMap { metric -> DetailCustomShareRect? in
            guard !excluding.contains(metric.kind) else { return nil }
            let center = normalizedCenters[metric.kind] ?? CGPoint(x: 0.5, y: 0.82)
            let measured = chipSizes[metric.id] ?? .zero
            return chipRect(
                center: center,
                size: DetailCustomShareSize(width: measured.width, height: measured.height),
                canvas: canvas
            )
        }
        let preview = CGSize(width: canvas.width, height: canvas.height)
        if showMap {
            let side = mapSide(preview)
            rects.append(
                chipRect(
                    center: mapCenter,
                    size: DetailCustomShareSize(width: side, height: side),
                    canvas: canvas
                )
            )
        }
        if showTrack {
            let side = trackSide(preview)
            rects.append(
                chipRect(
                    center: trackCenter,
                    size: DetailCustomShareSize(width: side, height: side),
                    canvas: canvas
                )
            )
        }
        return rects
    }

    private func chipRect(
        center: CGPoint,
        size: DetailCustomShareSize,
        canvas: DetailCustomShareSize
    ) -> DetailCustomShareRect {
        let chip = size.width > 1 && size.height > 1 ? size : DetailCustomSharePlacement.estimatedChip
        let origin = DetailCustomShareCanvas.overlayOrigin(
            center: DetailCustomSharePoint(
                x: center.x * canvas.width,
                y: center.y * canvas.height
            ),
            overlay: chip,
            canvas: canvas
        )
        return DetailCustomShareRect(
            x: origin.x,
            y: origin.y,
            width: chip.width,
            height: chip.height
        )
    }

    private func snapItems(
        canvas: CGSize,
        excludingMetric: DetailCustomShareMetricKind?,
        excludingSticker: CustomShareSticker?
    ) -> [DetailCustomShareSnap.Item] {
        var items = selectedMetrics.compactMap { other -> DetailCustomShareSnap.Item? in
            guard other.kind != excludingMetric else { return nil }
            let otherCenter = normalizedCenters[other.kind] ?? CGPoint(x: 0.5, y: 0.82)
            let otherSize = chipSizes[other.id] ?? .zero
            return DetailCustomShareSnap.Item(
                center: DetailCustomSharePoint(
                    x: otherCenter.x * canvas.width,
                    y: otherCenter.y * canvas.height
                ),
                size: DetailCustomShareSize(width: otherSize.width, height: otherSize.height)
            )
        }
        if showMap, excludingSticker != .map {
            let side = mapSide(canvas)
            items.append(
                DetailCustomShareSnap.Item(
                    center: DetailCustomSharePoint(
                        x: mapCenter.x * canvas.width,
                        y: mapCenter.y * canvas.height
                    ),
                    size: DetailCustomShareSize(width: side, height: side)
                )
            )
        }
        if showTrack, excludingSticker != .track {
            let side = trackSide(canvas)
            items.append(
                DetailCustomShareSnap.Item(
                    center: DetailCustomSharePoint(
                        x: trackCenter.x * canvas.width,
                        y: trackCenter.y * canvas.height
                    ),
                    size: DetailCustomShareSize(width: side, height: side)
                )
            )
        }
        return items
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task { await finishSave() }
    }

    @MainActor
    private func finishSave() async {
        let stamps = selectedMetrics.map { metric in
            DetailShareImage.CustomMetricStamp(
                value: metric.value,
                unit: metric.unit,
                normalizedCenter: normalizedCenters[metric.kind] ?? CGPoint(x: 0.5, y: 0.82)
            )
        }
        let saveColor = ink
        let saveShowMap = showMap
        let saveShowTrack = showTrack
        let saveMapCenter = mapCenter
        let saveTrackCenter = trackCenter
        let exportCanvas = DetailCustomShareCanvas.size(
            photoWidth: upright.size.width,
            photoHeight: upright.size.height
        )
        var stickers: [DetailShareImage.CustomStickerStamp] = []
        if saveShowMap, hasTrack {
            let side = DetailCustomShareSticker.mapSize(canvas: exportCanvas).width
            let renderSide = DetailCustomShareSticker.mapRenderSide(canvas: exportCanvas)
            guard let image = await DetailShareImage.customMapImage(route: route, side: renderSide) else {
                saving = false
                errorMessage = "图片没有生成"
                return
            }
            stickers.append(
                DetailShareImage.CustomStickerStamp(
                    image: image,
                    normalizedCenter: saveMapCenter,
                    pointSize: CGSize(width: side, height: side)
                )
            )
        }
        if saveShowTrack, hasTrack {
            let side = DetailCustomShareSticker.trackSize(canvas: exportCanvas).width
            guard let image = DetailShareImage.customTrackImage(
                route: route,
                side: side,
                canvasWidth: exportCanvas.width,
                color: UIColor(saveColor)
            ) else {
                saving = false
                errorMessage = "图片没有生成"
                return
            }
            stickers.append(
                DetailShareImage.CustomStickerStamp(
                    image: image,
                    normalizedCenter: saveTrackCenter,
                    pointSize: CGSize(width: side, height: side)
                )
            )
        }
        guard let image = DetailShareImage.assembleCustom(
            photo: upright,
            metrics: stamps,
            color: saveColor,
            stickers: stickers
        ) else {
            saving = false
            errorMessage = "图片没有生成"
            return
        }
        onSave(image)
    }
}

/// One metric burned onto the custom photo.
struct DetailCustomShareMetricChip: View {
    var value: String
    var unit: String
    var color: Color = .white

    var body: some View {
        VStack(alignment: .center, spacing: 2) {
            Text(value)
                .font(SkyTheme.Font.title3)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(color.opacity(0.82))
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }
}

/// Bare workout track for the custom photo. No plate behind the line.
struct DetailCustomShareTrackMark: View {
    var route: [GeoPoint]
    var color: Color
    var side: CGFloat
    var canvasWidth: CGFloat

    var body: some View {
        let inset = DetailCustomShareSticker.scaledTrackInset(canvasWidth: canvasWidth)
        let spots = DetailCustomShareTrackPath.projected(
            latitudes: route.map(\.latitude),
            longitudes: route.map(\.longitude),
            width: side,
            height: side,
            inset: inset
        )
        Canvas { context, _ in
            guard spots.count >= 2 else { return }
            var path = Path()
            path.move(to: CGPoint(x: spots[0].x, y: spots[0].y))
            for spot in spots.dropFirst() {
                path.addLine(to: CGPoint(x: spot.x, y: spot.y))
            }
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(
                    lineWidth: DetailCustomShareSticker.scaledTrackLineWidth(canvasWidth: canvasWidth),
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
        .frame(width: side, height: side)
    }
}
