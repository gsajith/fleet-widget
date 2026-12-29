import SwiftUI

/// The wing of Hermes, the messenger: filled while its process is up, and a faint outline while it is not.
/// The shape has to tell them apart, because the clear and tinted appearances of macOS draw everything
/// in one color.
struct HermesIcon: View {
    let running: Bool

    var body: some View {
        Group {
            if running {
                Self.wing.fill()
            } else {
                Self.wing.stroke(style: StrokeStyle(lineWidth: 1, lineJoin: .round)).opacity(0.55)
            }
        }
        .frame(width: 15, height: 12)
    }

    /// Three feathers, longest on top.
    private static let wing = Path { path in
        path.move(to: CGPoint(x: 0.8, y: 2.6))
        path.addCurve(to: CGPoint(x: 14.3, y: 0.8), control1: CGPoint(x: 4.5, y: 4), control2: CGPoint(x: 9.5, y: 3))
        path.addCurve(to: CGPoint(x: 10, y: 5), control1: CGPoint(x: 13.8, y: 3), control2: CGPoint(x: 12.3, y: 4.6))
        path.addLine(to: CGPoint(x: 12, y: 5.1))
        path.addCurve(to: CGPoint(x: 7.8, y: 8.2), control1: CGPoint(x: 11.2, y: 7), control2: CGPoint(x: 9.8, y: 8))
        path.addLine(to: CGPoint(x: 9.4, y: 8.6))
        path.addCurve(to: CGPoint(x: 0.8, y: 2.6), control1: CGPoint(x: 5.2, y: 12.6), control2: CGPoint(x: 0.4, y: 9.2))
        path.closeSubpath()
    }
}
