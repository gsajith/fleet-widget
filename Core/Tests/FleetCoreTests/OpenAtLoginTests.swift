import Foundation
import Testing

@testable import FleetCore

/// Stands in for macOS.
final class FakeLoginItem: LoginItem {
    var status = LoginItemStatus.off
    /// What macOS answers to a registration. Nil makes it fail.
    var answer: LoginItemStatus? = .on
    private(set) var registrations = 0

    func register() throws {
        registrations += 1
        guard let answer else { throw CocoaError(.featureUnsupported) }
        status = answer
        // macOS reports an error as well when the user has to approve.
        if answer == .needsApproval { throw CocoaError(.userCancelled) }
    }

    func unregister() throws { status = .off }
}

/// Stands in for the preferences file, so that a test run leaves none behind.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Bool] = [:]

    override func bool(forKey key: String) -> Bool { values[key] ?? false }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

struct OpenAtLoginTests {
    private let item = FakeLoginItem()
    private let defaults = MemoryDefaults()
    private var openAtLogin: OpenAtLogin { OpenAtLogin(item: item, defaults: defaults) }

    @Test func theFirstRunTurnsItOn() throws {
        try openAtLogin.turnOnAtFirstRun()
        #expect(openAtLogin.status == .on)
    }

    /// Turned off in the menu or in System Settings, it stays off after a restart of the app.
    @Test func onlyTheFirstRunTurnsItOn() throws {
        try openAtLogin.turnOnAtFirstRun()
        try openAtLogin.toggle()
        try openAtLogin.turnOnAtFirstRun()
        #expect(openAtLogin.status == .off)
        #expect(item.registrations == 1)
    }

    @Test func aFirstRunThatFailedIsTriedAgain() throws {
        item.answer = nil
        #expect(throws: (any Error).self) { try openAtLogin.turnOnAtFirstRun() }
        item.answer = .on
        try openAtLogin.turnOnAtFirstRun()
        #expect(openAtLogin.status == .on)
    }

    @Test func theMenuDecidesAfterAFirstRunThatFailed() throws {
        item.answer = nil
        #expect(throws: (any Error).self) { try openAtLogin.turnOnAtFirstRun() }
        item.answer = .on
        try openAtLogin.toggle()
        try openAtLogin.toggle()
        try openAtLogin.turnOnAtFirstRun()
        #expect(openAtLogin.status == .off)
    }

    @Test func aFirstRunThatNeedsApprovalIsNotTriedAgain() throws {
        item.answer = .needsApproval
        try openAtLogin.turnOnAtFirstRun()
        try openAtLogin.turnOnAtFirstRun()
        #expect(item.registrations == 1)
    }

    @Test func theCheckmarkIsTheSystemsStatus() throws {
        try openAtLogin.turnOnAtFirstRun()
        // Turned off in System Settings.
        item.status = .needsApproval
        #expect(openAtLogin.status == .needsApproval)
    }

    @Test func aClickTurnsItOnAndOff() throws {
        #expect(try openAtLogin.toggle() == .on)
        #expect(try openAtLogin.toggle() == .off)
    }

    @Test func aClickThatNeedsApprovalSaysSo() throws {
        item.answer = .needsApproval
        #expect(try openAtLogin.toggle() == .needsApproval)
        // Only System Settings can approve, so another click asks macOS for nothing.
        #expect(try openAtLogin.toggle() == .needsApproval)
        #expect(item.registrations == 1)
    }
}
