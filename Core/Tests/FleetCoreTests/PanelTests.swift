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
        #expect(snapshot.machines(startingWith: "Attic PC").map(\.name) == ["Attic PC", "Studio Laptop"])
        #expect(snapshot.machines(startingWith: "Gone").map(\.name) == ["Studio Laptop", "Attic PC"])
        #expect(snapshot.machines(startingWith: nil).map(\.name) == ["Studio Laptop", "Attic PC"])
    }

    /// The second display sits to the left of the first and lower, so its coordinates are negative.
    @Test(arguments: [CGRect(x: 0, y: 80, width: 1512, height: 870), CGRect(x: -1920, y: -300, width: 1920, height: 1050)])
    func thePanelStaysInsideTheVisibleScreen(screen: CGRect) {
        for count in 1...6 {
            let layout = PanelLayout(cards: count, in: screen)
            for x in [screen.minX, screen.midX, screen.maxX] {
                for y in [screen.minY, screen.midY, screen.maxY] {
                    #expect(screen.contains(layout.frame(near: CGPoint(x: x, y: y))))
                }
            }
        }
    }

    @Test func thePanelOpensAroundTheClick() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let frame = PanelLayout(cards: 2, in: screen).frame(near: CGPoint(x: 700, y: 450))
        #expect(CGPoint(x: frame.midX, y: frame.midY) == CGPoint(x: 700, y: 450))
    }

    @Test func cardsThatDoNotFitGoOnTheNextRow() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 900)
        #expect(PanelLayout(cards: 2, in: screen).columns == 2)
        #expect(PanelLayout(cards: 4, in: screen).columns == 3)
        #expect(PanelLayout(cards: 4, in: screen).rows == 2)
    }
}
