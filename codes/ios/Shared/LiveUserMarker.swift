import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Live workout location puck: avatar disc with a GPS signal fan (same arcs as the start map).
struct LiveUserMarker: View {
    var name: String
    #if canImport(UIKit)
    var image: UIImage?
    #endif
    /// Degrees clockwise from true north. `nil` keeps the fan pointing up.
    var courseDegrees: Double?
    /// Horizontal accuracy in meters. Drives green / yellow / red fan color.
    var accuracyMeters: Double? = nil
    var diameter: CGFloat = 28

    var body: some View {
        // Outer arc at discRadius+14 plus stroke; matches MapKit live puck.
        let side = diameter + 28 + 6
        ZStack {
            LiveUserSignalFan(discDiameter: diameter, accuracyMeters: accuracyMeters)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(courseDegrees ?? 0))
            Circle()
                .fill(Color.omniCobalt)
                .frame(width: diameter + 4, height: diameter + 4)
                .shadow(color: Color.black.opacity(0.28), radius: 3, y: 1)
            face
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .overlay {
                    Circle().stroke(Color.white, lineWidth: 2)
                }
        }
        .frame(width: side, height: side)
        .accessibilityLabel("当前位置")
    }

    @ViewBuilder
    private var face: some View {
        #if canImport(UIKit)
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            initialFace
        }
        #else
        initialFace
        #endif
    }

    private var initialFace: some View {
        Text(mark)
            .font(.system(size: diameter * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.omniCobalt)
    }

    private var mark: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "我" }
        return String(first)
    }
}

/// Three quarter-circle arcs matching the start-map GPS signal fan.
struct LiveUserSignalFan: View {
    var discDiameter: CGFloat = 28
    var accuracyMeters: Double?

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let discRadius = discDiameter / 2
            let mid = -CGFloat.pi / 2
            let arcs: [(radius: CGFloat, halfSweep: CGFloat)] = [
                (discRadius + 4, .pi * 0.18),
                (discRadius + 9, .pi * 0.21),
                (discRadius + 14, .pi / 4)
            ]
            let stroke = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            let tint = Self.signalColor(accuracyMeters: accuracyMeters)
            for arc in arcs {
                var path = Path()
                path.addArc(
                    center: center,
                    radius: arc.radius,
                    startAngle: .radians(mid - arc.halfSweep),
                    endAngle: .radians(mid + arc.halfSweep),
                    clockwise: false
                )
                context.stroke(path, with: .color(tint), style: stroke)
            }
        }
        .opacity(0.92)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Green ≤ 20 m, yellow ≤ 50 m, red beyond or unknown.
    private static func signalColor(accuracyMeters: Double?) -> Color {
        guard let accuracyMeters, accuracyMeters >= 0 else {
            return Color(red: 255 / 255, green: 59 / 255, blue: 48 / 255)
        }
        if accuracyMeters <= 20 {
            return Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
        }
        if accuracyMeters <= 50 {
            return Color(red: 255 / 255, green: 149 / 255, blue: 0 / 255)
        }
        return Color(red: 255 / 255, green: 59 / 255, blue: 48 / 255)
    }
}
