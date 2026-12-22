import PhotosUI
import SwiftUI
import UIKit

struct SocialFeedView: View {
    @EnvironmentObject private var app: PhoneAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("运动结束后可以选择分享到这里。示例和你自己的分享都在这台手机上。")
                    .font(SkyTheme.Font.footnote)
                    .foregroundStyle(SkyTheme.Color.secondary)
                    .padding(.horizontal, SkyTheme.Spacing.screenInset)
                    .padding(.top, SkyTheme.Spacing.screenInset)
                    .padding(.bottom, SkyTheme.Spacing.related)
                if app.posts.isEmpty {
                    Text("还没有分享")
                        .font(SkyTheme.Font.headline)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                }
                LazyVStack(spacing: SkyTheme.Spacing.related) {
                    ForEach(app.posts) { post in
                        PostCard(post: post)
                    }
                }
            }
            .padding(.bottom, 32)
        }
        .background(SkyTheme.Color.grouped.ignoresSafeArea())
        .navigationTitle("社交")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarHidden(false)
        .tint(SkyTheme.Color.primary)
    }
}

private struct PostCard: View {
    @EnvironmentObject private var app: PhoneAppState
    var post: SocialPost

    var body: some View {
        VStack(alignment: .leading, spacing: RouteCardLayout.rowSpacing) {
            HStack(alignment: .center, spacing: RouteCardLayout.trackToContent) {
                Text(String(post.author.prefix(1)))
                    .font(SkyTheme.Font.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(SkyTheme.Color.onPrimary)
                    .frame(width: 64, height: 64)
                    .background(SkyTheme.Color.primary, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(post.author)
                            .font(SkyTheme.Font.headline)
                            .fontWeight(.bold)
                            .foregroundStyle(SkyTheme.Color.ink)
                            .lineLimit(1)
                        if post.isMine {
                            Text("我的")
                                .font(SkyTheme.Font.caption)
                                .foregroundStyle(SkyTheme.Color.secondary)
                        }
                    }
                    Text(Format.dayTime(post.createdAt))
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                }
                Spacer(minLength: 0)
            }
            if !post.text.isEmpty {
                Text(post.text)
                    .font(SkyTheme.Font.body)
                    .foregroundStyle(SkyTheme.Color.ink)
            }
            if let filename = post.imageFilename, let image = app.image(named: filename) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipped()
            } else {
                RouteArt(route: post.route)
            }
            HStack(spacing: 12) {
                Text(post.sport.title)
                Text(Format.kilometers(post.distanceMeters) + " 公里")
                Text(Format.pace(post.paceSecPerKm))
                Text(Format.duration(post.duration))
                Text("\(Int(post.energyKilocalories.rounded())) 千卡")
            }
            .font(SkyTheme.Font.footnote)
            .foregroundStyle(SkyTheme.Color.ink)
            .monospacedDigit()
        }
        .padding(.horizontal, RouteCardLayout.horizontalInset)
        .padding(.vertical, RouteCardLayout.verticalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SkyTheme.Color.card)
    }
}

struct RouteArt: View {
    var route: [GeoPoint]

    var body: some View {
        Canvas { context, size in
            let points = normalized(in: size)
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: points[0])
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
            context.stroke(
                path,
                with: .color(SkyTheme.Color.recordTrack),
                style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
            )
            if let last = points.last {
                let dot = Path(ellipseIn: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10))
                context.fill(dot, with: .color(SkyTheme.Color.recordTrack))
            }
        }
        .frame(height: 180)
        .background(SkyTheme.Color.grouped)
    }

    private func normalized(in size: CGSize) -> [CGPoint] {
        guard let first = route.first else { return [] }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for point in route {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude)
            maxLon = max(maxLon, point.longitude)
        }
        let latSpan = max(maxLat - minLat, 0.0008)
        let lonSpan = max(maxLon - minLon, 0.0008)
        let inset: CGFloat = 16
        return route.map { point in
            let x = inset + (point.longitude - minLon) / lonSpan * (size.width - inset * 2)
            let y = inset + (1 - (point.latitude - minLat) / latSpan) * (size.height - inset * 2)
            return CGPoint(x: x, y: y)
        }
    }
}

struct ShareComposer: View {
    var record: WorkoutRecord
    var notice: String? = nil
    var onShare: (String, Data?) -> Void
    var onSkip: () -> Void

    @State private var text = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("分享到社交")
                        .font(SkyTheme.Font.title)
                        .foregroundStyle(SkyTheme.Color.ink)
                    Text("\(record.sport.title) · \(Format.kilometers(record.distanceMeters)) 公里 · \(Format.pace(record.averagePaceSecPerKm)) · \(Format.duration(record.trainingDuration))")
                        .font(SkyTheme.Font.footnote)
                        .foregroundStyle(SkyTheme.Color.secondary)
                    if let notice {
                        Text(notice)
                            .font(SkyTheme.Font.subheadline)
                            .foregroundStyle(SkyTheme.Color.ink)
                    }
                    TextField("写点什么", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                        .font(SkyTheme.Font.body)
                        .foregroundStyle(SkyTheme.Color.ink)
                        .padding(12)
                        .background(SkyTheme.Color.card)
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Text(imageData == nil ? "添加照片" : "更换照片")
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.primary)
                    }
                    .buttonStyle(.plain)
                    if let imageData, let image = UIImage(data: imageData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 180)
                            .clipped()
                    } else {
                        RouteArt(route: record.route)
                    }
                    Button {
                        onShare(text, imageData)
                    } label: {
                        Text("分享")
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.onPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(SkyTheme.Color.primary)
                    }
                    .buttonStyle(.plain)
                    Button("暂不分享", action: onSkip)
                        .font(SkyTheme.Font.subheadline)
                        .foregroundStyle(SkyTheme.Color.secondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(SkyTheme.Spacing.screenInset)
            }
            .background(SkyTheme.Color.grouped.ignoresSafeArea())
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    imageData = try? await item.loadTransferable(type: Data.self)
                }
            }
        }
    }
}
