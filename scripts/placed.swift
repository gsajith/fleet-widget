// Prints where Fleet Widget is placed and what VoiceOver reads there. Only reads.
// Usage: swift scripts/placed.swift [desktop] [notification-center]
// Exits 1 when a place named on the command line has no Fleet Widget, 2 when it cannot tell.
// The terminal needs the Accessibility permission. The output holds this Mac's name.
import AppKit
import ApplicationServices

let appID = "dev.fleetwidget.app"
let places = ["desktop", "notification-center"]

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let wanted = CommandLine.arguments.dropFirst()
if let unknown = wanted.first(where: { !places.contains($0) }) {
    stop("Unknown place \"\(unknown)\". Use \(places.joined(separator: " or ")).")
}

func plist(_ data: Data?) -> [String: Any]? {
    data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
}

// Notification Center saves every placed widget, and separately the layout of those on the desktop.
// A widget missing from that layout is in Notification Center itself.
let unreadable = "Cannot read the list of placed widgets. macOS may keep it in another form now."
let store = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: "Library/Containers/com.apple.notificationcenterui/Data/Library/Preferences/com.apple.notificationcenterui.plist")
guard let widgets = plist(try? Data(contentsOf: store))?["widgets"] as? [String: Any],
    let instances = widgets["instances"] as? [Data],
    let desktopLayout = widgets["DesktopWidgetPlacementStorage"] as? Data
else { stop(unreadable) }

var count: [String: Int] = [:]
for data in instances {
    guard let instance = plist(data), let id = instance["uuid"] as? String,
        let objects = plist(instance["widget"] as? Data)?["$objects"] as? [Any]
    else { stop(unreadable) }
    guard objects.contains(where: { $0 as? String == appID }) else { continue }
    count[desktopLayout.range(of: Data(id.utf8)) == nil ? places[1] : places[0], default: 0] += 1
}

// What VoiceOver reads. A widget on the desktop is a window of its own.
guard AXIsProcessTrusted() else {
    stop("Allow this terminal under System Settings, Privacy & Security, Accessibility.")
}
func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}
var spoken: [String: [String]] = [:]
func read(_ element: AXUIElement, in place: String, insideWidget: Bool) {
    let identifier = attribute(element, kAXIdentifierAttribute) as? String ?? ""
    let isWidget = identifier.hasPrefix("widget-local:\(appID):")
    if insideWidget {
        let text = [kAXDescriptionAttribute, kAXValueAttribute]
            .lazy.compactMap { attribute(element, $0) as? String }.first { !$0.isEmpty }
        if let text { spoken[place, default: []].append(text) }
    }
    for child in children(element) { read(child, in: place, insideWidget: insideWidget || isWidget) }
}
for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui") {
    for window in children(AXUIElementCreateApplication(app.processIdentifier)) {
        let isDesktop = attribute(window, kAXTitleAttribute) as? String == "Fleet Widget"
        read(window, in: isDesktop ? places[0] : places[1], insideWidget: false)
    }
}

for place in places {
    guard let placed = count[place] else {
        print("\(place): not placed")
        continue
    }
    print("\(place): \(placed) placed")
    for text in spoken[place] ?? [] { print("  VoiceOver: \(text)") }
    if spoken[place] == nil { print("  VoiceOver: nothing to read. Notification Center must be open for that.") }
}
exit(wanted.allSatisfy { count[$0] != nil } ? 0 : 1)
