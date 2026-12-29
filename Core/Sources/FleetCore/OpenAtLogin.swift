import Foundation
import ServiceManagement

public enum LoginItemStatus: Sendable {
    case on, off
    /// Turned off in System Settings, or not allowed there yet. Only the user can turn it on, and only there.
    case needsApproval
}

/// The app's entry under Login Items in System Settings.
public protocol LoginItem {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}

/// The real entry of the running app.
public struct SystemLoginItem: LoginItem {
    public init() {}

    public var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        // An app that never registered is "not found".
        default: .off
        }
    }

    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Turns Open at login on once, and after that only when asked. The status is always the system's own.
public struct OpenAtLogin {
    private let item: any LoginItem
    private let defaults: UserDefaults
    private let doneKey = "turnedOnOpenAtLogin"

    public init(item: any LoginItem, defaults: UserDefaults) {
        self.item = item
        self.defaults = defaults
    }

    public var status: LoginItemStatus { item.status }

    /// Does nothing after it worked once or the user chose in the gear. A failure is tried again at the next start.
    public func turnOnAtFirstRun() throws {
        guard !defaults.bool(forKey: doneKey) else { return }
        if item.status == .off { try register() }
        defaults.set(true, forKey: doneKey)
    }

    /// Returns the new status. When that is `.needsApproval`, the user has to go to System Settings.
    @discardableResult public func toggle() throws -> LoginItemStatus {
        switch item.status {
        case .on: try item.unregister()
        case .off: try register()
        case .needsApproval: break
        }
        // The user has chosen, so a first run that failed must not try again.
        defaults.set(true, forKey: doneKey)
        return item.status
    }

    /// macOS reports an error when it wants approval. The status tells that apart from a real failure.
    private func register() throws {
        do {
            try item.register()
        } catch {
            guard item.status == .needsApproval else { throw error }
        }
    }
}
