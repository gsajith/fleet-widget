import CoreGraphics
import Foundation

/// What a click on a widget passes to the app: open the panel for this machine.
public struct PanelLink: Equatable, Sendable {
    public var machine: String?

    public init(machine: String?) { self.machine = machine }

    /// For a widget that shows this. One without a machine opens the panel as it comes.
    public init(from reading: Reading) {
        if case .machine(let machine) = reading { self.machine = machine.name }
    }

    /// Nil for any other link.
    public init?(url: URL) {
        guard url.scheme == "fleetwidget", url.host() == "panel" else { return nil }
        machine = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "machine" }?.value
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "fleetwidget"
        parts.host = "panel"
        parts.queryItems = machine.map { [URLQueryItem(name: "machine", value: $0)] }
        return parts.url!
    }
}

extension Snapshot {
    /// Every machine, with the named one moved to the front.
    public func machines(startingWith name: String?) -> [Machine] {
        machines.filter { $0.name == name } + machines.filter { $0.name != name }
    }
}

/// The panel's size and place: one large card, then the squares of the other machines, two to a column.
public struct PanelLayout: Sendable {
    /// The size macOS gives a small widget.
    public static let square: CGFloat = 164
    public static let gap: CGFloat = 12
    /// As tall as two squares and the gap between them.
    public static let large = CGSize(width: 290, height: 2 * square + gap)

    public let size: CGSize
    /// Where each card goes, from the panel's top left corner. The large one comes first.
    public let cards: [CGRect]

    public init(machines: Int) {
        let step = Self.gap + Self.square
        cards = (0..<machines).map { index in
            index == 0
                ? CGRect(origin: .zero, size: Self.large)
                : CGRect(
                    x: Self.large.width + Self.gap + CGFloat((index - 1) / 2) * step, y: CGFloat((index - 1) % 2) * step,
                    width: Self.square, height: Self.square)
        }
        let columns = CGFloat(machines / 2)
        size = CGSize(width: Self.large.width + columns * step, height: Self.large.height)
    }

    /// Centered on the point, then moved inside the screen's visible part.
    public func frame(near point: CGPoint, in screen: CGRect) -> CGRect {
        CGRect(
            x: min(max(point.x - size.width / 2, screen.minX), screen.maxX - size.width),
            y: min(max(point.y - size.height / 2, screen.minY), screen.maxY - size.height),
            width: size.width, height: size.height)
    }
}
