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
        case .screen: return "地图和这次的主要数据，轨迹含起终点和公里点"
        case .full: return "地图、主要数据，以及下面的分段和图表"
        case .custom: return "自选照片，预览后再叠距离、配速和训练时间"
        }
    }
}

enum DetailCustomShareLayout: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: Self { self }

    var title: String {
        switch self {
        case .horizontal: return "水平"
        case .vertical: return "垂直"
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

    var uiColor: UIColor {
        switch self {
        case .white: return .white
        case .black: return UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
        case .primary: return UIColor(red: 0x1E / 255, green: 0x88 / 255, blue: 0xFE / 255, alpha: 1)
        case .yellow: return UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 1)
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
        if let first = await TrackMapImage.render(route: route, size: size, overlap: SkyTheme.Radius.sheet) {
            return first
        }
        // Second pass: tiles sometimes miss the first paint window (solid black).
        try? await Task.sleep(nanoseconds: 400_000_000)
        return await TrackMapImage.render(route: route, size: size, overlap: SkyTheme.Radius.sheet)
    }

    @MainActor
    static func render<Content: View>(_ content: Content, width: CGFloat) -> UIImage? {
        let scale = currentScale
        guard width > 1 else { return nil }
        let rooted = content
            .frame(width: width, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(SkyTheme.Color.grouped)
            .environment(\.colorScheme, .light)
        if let image = renderWithImageRenderer(rooted, width: width, scale: scale),
           RecordListThumbnailQuality.isUsable(image) || imageMeanLuma(image) > 0.2 {
            return image
        }
        // Tall Chart stacks can come back solid black from ImageRenderer; fall back
        // to a hosting-controller snapshot with an explicit light canvas.
        return renderWithHostingController(rooted, width: width, scale: scale)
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

    /// Photo fill with distance / pace / time at a drag offset.
    @MainActor
    static func assembleCustom(
        photo: UIImage,
        distance: String,
        pace: String,
        time: String,
        width: CGFloat,
        layout: DetailCustomShareLayout,
        color: DetailCustomShareColor,
        /// Normalized center of the metrics block in the canvas (0…1).
        normalizedCenter: CGPoint
    ) -> UIImage? {
        guard width > 1 else { return nil }
        let scale = currentScale
        let height = width * 1.25
        let size = CGSize(width: width, height: height)
        let overlayRenderer = ImageRenderer(
            content: DetailCustomShareOverlay(
                distance: distance,
                pace: pace,
                time: time,
                layout: layout,
                color: color.swatch,
                fillsCanvas: false
            )
            .fixedSize()
            .environment(\.colorScheme, .light)
        )
        overlayRenderer.scale = scale
        overlayRenderer.isOpaque = false
        guard let overlay = overlayRenderer.uiImage, overlay.size.width > 1 else { return nil }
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
            let center = CGPoint(
                x: min(max(normalizedCenter.x, 0), 1) * size.width,
                y: min(max(normalizedCenter.y, 0), 1) * size.height
            )
            let overlaySize = overlay.size
            var origin = CGPoint(
                x: center.x - overlaySize.width / 2,
                y: center.y - overlaySize.height / 2
            )
            origin.x = min(max(0, origin.x), size.width - overlaySize.width)
            origin.y = min(max(0, origin.y), size.height - overlaySize.height)
            overlay.draw(in: CGRect(origin: origin, size: overlaySize))
        }
    }

    private static func renderWithImageRenderer<Content: View>(
        _ content: Content,
        width: CGFloat,
        scale: CGFloat
    ) -> UIImage? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        renderer.isOpaque = false
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        guard let image = renderer.uiImage, image.size.width > 1, image.size.height > 1 else {
            return nil
        }
        return image
    }

    @MainActor
    private static func renderWithHostingController<Content: View>(
        _ content: Content,
        width: CGFloat,
        scale: CGFloat
    ) -> UIImage? {
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = UIColor(red: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)
        let fit = host.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        let size = CGSize(width: width, height: max(fit.height, 1))
        host.view.bounds = CGRect(origin: .zero, size: size)
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            UIColor(red: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
    }

    private static func imageMeanLuma(_ image: UIImage) -> Double {
        RecordListThumbnailQuality.lumaStats(image)?.meanLuma ?? 0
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

/// Preview / edit custom share: drag metrics, pick color, horizontal or vertical.
struct DetailCustomShareEditor: View {
    var photo: UIImage
    var distance: String
    var pace: String
    var time: String
    var onSave: (UIImage) -> Void
    var onCancel: () -> Void

    @State private var layout: DetailCustomShareLayout = .horizontal
    @State private var color: DetailCustomShareColor = .white
    /// Normalized center of the metrics block (0…1 within the preview).
    @State private var normalizedCenter = CGPoint(x: 0.5, y: 0.82)
    @State private var dragStartCenter = CGPoint(x: 0.5, y: 0.82)
    @State private var isDragging = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .frame(maxWidth: .infinity)
                    .aspectRatio(0.8, contentMode: .fit)
                    .padding(.horizontal, SkyTheme.Spacing.screenInset)
                    .padding(.top, SkyTheme.Spacing.related)
                controls
                    .padding(.horizontal, SkyTheme.Spacing.screenInset)
                    .padding(.vertical, SkyTheme.Spacing.section)
                Spacer(minLength: 0)
            }
            .background(SkyTheme.Color.grouped.ignoresSafeArea())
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
        }
    }

    private var preview: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                DetailCustomShareOverlay(
                    distance: distance,
                    pace: pace,
                    time: time,
                    layout: layout,
                    color: color.swatch,
                    fillsCanvas: false
                )
                .position(
                    x: normalizedCenter.x * size.width,
                    y: normalizedCenter.y * size.height
                )
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                dragStartCenter = normalizedCenter
                            }
                            let next = CGPoint(
                                x: dragStartCenter.x + value.translation.width / max(size.width, 1),
                                y: dragStartCenter.y + value.translation.height / max(size.height, 1)
                            )
                            normalizedCenter = CGPoint(
                                x: min(max(next.x, 0.08), 0.92),
                                y: min(max(next.y, 0.08), 0.92)
                            )
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: SkyTheme.Radius.card, style: .continuous))
        }
        .accessibilityLabel("预览图，拖动数据可调整位置")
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
                            color = option
                        } label: {
                            Circle()
                                .fill(option.swatch)
                                .frame(width: 32, height: 32)
                                .overlay {
                                    Circle()
                                        .stroke(SkyTheme.Color.ink.opacity(color == option ? 0.9 : 0.15), lineWidth: color == option ? 2.5 : 1)
                                }
                                .shadow(color: Color.black.opacity(0.12), radius: 2, y: 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(color == option ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                Text("排列")
                    .font(SkyTheme.Font.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(SkyTheme.Color.ink)
                Picker("排列", selection: $layout) {
                    ForEach(DetailCustomShareLayout.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            Text("按住数据拖到图片任意位置")
                .font(SkyTheme.Font.caption)
                .foregroundStyle(SkyTheme.Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let width: CGFloat = 390
        guard let image = DetailShareImage.assembleCustom(
            photo: photo,
            distance: distance,
            pace: pace,
            time: time,
            width: width,
            layout: layout,
            color: color,
            normalizedCenter: normalizedCenter
        ) else {
            saving = false
            return
        }
        onSave(image)
    }
}

/// Burned into the custom photo share: distance · pace · time.
struct DetailCustomShareOverlay: View {
    var distance: String
    var pace: String
    var time: String
    var layout: DetailCustomShareLayout = .horizontal
    var color: Color = .white
    /// When true, expands to fill the canvas (legacy bottom bar). Editor uses false.
    var fillsCanvas: Bool = true

    var body: some View {
        Group {
            if layout == .horizontal {
                HStack(alignment: .bottom, spacing: 16) {
                    metric(distance, unit: "公里")
                    metric(pace, unit: "配速")
                    metric(time, unit: "时间")
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    metric(distance, unit: "公里", leading: true)
                    metric(pace, unit: "配速", leading: true)
                    metric(time, unit: "时间", leading: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: fillsCanvas ? .infinity : nil, maxHeight: fillsCanvas ? .infinity : nil, alignment: .bottom)
        .padding(.bottom, fillsCanvas ? 28 : 0)
    }

    private func metric(_ value: String, unit: String, leading: Bool = false) -> some View {
        VStack(alignment: leading ? .leading : .center, spacing: 2) {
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
        .frame(maxWidth: fillsCanvas && layout == .horizontal ? .infinity : nil)
    }
}
