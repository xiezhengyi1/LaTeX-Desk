import SwiftUI

/// An indeterminate sweep clipped to ink lines; its height comes from the surrounding UI.
struct LoadingInk: View {
    let lineWidths: [CGFloat]
    let thickness: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { frame in
            Canvas { context, size in
                let spacing = (size.height - thickness) / CGFloat(max(1, lineWidths.count - 1))
                var ink = Path()
                for (i, width) in lineWidths.enumerated() {
                    let rect = CGRect(x: 0, y: CGFloat(i) * spacing, width: size.width * width, height: thickness)
                    ink.addRoundedRect(in: rect, cornerSize: CGSize(width: thickness / 2, height: thickness / 2))
                }
                context.fill(ink, with: .color(.primary.opacity(0.12)))
                guard !reduceMotion else { return }
                let phase = frame.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5
                let band = size.width * 0.55
                let start = phase * (size.width + band) - band
                context.fill(ink, with: .linearGradient(
                    Gradient(colors: [.clear, .primary.opacity(0.28), .clear]),
                    startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: start + band, y: 0)))
            }
        }
        .accessibilityHidden(true)
    }
}
