import DiskCore
import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(
            red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let ice = Color(rgb: 0x84dcff)
    static let quiet = Color(rgb: 0xc1cde5)
    static let palette = [
        0x366aff, 0x74eaff, 0x8197ff, 0xff997b, 0x3ac6bd, 0xc6ceff, 0x56a3ed, 0xffdca6, 0x94bbb9,
    ].map(Color.init(rgb:))
    static func rank(_ index: Int) -> Color { palette[index % palette.count] }
}

private struct Sector {
    let item: Match
    let start, end, inner, outer: Double
    let color: Color

    static func map(_ root: DiskNode) -> [Sector] {
        var result = [Sector]()
        let radii = [0.398, 0.59, 0.755, 0.894, 1.0]
        func draw(_ parent: DiskNode, chain: [DiskNode], from: Double, to: Double, rank: Int) {
            let depth = chain.count
            guard depth < radii.count - 1, parent.bytes > 0 else { return }
            var angle = from
            for (index, child) in parent.children.enumerated() {
                let span = (to - from) * Double(child.bytes) / Double(parent.bytes)
                if span < 0.009 { break }
                let group = depth == 0 ? index : rank
                let color = Color.rank(group).mix(
                    with: .white, by: Double(depth) * 0.085 + (depth > 0 ? Double(index % 3) * 0.07 : 0))
                let next = chain + [child]
                result.append(
                    Sector(
                        item: Match(chain: next), start: angle, end: angle + span, inner: radii[depth],
                        outer: radii[depth + 1], color: color))
                draw(child, chain: next, from: angle, to: angle + span, rank: group)
                angle += span
            }
        }
        draw(root, chain: [], from: 0, to: 2 * .pi, rank: 0)
        return result
    }
}

struct DiskMap: View {
    @EnvironmentObject var model: Explorer
    let root: DiskNode
    @State private var sectors = [Sector]()
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let radius = side / 2
            let active = model.hover
            ZStack {
                Canvas { context, _ in
                    // The muted track includes items below angular resolution.
                    let track = CGRect(
                        x: center.x - radius * 0.494, y: center.y - radius * 0.494,
                        width: radius * 0.988, height: radius * 0.988)
                    context.stroke(
                        Path(ellipseIn: track), with: .color(.white.opacity(0.065)),
                        lineWidth: radius * 0.192 - 2.5)
                    for sector in sectors {
                        let r = (sector.outer + sector.inner) * radius / 2
                        let gap = min(1.35 / r, (sector.end - sector.start) * 0.25)
                        var arc = Path()
                        arc.addArc(
                            center: center, radius: r, startAngle: .radians(sector.start - .pi / 2 + gap),
                            endAngle: .radians(sector.end - .pi / 2 - gap), clockwise: false)
                        let selected = active?.node === sector.item.node
                        let related = active == nil || active?.chain.first === sector.item.chain.first
                        let color = selected ? sector.color.mix(with: .white, by: 0.3) : sector.color
                        context.opacity = related ? 1 : 0.43
                        context.stroke(
                            arc,
                            with: .linearGradient(
                                Gradient(colors: [
                                    color.mix(with: .white, by: 0.15), color,
                                    color.mix(with: .black, by: 0.16),
                                ]), startPoint: .zero, endPoint: CGPoint(x: side, y: side)),
                            lineWidth: (sector.outer - sector.inner) * radius - (selected ? 0 : 2.5))
                    }
                }
                .shadow(color: .blue.opacity(0.18), radius: 9)
                VStack(spacing: 5) {
                    Image(
                        systemName: active == nil
                            ? (model.path.count > 1 ? "arrow.up" : "internaldrive.fill")
                            : (active!.node.isDirectory ? "folder.fill" : "doc.fill")
                    )
                    .font(.system(size: side * 0.049)).foregroundStyle(Color.ice)
                    Text(sizeText(active?.node.bytes ?? root.bytes))
                        .font(.system(size: side * 0.065, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.52)
                    Text(active?.node.name ?? "Scanned")
                        .font(.system(size: max(12, side * 0.03), weight: .medium)).foregroundStyle(
                            Color.quiet
                        )
                        .truncationMode(.middle)
                    if let active {
                        Text(percent(active.node.bytes, root.bytes)).font(.caption).foregroundStyle(Color.ice)
                    }
                }.lineLimit(1).frame(width: side * 0.33)
            }
            .overlay {
                MapInput { point, click in
                    let match = point.flatMap { hit($0, center, radius) }
                    if click, let point {
                        if let match {
                            model.select(match)
                        } else if hypot(point.x - center.x, point.y - center.y) < radius * 0.398 {
                            model.back()
                        }
                    } else if match?.node !== model.hover?.node {
                        model.hover = match
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "Disk map, \(sizeText(root.bytes)) scanned. Browse the same items in the list.")
        }
        .onChange(of: ObjectIdentifier(root), initial: true) { sectors = Sector.map(root) }
    }
    private func hit(_ p: CGPoint, _ c: CGPoint, _ radius: Double) -> Match? {
        let distance = hypot(p.x - c.x, p.y - c.y) / radius
        var angle = atan2(p.x - c.x, c.y - p.y)
        if angle < 0 { angle += 2 * .pi }
        return sectors.first {
            distance >= $0.inner && distance < $0.outer && angle >= $0.start && angle < $0.end
        }?.item
    }
}

// Keep the hit surface fixed while hover labels and canvas strokes change.
private struct MapInput: NSViewRepresentable {
    let handle: (CGPoint?, Bool) -> Void
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: view, userInfo: nil))
        return view
    }
    func updateNSView(_ view: Surface, context: Context) { view.handle = handle }

    final class Surface: NSView {
        var handle: ((CGPoint?, Bool) -> Void)?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            handle?(convert(event.locationInWindow, from: nil), true)
        }
        override func mouseMoved(with event: NSEvent) {
            handle?(convert(event.locationInWindow, from: nil), false)
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseExited(with event: NSEvent) { handle?(nil, false) }
    }
}
