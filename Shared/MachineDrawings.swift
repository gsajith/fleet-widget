import FleetCore
import SwiftUI

// The machines, drawn for this repo as plain shapes. They copy no photo and no found artwork.
// Licence of the drawings: CC0 1.0, https://creativecommons.org/publicdomain/zero/1.0/

extension EnvironmentValues {
    /// Where the copies of the user's pictures are, when not in the app group folder. The screenshots have
    /// their own.
    @Entry var pictures: URL?
}

/// The user's own picture of a machine, or the drawing when there is none.
struct MachinePicture: View {
    let machine: Machine
    @Environment(\.pictures) private var folder

    var body: some View {
        // Only the app and its widget have the group folder, so nothing asks for it without need.
        if machine.picture != nil, let file = machine.pictureFile(in: folder ?? picturesFolder), let image = NSImage(contentsOf: file) {
            PhotoOnShadow(image: image)
        } else {
            MachineDrawing(kind: machine.kind)
        }
    }
}

/// A picture as large as its place allows, on the same ground shadow as the drawings.
private struct PhotoOnShadow: View {
    let image: NSImage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            .background {
                GeometryReader { place in
                    // Wider than the picture, and a third of it below its foot.
                    let width = place.size.width * 1.2, height = min(width * 0.14, 20)
                    Canvas { context, box in
                        context.drawShadow(
                            center: CGPoint(x: box.width / 2, y: box.height / 2), width: width, height: height,
                            opacity: MachineDrawing.shadow(in: scheme))
                    }
                    .frame(width: width, height: height)
                    .position(x: place.size.width / 2, y: place.size.height - height * 0.15)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The drawing of a machine. It fills the height it gets and stands on a soft shadow that falls
/// just below it.
struct MachineDrawing: View {
    let kind: Machine.Kind
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let size = kind == .laptop ? CGSize(width: 640, height: 377) : CGSize(width: 250, height: 377)
        Canvas { context, box in
            let unit = (box.height - Self.shadowRoom) / size.height
            context.translateBy(x: (box.width - size.width * unit) / 2, y: 0)
            context.scaleBy(x: unit, y: unit)
            switch kind {
            case .laptop: context.drawLaptop(shadow: Self.shadow(in: scheme))
            case .desktop: context.drawTower(shadow: Self.shadow(in: scheme))
            }
        }
        // The shadow hangs out of the frame, so it moves nothing around the picture.
        .padding(.bottom, -Self.shadowRoom)
        .accessibilityHidden(true)
    }

    private static let shadowRoom: CGFloat = 8
    /// The same shadow looks heavier on light glass.
    fileprivate static func shadow(in scheme: ColorScheme) -> Double { scheme == .dark ? 0.6 : 0.34 }
}

extension GraphicsContext {
    /// A dark laptop, open, seen from the front and a little above. 640 x 377 units.
    fileprivate func drawLaptop(shadow: Double) {
        drawShadow(center: CGPoint(x: 320, y: 375), width: 660, height: 44, opacity: shadow)

        // The lid: a black bezel in a thin metal edge that catches the light along its top.
        let lid = Path(
            roundedRect: CGRect(x: 69, y: 0, width: 502, height: 345),
            cornerRadii: .init(topLeading: 19, topTrailing: 19), style: .continuous)
        fill(lid, with: vertical([(0, 0.62), (0.05, 0.36), (1, 0.2)], from: 0, to: 345))
        let bezel = Path(
            roundedRect: CGRect(x: 71.5, y: 2.5, width: 497, height: 340),
            cornerRadii: .init(topLeading: 17, topTrailing: 17), style: .continuous)
        fill(bezel, with: .color(white: 0.02))

        let screen = CGRect(x: 78, y: 9, width: 484, height: 315)
        var glass = self
        glass.clip(
            to: Path(
                roundedRect: screen,
                cornerRadii: .init(topLeading: 11, bottomLeading: 2, bottomTrailing: 2, topTrailing: 11), style: .continuous))
        glass.drawSky(in: screen)
        fill(
            Path(
                roundedRect: CGRect(x: 293, y: 5, width: 54, height: 16),
                cornerRadii: .init(bottomLeading: 5, bottomTrailing: 5), style: .continuous),
            with: .color(white: 0.02))

        // The keyboard side, seen at a flat angle: dark at the hinge, lighter towards the front.
        fill(
            Path(corners: [(66, 337, 0), (574, 337, 0), (634, 356, 0), (6, 356, 0)]),
            with: vertical([(0, 0.04), (0.3, 0.11), (1, 0.22)], from: 337, to: 356))

        // The front edge, with a line of light along its top, and the notch for a finger.
        let front = Path(
            roundedRect: CGRect(x: 0, y: 354, width: 640, height: 22),
            cornerRadii: .init(topLeading: 5, bottomLeading: 14, bottomTrailing: 14, topTrailing: 5), style: .continuous)
        fill(front, with: vertical([(0, 0.56), (0.12, 0.38), (0.3, 0.24), (0.75, 0.15), (1, 0.06)], from: 354, to: 376))
        fill(
            Path(
                roundedRect: CGRect(x: 275, y: 354, width: 90, height: 8),
                cornerRadii: .init(bottomLeading: 7, bottomTrailing: 7), style: .continuous),
            with: horizontal([(0, 0.1), (0.1, 0.44), (0.9, 0.44), (1, 0.1)], from: 275, to: 365))
    }

    /// What the laptop's screen shows: a made-up hazy evening sky.
    private func drawSky(in screen: CGRect) {
        let sky = Gradient(colors: [
            Color(red: 0.13, green: 0.2, blue: 0.46), Color(red: 0.42, green: 0.38, blue: 0.7),
            Color(red: 0.9, green: 0.55, blue: 0.56), Color(red: 0.99, green: 0.8, blue: 0.58),
        ])
        fill(
            Path(screen),
            with: .linearGradient(
                sky, startPoint: CGPoint(x: screen.minX + 120, y: screen.minY), endPoint: CGPoint(x: screen.maxX - 120, y: screen.maxY)))
        let glow = Gradient(colors: [Color(red: 1, green: 0.93, blue: 0.78).opacity(0.75), .clear])
        fill(
            Path(screen),
            with: .radialGradient(glow, center: CGPoint(x: screen.maxX - 110, y: screen.maxY - 30), startRadius: 0, endRadius: 230))
    }

    /// A slim silver tower seen from its front corner. 250 x 377 units.
    fileprivate func drawTower(shadow: Double) {
        drawShadow(center: CGPoint(x: 130, y: 369), width: 300, height: 42, opacity: shadow)

        // The stand, a flat plate under the body.
        fill(
            Path(corners: [(0, 351, 2), (180, 370, 2), (250, 357, 2), (250, 362, 2), (180, 376, 2), (0, 357, 2)]),
            with: horizontal([(0, 0.34), (0.7, 0.5), (0.73, 0.62), (1, 0.42)], from: 0, to: 250))
        fill(Path(corners: [(14, 340, 0), (180, 355, 0), (238, 346, 0), (238, 355, 0), (180, 366, 0), (14, 350, 0)]), with: .color(white: 0.1))

        // The whole body in the light of its front frame. The side panel covers the rest of it.
        fill(
            Path(corners: [(8, 52, 10), (176, 2, 7), (242, 18, 13), (242, 347, 11), (178, 359, 4), (8, 343, 8)]),
            with: horizontal([(0, 0.95), (0.12, 0.8), (1, 0.62)], from: 176, to: 242))
        // The side panel: light falls off towards the back and towards the floor.
        let side = Path(corners: [(8, 52, 10), (175, 2, 3), (175, 358.6, 3), (8, 343, 8)])
        fill(side, with: horizontal([(0, 0.58), (0.15, 0.7), (1, 0.82)], from: 8, to: 175))
        fill(
            side,
            with: .linearGradient(
                Gradient(colors: [.clear, .black.opacity(0.18)]), startPoint: CGPoint(x: 0, y: 150), endPoint: CGPoint(x: 0, y: 355)))

        // Rows of holes. They follow the panel's slant and get closer towards the back.
        for column in 0..<17 {
            let across = pow(Double(column) / 16, 1.08)
            for row in 0..<11 {
                let down = Double(row) / 10
                let y = (75 - 42 * across) + (96 + 16 * across) * down
                let width = 3.4 + 1 * across
                fill(Path(ellipseIn: CGRect(x: 24 + 132 * across - width / 2, y: y - 2.6, width: width, height: 5.2)), with: .color(white: 0.2))
            }
        }

        // Dark cloth in the front frame.
        fill(
            Path(corners: [(185, 15, 4), (234, 27, 8), (234, 313, 4), (185, 320, 4)]),
            with: horizontal([(0, 0.34), (0.5, 0.26), (1, 0.19)], from: 185, to: 234))
        // The power button and two ports.
        fill(Path(ellipseIn: CGRect(x: 188, y: 330, width: 9, height: 12)), with: .color(white: 0.2))
        fill(Path(corners: [(204, 332.5, 1), (214, 331, 1), (214, 337, 1), (204, 338.5, 1)]), with: .color(white: 0.2))
        fill(Path(corners: [(220, 330, 1), (230, 328.5, 1), (230, 334.5, 1), (220, 336, 1)]), with: .color(white: 0.2))
    }

    /// Dark where the machine touches the ground, and gone at the edge.
    fileprivate func drawShadow(center: CGPoint, width: Double, height: Double, opacity: Double) {
        var ground = self
        ground.translateBy(x: center.x, y: center.y)
        ground.scaleBy(x: 1, y: height / width)
        let fade = Gradient(stops: [
            .init(color: .black.opacity(opacity), location: 0), .init(color: .black.opacity(opacity * 0.62), location: 0.55),
            .init(color: .black.opacity(opacity * 0.16), location: 0.82), .init(color: .clear, location: 1),
        ])
        ground.fill(
            Path(ellipseIn: CGRect(x: -width / 2, y: -width / 2, width: width, height: width)),
            with: .radialGradient(fade, center: .zero, startRadius: 0, endRadius: width / 2))
    }
}

/// Greys from top to bottom, as pairs of place and brightness.
private func vertical(_ stops: [(Double, Double)], from: Double, to: Double) -> GraphicsContext.Shading {
    .linearGradient(greys(stops), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
}

/// Greys from left to right, as pairs of place and brightness.
private func horizontal(_ stops: [(Double, Double)], from: Double, to: Double) -> GraphicsContext.Shading {
    .linearGradient(greys(stops), startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0))
}

private func greys(_ stops: [(Double, Double)]) -> Gradient {
    Gradient(stops: stops.map { .init(color: Color(white: $0.1), location: $0.0) })
}

extension GraphicsContext.Shading {
    fileprivate static func color(white: Double) -> Self { .color(Color(white: white)) }
}

extension Path {
    /// A closed shape through the corners, each rounded by its own radius.
    fileprivate init(corners: [(x: Double, y: Double, radius: Double)]) {
        self.init()
        let points = corners.map { CGPoint(x: $0.x, y: $0.y) }
        let last = points[points.count - 1]
        move(to: CGPoint(x: (last.x + points[0].x) / 2, y: (last.y + points[0].y) / 2))
        for index in points.indices {
            addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: corners[index].radius)
        }
        closeSubpath()
    }
}
