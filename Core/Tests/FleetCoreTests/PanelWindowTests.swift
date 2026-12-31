import AppKit
@testable import FleetCore
import Testing

// The app's real panel, drawn off screen. No widget is placed and the user's keyboard stays where it is.

private func snapshot(used: Int = 4) -> Snapshot {
    Snapshot(
        takenAt: Date(timeIntervalSince1970: 0),
        machines: ["Shed PC", "Attic Laptop"].map {
            Machine(name: $0, kind: .desktop, online: true, ram: Memory(used: used, installed: 16))
        })
}

/// Whether the card has grown to its full size. Its text and picture are read, without the margins.
@MainActor private func isLarge(_ machine: String, on off: OffScreenPanel) -> Bool {
    (off.frame(of: machine)?.width ?? 0) >= PanelLayout.large.width - 2 * CardSize.large.margin
}

/// Opened on the first machine, with the movement finished.
@MainActor private func opened() async throws -> OffScreenPanel {
    let off = OffScreenPanel()
    off.panel.snapshot = snapshot()
    off.panel.open(machine: "Shed PC")
    try #require(await off.reaches { off.window.isVisible && isLarge("Shed PC", on: off) })
    return off
}

@MainActor @Test func thePanelOpensOffScreenWithoutTheKeyboard() async throws {
    let off = try await opened()
    #expect(off.frame(of: "Attic Laptop") != nil && !isLarge("Attic Laptop", on: off))
    #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(off.window.frame) })
    off.click(try #require(off.frame(of: "Shed PC")))
    #expect(!off.window.isKeyWindow)
    #expect(!NSApp.isActive)
}

@MainActor @Test func escapeClosesThePanel() async throws {
    let off = try await opened()
    off.pressEscape()
    #expect(try await off.reaches { !off.window.isVisible })
}

@MainActor @Test func aClickElsewhereClosesThePanel() async throws {
    let off = try await opened()
    off.window.clickElsewhere?()
    #expect(try await off.reaches { !off.window.isVisible })
}

@MainActor @Test func aClickOnASquareMakesThatMachineLarge() async throws {
    let off = try await opened()
    off.click(try #require(off.frame(of: "Show Attic Laptop large")))
    #expect(try await off.reaches { isLarge("Attic Laptop", on: off) && !isLarge("Shed PC", on: off) })
    #expect(off.window.isVisible)
}

@MainActor @Test func newDataRedrawsTheOpenPanel() async throws {
    let off = try await opened()
    #expect(off.elements.contains { $0.label.contains("RAM 25 percent") })
    off.panel.snapshot = snapshot(used: 12)
    #expect(try await off.reaches { off.elements.contains { $0.label.contains("RAM 75 percent") } })
}

@MainActor @Test(arguments: ["Shed PC", "Attic Laptop"])
func aRightClickOnEveryCardOffersOpenAtLoginAndQuit(card: String) async throws {
    let off = try await opened()
    let frame = try #require(off.frame(of: card))
    off.click(frame, right: true)
    let menu = try #require(off.window.openedMenu)
    #expect(menu.items.map(\.title) == ["Open at login", "", "Quit Fleet Widget"])
    #expect(menu.items[2].action == #selector(NSApplication.terminate))

    off.window.openedMenu = nil
    off.click(frame, keys: .control)
    #expect(off.window.openedMenu === menu)
}

@MainActor @Test func aPlainClickOpensNoMenu() async throws {
    let off = try await opened()
    off.click(try #require(off.frame(of: "Shed PC")))
    #expect(off.window.openedMenu == nil)
}

@MainActor @Test func voiceOverFindsTheMenuOnEveryCard() async throws {
    let off = try await opened()
    for card in ["Shed PC", "Attic Laptop"] {
        let actions = off.elements.first { $0.label.hasPrefix(card) }?.actions
        #expect(Set(actions ?? []) == ["Open at login", "Quit Fleet Widget"])
    }
}

/// VoiceOver's list of actions has no checkmark, so the name says it.
@MainActor @Test func theMenuShowsWhatMacOSReports() {
    // Sends the action of a chosen entry.
    _ = NSApplication.shared
    let item = FakeLoginItem()
    let menu = PanelMenu(openAtLogin: OpenAtLogin(item: item, defaults: MemoryDefaults()))
    #expect(menu.actions == ["Open at login", "Quit Fleet Widget"])
    #expect(menu.menu.items[0].state == .off)
    menu.perform(action: "Open at login")
    #expect(item.status == .on)
    #expect(menu.actions == ["Open at login, on", "Quit Fleet Widget"])
    #expect(menu.menu.items[0].state == .on)
    item.status = .needsApproval
    #expect(menu.actions == ["Allow Open at login in System Settings…", "Quit Fleet Widget"])
    #expect(menu.menu.items[0].state == .off)
}

@MainActor @Test func theLargeCardListsEveryAgentAndTheSquaresNone() async throws {
    let off = OffScreenPanel()
    var machines = snapshot().machines
    for index in 0..<2 {
        machines[index].agents = 30
        machines[index].agentList = (0..<30).map { Agent(name: "\(machines[index].name) agent \($0)", seconds: $0 == 7 ? nil : 84 * 60) }
        machines[index].diskFreeGB = 412
    }
    off.panel.snapshot = Snapshot(takenAt: Date(timeIntervalSince1970: 0), machines: machines)
    off.panel.open(machine: "Shed PC")
    try #require(await off.reaches { off.window.isVisible && isLarge("Shed PC", on: off) })
    let labels = off.elements.map(\.label)
    #expect(labels.contains { $0.contains("Disk free") && $0.contains("412 GB") })
    #expect(labels.count { $0.hasPrefix("Shed PC agent") } == 30)
    #expect(labels.count { $0.hasPrefix("Attic Laptop agent") } == 0)
    // Its time is read with the name, and one without a time has only the name.
    #expect(labels.contains("Shed PC agent 6, 1.4 hours") && labels.contains("Shed PC agent 7"))
}
