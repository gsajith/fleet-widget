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
