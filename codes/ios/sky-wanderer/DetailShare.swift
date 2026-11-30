import Photos
import PhotosUI
import SwiftUI
import UIKit

enum DetailShareKind: CaseIterable, Identifiable {
    /// Map plus the first-screen summary card.
    case screen
    /// Map, summary, and every section below the fold.
    case full
    /// User photo with distance / pace / time burned in.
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
        case .screen: return "地图和这次的主要数据"
        case .full: return "地图、主要数据，以及下面的分段和图表"
        case .custom: return "自选照片，叠距离、配速和训练时间"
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

/// Builds a share image without the map overlay buttons.
/// The map is the same `MKMapView` and `TrackOverlay` as the screen, drawn offscreen.
/// The summary and charts are the SwiftUI views the page shows.
enum DetailShareImage {
    @MainActor
    static func mapImage(
        route: [GeoPoint],
        size: CGSize
    ) async -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        return await TrackMapImage.render(route: route, size: size, overlap: SkyTheme.Radius.sheet)
    }

    @MainActor
    static func render<Content: View>(_ content: Content, width: CGFloat) -> UIImage? {
        let scale = currentScale
        guard width > 1 else { return nil }
        let renderer = ImageRenderer(
            content: content
                .frame(width: width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.colorScheme, .light)
        )
        renderer.scale = scale
        renderer.isOpaque = false
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        guard let image = renderer.uiImage, image.size.width > 1, image.size.height > 1 else {
            return nil
        }
        return image
    }

    static func assemble(map: UIImage, summary: UIImage, charts: UIImage?, overlap: CGFloat) -> UIImage {
        let scale = map.scale > 0 ? map.scale : 3
        let width = max(map.size.width, summary.size.width, charts?.size.width ?? 0)
        let overlapUsed = min(max(0, overlap), map.size.height * 0.45, summary.size.height * 0.45)
        let chartsHeight = charts?.size.height ?? 0
        let height = map.size.height - overlapUsed + summary.size.height + chartsHeight
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { _ in
            UIColor(red: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1).setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()
            map.draw(in: CGRect(x: 0, y: 0, width: width, height: map.size.height))
            let summaryY = map.size.height - overlapUsed
            summary.draw(in: CGRect(x: 0, y: summaryY, width: width, height: summary.size.height))
            if let charts {
                charts.draw(in: CGRect(x: 0, y: summaryY + summary.size.height, width: width, height: charts.size.height))
            }
        }
    }

    /// Photo fill with distance / pace / time along the bottom edge.
    @MainActor
    static func assembleCustom(
        photo: UIImage,
        distance: String,
        pace: String,
        time: String,
        width: CGFloat
    ) -> UIImage? {
        guard width > 1 else { return nil }
        let scale = currentScale
        let height = width * 1.25
        let size = CGSize(width: width, height: height)
        let overlayRenderer = ImageRenderer(
            content: DetailCustomShareOverlay(
                distance: distance,
                pace: pace,
                time: time
            )
            .frame(width: width, height: height)
            .environment(\.colorScheme, .light)
        )
        overlayRenderer.scale = scale
        overlayRenderer.isOpaque = false
        overlayRenderer.proposedSize = ProposedViewSize(size)
        let overlay = overlayRenderer.uiImage
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            let bounds = CGRect(origin: .zero, size: size)
            UIColor.black.setFill()
            UIBezierPath(rect: bounds).fill()
            let fitted = aspectFillRect(for: photo.size, in: bounds.size)
            photo.draw(in: fitted)
            overlay?.draw(in: bounds)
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

    private static var currentScale: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scale = scenes.first?.screen.scale ?? 0
        return scale > 0 ? scale : 3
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
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Burned into the custom photo share: distance · pace · time.
private struct DetailCustomShareOverlay: View {
    var distance: String
    var pace: String
    var time: String

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .center,
                endPoint: .bottom
            )
            HStack(alignment: .bottom, spacing: 0) {
                metric(distance, unit: "公里")
                metric(pace, unit: "配速")
                metric(time, unit: "时间")
            }
            .padding(.horizontal, SkyTheme.Spacing.screenInset)
            .padding(.bottom, 28)
        }
    }

    private func metric(_ value: String, unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(SkyTheme.Font.title3)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(SkyTheme.Font.caption)
                .foregroundStyle(Color.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity)
    }
}
