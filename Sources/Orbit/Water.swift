import SwiftUI

extension Color {
    static let deep = Color(rgb: 0x070e26)
    static let cobalt = Color(rgb: 0x2459ff)
    static let crest = Color(rgb: 0xa5eeff)
    static let paper = Color(rgb: 0xeaf0ff)
}

// A cross section of a moving surface. Each contour follows the swell at a
// slightly different phase. Keep the widest opening above the folder title.
struct Waterline: View, Equatable {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(rgb: 0x0d204d), .deep, Color(rgb: 0x081235)],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(
                colors: [.cobalt.opacity(0.19), .clear],
                center: UnitPoint(x: 0.33, y: 0.58), startRadius: 0, endRadius: 550)
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let steps = Int(w / 3)
                for i in 0...52 {
                    let d = Double(i) / 52
                    var path = Path()
                    for j in 0...steps {
                        let u = Double(j) / Double(steps)
                        let t = u + d * 0.12
                        let swell = 35 * sin(t * 9.6 - 2.8) + 18 * sin(t * 15.5 + 2)
                        let ripple = sin(36 * t + d * 4) * 5 + sin(63 * t - d * 3) * 2
                        let y = 32 + 81 * d + swell + ripple
                        let point = CGPoint(x: u * w, y: y)
                        if j == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    let shine = pow(1 - d, 3)
                    let ink = Color.cobalt.mix(with: .crest, by: shine)
                    let gradient = Gradient(colors: [
                        ink.opacity(0.85), ink.opacity(0.09), ink.opacity(0.06), ink.opacity(0.76),
                        ink.opacity(0.45),
                    ])
                    let paint = GraphicsContext.Shading.linearGradient(
                        gradient, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
                    context.stroke(path, with: paint, lineWidth: i == 0 ? 1.6 : 0.65)
                    path.addLine(to: CGPoint(x: w, y: 205))
                    path.addLine(to: CGPoint(x: 0, y: 205))
                    path.closeSubpath()
                    context.opacity = 0.025
                    context.fill(
                        path,
                        with: .linearGradient(
                            Gradient(colors: [ink, ink.opacity(0.3), ink.opacity(0.07), .clear]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: 195)))
                    context.opacity = (1 - d) * 0.8
                }
                context.opacity = 1
                for index in 0..<30 {
                    let t = CGFloat(index) / 30
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: h - 210 + t * 222))
                    line.addCurve(
                        to: CGPoint(x: w * 0.66, y: h + 50),
                        control1: CGPoint(x: w * 0.23, y: h - 245 + t * 320),
                        control2: CGPoint(x: w * 0.18, y: h + 130 - t * 188))
                    context.stroke(line, with: .color(.ice.opacity(0.12)), lineWidth: 0.65)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Soundings: View {
    var body: some View {
        Canvas { ctx, size in
            let r = size.width / 2
            for i in 0..<120 {
                let angle = Double(i) * .pi / 60
                func point(_ radius: Double) -> CGPoint {
                    CGPoint(x: r + radius * cos(angle), y: r + radius * sin(angle))
                }
                var tick = Path()
                tick.move(to: point(r))
                tick.addLine(to: point(r - (i % 10 == 0 ? 7 : 2.5)))
                ctx.stroke(tick, with: .color(.ice.opacity(i % 10 == 0 ? 0.75 : 0.32)), lineWidth: 1)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
