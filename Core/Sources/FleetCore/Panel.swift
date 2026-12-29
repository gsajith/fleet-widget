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

/// The panel's size and place: cards in rows, as many beside each other as the screen takes.
public struct PanelLayout: Equatable, Sendable {
    public static let card = CGSize(width: 290, height: 324)
    public static let gap: CGFloat = 12

    public let columns: Int
    public let rows: Int
    private let screen: CGRect

    /// The screen's visible part, without the menu bar and the Dock.
    public init(cards: Int, in screen: CGRect) {
        self.screen = screen
        let fitting = Int((screen.width + Self.gap) / (Self.card.width + Self.gap))
        columns = max(1, min(cards, fitting))
        rows = (cards + columns - 1) / columns
    }

    /// Centered on the point, then moved inside the screen.
    public func frame(near point: CGPoint) -> CGRect {
        let width = CGFloat(columns) * (Self.card.width + Self.gap) - Self.gap
        let height = CGFloat(rows) * (Self.card.height + Self.gap) - Self.gap
        return CGRect(
            x: min(max(point.x - width / 2, screen.minX), screen.maxX - width),
            y: min(max(point.y - height / 2, screen.minY), screen.maxY - height),
            width: width, height: height)
    }
}
