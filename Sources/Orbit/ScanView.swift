import SwiftUI

struct ScanView: View {
    @EnvironmentObject var model: Explorer
    let count: Int
    let bytes: Int64
    let folder: String

    var body: some View {
        HStack(spacing: 32) {
            VStack(spacing: 18) {
                ZStack {

                    Tide()
                        .mask(
                            LinearGradient(
                                colors: [.clear, .white, .white, .clear], startPoint: .leading,
                                endPoint: .trailing)
                        )
                        .mask(
                            LinearGradient(
                                colors: [.white, .white, .white, .clear], startPoint: .top, endPoint: .bottom)
                        )
                    VStack(spacing: 9) {
                        Text("FOUND SO FAR").font(.system(size: 11, weight: .medium, design: .monospaced))
                            .tracking(2)
                        Text(sizeText(bytes)).font(.system(size: 38, weight: .medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.54).padding(.horizontal, 38)
                        Text("\(count.formatted()) items").monospacedDigit().foregroundStyle(Color.paper)
                    }.padding(.bottom, 40)
                }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 350, maxHeight: 350)
                TimelineView(.periodic(from: model.started, by: 1)) { tick in
                    let elapsed = max(0, Int(tick.date.timeIntervalSince(model.started)))
                    let idle = max(0, Int(tick.date.timeIntervalSince(model.lastActivity)))
                    VStack(spacing: 6) {
                        Text("Scanning · \(elapsed / 60)m \(elapsed % 60)s elapsed").fontWeight(.medium)
                        Text(
                            idle >= 3
                                ? "Last item counted \(idle)s ago"
                                : model.rate == 0 ? "Reading folders…" : "\(model.rate.formatted()) items/sec"
                        )
                        .foregroundStyle(Color.quiet)
                    }.monospacedDigit()
                }
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 15) {
                Text("Largest so far").font(.title2.weight(.medium))
                if model.leaders.isEmpty {
                    ProgressView("Reading folders…").controlSize(.small)
                } else {
                    ForEach(Array(model.leaders.enumerated()), id: \.element.name) { index, item in
                        VStack(spacing: 7) {
                            HStack {
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(sizeText(item.bytes)).monospacedDigit()
                            }
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.1))
                                Capsule().fill(Color.rank(index))
                                    .frame(
                                        width: geo.size.width * Double(item.bytes)
                                            / Double(max(1, model.leaders.first?.bytes ?? 1)))
                            }.frame(height: 5)
                        }
                    }
                }
                Text("Browse the results when the scan finishes.").foregroundStyle(Color.quiet)
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(rgb: 0x182e5e).opacity(0.35), in: .rect(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.1)))
        }
        Text(folder).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.quiet)
            .font(.system(size: 12, design: .monospaced)).padding(.horizontal, 16)
        Button("Stop Scan") { model.cancel() }.buttonStyle(ToolbarGlass()).keyboardShortcut(.cancelAction)
    }
}

// Motion signals activity. The level stays fixed because the final file count is unknown.
private struct Tide: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let phase =
                    timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 40) * .pi / 4
                let w = size.width
                for i in 0..<3 {
                    var wave = Path()
                    let layer = Double(i)
                    for step in 0...100 {
                        let t = Double(step) / 100
                        let y =
                            0.68 + layer * 0.05 + 0.047 * sin(6 * t + phase + layer * 1.7) + 0.012
                            * sin(11 * t - phase)
                        let point = CGPoint(x: w * t, y: w * y)
                        if step == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                    }
                    context.stroke(wave, with: .color(.crest.opacity(0.9)), lineWidth: 2)
                    wave.addLine(to: CGPoint(x: w, y: w))
                    wave.addLine(to: CGPoint(x: 0, y: w))
                    wave.closeSubpath()
                    context.fill(
                        wave,
                        with: .linearGradient(
                            Gradient(colors: [.cobalt, .deep]), startPoint: CGPoint(x: 0, y: w * 0.6),
                            endPoint: CGPoint(x: 0, y: w)))
                }
            }
        }.accessibilityHidden(true)
    }
}
