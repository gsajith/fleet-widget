import FleetCore
import Foundation
import Testing

struct PanelTests {
    @Test(arguments: ["Studio Laptop", "A&B=C? #1/2 100% +", "Zoë's Büro 🖥️", nil])
    func theLinkCarriesTheMachine(name: String?) throws {
        #expect(PanelLink(url: PanelLink(machine: name).url) == PanelLink(machine: name))
    }

    @Test(arguments: ["https://panel?machine=x", "fleetwidget://quit", "file:///tmp/panel"])
    func anotherLinkIsNoPanelLink(link: String) throws {
        #expect(PanelLink(url: try #require(URL(string: link))) == nil)
    }

    @Test func aWidgetLinksToTheMachineItShows() {
        let pc = Snapshot.demo().machines[1]
        #expect(PanelLink(from: .machine(pc)) == PanelLink(machine: pc.name))
        #expect(PanelLink(from: .none) == PanelLink(machine: nil))
        #expect(PanelLink(from: .removed(name: "Gone")) == PanelLink(machine: nil))
    }

    @Test func theClickedMachineComesFirstAndNoneIsLost() {
        let snapshot = Snapshot.demo()
        #expect(snapshot.machines(startingWith: "Attic PC").map(\.name) == ["Attic PC", "Studio Laptop", "Garage PC"])
        #expect(snapshot.machines(startingWith: "Gone").map(\.name) == ["Studio Laptop", "Attic PC", "Garage PC"])
        #expect(snapshot.machines(startingWith: nil).map(\.name) == ["Studio Laptop", "Attic PC", "Garage PC"])
    }

    /// The second display sits to the left of the first and lower, so its coordinates are negative.
    @Test(arguments: [CGRect(x: 0, y: 80, width: 1512, height: 870), CGRect(x: -1920, y: -300, width: 1920, height: 1050)])
    func thePanelStaysInsideTheVisibleScreen(screen: CGRect) {
        for count in 1...8 {
            let layout = PanelLayout(machines: count)
            for x in [screen.minX, screen.midX, screen.maxX] {
                for y in [screen.minY, screen.midY, screen.maxY] {
                    #expect(screen.contains(layout.frame(near: CGPoint(x: x, y: y), in: screen)))
                }
            }
        }
    }

    @Test func thePanelOpensAroundTheClick() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let frame = PanelLayout(machines: 2).frame(near: CGPoint(x: 700, y: 450), in: screen)
        #expect(CGPoint(x: frame.midX, y: frame.midY) == CGPoint(x: 700, y: 450))
    }

    @Test func theCardsFillThePanelWithoutOverlapping() {
        for count in 1...8 {
            let layout = PanelLayout(machines: count)
            #expect(layout.cards.count == count)
            #expect(layout.cards.reduce(.null) { $0.union($1) } == CGRect(origin: .zero, size: layout.size))
            for (index, card) in layout.cards.enumerated() {
                #expect(layout.cards.dropFirst(index + 1).allSatisfy { !$0.intersects(card) })
            }
        }
    }

    @Test func twoSquaresShareAColumn() {
        #expect((1...5).map { PanelLayout(machines: $0).size.width } == [290, 466, 466, 642, 642])
    }
}
