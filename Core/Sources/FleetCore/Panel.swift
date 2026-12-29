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

/// The panel's size and place: one large card with its details, then the squares of the other machines, two to a column.
public struct PanelLayout: Sendable {
    /// The size macOS gives a small widget.
    public static let square: CGFloat = 164
    public static let gap: CGFloat = 12
    /// The large card without its details: as tall as two squares and the gap between them.
    public static let large = CGSize(width: 290, height: 2 * square + gap)
    /// Each figure and each agent under the large card, the space between the two groups, and the space under them.
    public static let row: CGFloat = 24, detailGap: CGFloat = 12, margin: CGFloat = 20
    /// More agents than this scroll.
    private static let mostRows = 6

    public let size: CGSize
    /// Where each card goes, from the panel's top left corner. The large one comes first.
    public let cards: [CGRect]
    /// How tall the panel can be on its screen.
    private let room: CGFloat
    /// The panel's height with the machine that has the most to show as the large one.
    private let tallest: CGFloat

    public init(machines: [Machine], room: CGFloat = .infinity) {
        self.room = room
        let heights = machines.map { Self.height(of: $0, room: room) }
        let large = CGSize(width: Self.large.width, height: heights.first ?? Self.large.height)
        let step = Self.gap + Self.square
        cards = machines.indices.map { index in
            index == 0
                ? CGRect(origin: .zero, size: large)
                : CGRect(
                    x: Self.large.width + Self.gap + CGFloat((index - 1) / 2) * step, y: CGFloat((index - 1) % 2) * step,
                    width: Self.square, height: Self.square)
        }
        size = CGSize(width: large.width + CGFloat(machines.count / 2) * step, height: large.height)
        tallest = heights.max() ?? large.height
    }

    /// The height of a machine's list of agents. Half a row at its end shows that there are more.
    public func listHeight(of machine: Machine) -> CGFloat { Self.listHeight(of: machine, room: room) }

    private static func listHeight(of machine: Machine, room: CGFloat) -> CGFloat {
        guard let agents = machine.agents else { return 0 }
        // Without an agent or without their names, one line says so.
        let rows = max(machine.agentNames == nil ? 1 : agents, 1)
        let wanted = rows > mostRows ? (CGFloat(mostRows) + 0.5) * row : CGFloat(rows) * row
        return max(min(wanted, room - large.height - figuresHeight(of: machine) - margin), row)
    }

    private static func figuresHeight(of machine: Machine) -> CGFloat {
        let figures = CGFloat(machine.figures.count) * row
        return figures > 0 && machine.agents != nil ? figures + detailGap : figures
    }

    private static func height(of machine: Machine, room: CGFloat) -> CGFloat {
        let details = figuresHeight(of: machine) + listHeight(of: machine, room: room)
        return large.height + (details > 0 ? details + margin : 0)
    }

    /// The upper part of the large card is centered on the point and the details hang below, all moved inside the
    /// screen's visible part. The top edge stays when another machine becomes the large one.
    public func frame(near point: CGPoint, in screen: CGRect) -> CGRect {
        let top = min(max(point.y + Self.large.height / 2, screen.minY + tallest), screen.maxY)
        return CGRect(
            x: min(max(point.x - size.width / 2, screen.minX), screen.maxX - size.width), y: top - size.height,
            width: size.width, height: size.height)
    }
}
