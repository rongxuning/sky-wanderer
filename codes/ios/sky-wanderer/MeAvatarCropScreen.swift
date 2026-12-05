import SwiftUI
import UIKit

/// Full-screen circular crop after the Me avatar PhotosPicker picks an image.
struct MeAvatarCropScreen: View {
    var image: UIImage
    var onCancel: () -> Void
    var onComplete: (Data) -> Void

    @State private var scale: CGFloat = AvatarCrop.minScale
    @State private var offset: CGSize = .zero
    @State private var pinchBase: CGFloat = AvatarCrop.minScale
    @State private var isPinching = false
    @State private var dragBase: CGSize = .zero
    @State private var isDragging = false
    @State private var saving = false

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width - SkyTheme.Spacing.screenInset * 2, geo.size.height * 0.55)
            let viewport = AvatarCrop.Size(width: side, height: side)
            let imageSize = AvatarCrop.Size(
                width: max(image.size.width, 1),
                height: max(image.size.height, 1)
            )
            let live = AvatarCrop.clamped(
                scale: scale,
                offset: .init(x: offset.width, y: offset.height),
                imageSize: imageSize,
                viewport: viewport
            )
            let effective = AvatarCrop.coverBaseScale(imageSize: imageSize, viewport: viewport) * live.scale
            let displayW = imageSize.width * effective
            let displayH = imageSize.height * effective

            VStack(spacing: 0) {
                Text("拖动或缩放截选头像")
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.top, SkyTheme.Spacing.section)
                    .padding(.bottom, SkyTheme.Spacing.related)

                Spacer(minLength: SkyTheme.Spacing.related)

                ZStack {
                    SkyTheme.Color.starryGray

                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: displayW, height: displayH)
                        .position(
                            x: side / 2 + live.offset.x,
                            y: side / 2 + live.offset.y
                        )

                    AvatarCropDimMask(side: side)
                        .allowsHitTesting(false)

                    Circle()
                        .stroke(SkyTheme.Color.onPrimary.opacity(0.92), lineWidth: 2)
                        .frame(width: side, height: side)
                        .allowsHitTesting(false)
                }
                .frame(width: side, height: side)
                .clipped()
                .contentShape(Rectangle())
                .gesture(panGesture(imageSize: imageSize, viewport: viewport))
                .simultaneousGesture(pinchGesture(imageSize: imageSize, viewport: viewport))
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("头像截选")
                .accessibilityHint("拖动移动图片，双指缩放")

                Spacer(minLength: SkyTheme.Spacing.related)

                HStack(spacing: SkyTheme.Spacing.related) {
                    Button("取消", action: onCancel)
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.primary)
                        .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                        .disabled(saving)

                    Button {
                        finish(imageSize: imageSize, viewport: viewport)
                    } label: {
                        Text("完成")
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.onPrimary)
                            .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
                            .background(SkyTheme.Color.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(saving)
                    .opacity(saving ? 0.72 : 1)
                    .accessibilityLabel("完成截选")
                }
                .padding(.horizontal, SkyTheme.Spacing.screenInset)
                .padding(.top, SkyTheme.Spacing.related)
                .padding(.bottom, SkyTheme.Spacing.section)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
    }

    private func panGesture(
        imageSize: AvatarCrop.Size,
        viewport: AvatarCrop.Size
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isDragging {
                    dragBase = offset
                    isDragging = true
                }
                apply(
                    scale: scale,
                    offset: CGSize(
                        width: dragBase.width + value.translation.width,
                        height: dragBase.height + value.translation.height
                    ),
                    imageSize: imageSize,
                    viewport: viewport
                )
            }
            .onEnded { _ in
                dragBase = offset
                isDragging = false
            }
    }

    private func pinchGesture(
        imageSize: AvatarCrop.Size,
        viewport: AvatarCrop.Size
    ) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                // Snapshot committed scale at gesture start so the first
                // magnification frame is relative to the current scale.
                if !isPinching {
                    pinchBase = scale
                    isPinching = true
                }
                apply(
                    scale: pinchBase * value.magnification,
                    offset: offset,
                    imageSize: imageSize,
                    viewport: viewport
                )
            }
            .onEnded { _ in
                pinchBase = scale
                dragBase = offset
                isPinching = false
            }
    }

    private func apply(
        scale proposedScale: CGFloat,
        offset proposedOffset: CGSize,
        imageSize: AvatarCrop.Size,
        viewport: AvatarCrop.Size
    ) {
        let next = AvatarCrop.clamped(
            scale: proposedScale,
            offset: .init(x: proposedOffset.width, y: proposedOffset.height),
            imageSize: imageSize,
            viewport: viewport
        )
        scale = next.scale
        offset = CGSize(width: next.offset.x, height: next.offset.y)
    }

    private func finish(imageSize: AvatarCrop.Size, viewport: AvatarCrop.Size) {
        guard !saving else { return }
        saving = true
        let live = AvatarCrop.clamped(
            scale: scale,
            offset: .init(x: offset.width, y: offset.height),
            imageSize: imageSize,
            viewport: viewport
        )
        let rect = AvatarCrop.cropRectInImage(
            scale: live.scale,
            offset: live.offset,
            imageSize: imageSize,
            viewport: viewport
        )
        guard let jpeg = AvatarCropRender.jpeg(from: image, crop: rect) else {
            saving = false
            return
        }
        onComplete(jpeg)
    }
}

private struct AvatarCropDimMask: View {
    var side: CGFloat

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.addRect(CGRect(origin: .zero, size: size))
            path.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            context.fill(
                path,
                with: .color(SwiftUI.Color.black.opacity(0.48)),
                style: FillStyle(eoFill: true)
            )
        }
        .frame(width: side, height: side)
    }
}

enum AvatarCropRender {
    /// Flattens EXIF orientation so crop math matches drawn pixels.
    static func normalized(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    static func jpeg(from image: UIImage, crop: AvatarCrop.Rect, quality: CGFloat = 0.92) -> Data? {
        guard crop.width > 0, crop.height > 0 else { return nil }
        let source = normalized(image)
        let outSize = CGSize(width: crop.width, height: crop.height)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
        let cropped = renderer.image { _ in
            source.draw(at: CGPoint(x: -crop.x, y: -crop.y))
        }
        return cropped.jpegData(compressionQuality: quality)
    }
}
