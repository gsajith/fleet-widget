// Prints where Fleet Widget is placed and what VoiceOver reads there. Only reads.
// Usage: swift scripts/placed.swift [--app <app identifier>] [desktop] [notification-center]
//        swift scripts/placed.swift --drew <app identifier> <stamp> [reads.json]
// --drew waits up to 60 seconds for the VoiceOver text of every readable widget of that app to hold the
// stamp. It exits 0 when it does, 1 when a widget's does not, 3 when none is placed and 4 when the only
// ones are in Notification Center, which is closed. It reads text only, so it cannot
// see colors, glass, layout or pictures.
// With a reads file it decides from that and not from this Mac, without waiting. The tests use it.
// Exits 1 when a place named on the command line has no Fleet Widget, 2 when it cannot tell.
// The terminal needs the Accessibility permission. The output holds this Mac's name.
import AppKit
import ApplicationServices

var arguments = Array(CommandLine.arguments.dropFirst())
let drew = arguments.first == "--drew" && arguments.count > 2 ? (app: arguments[1], stamp: arguments[2]) : nil
var appID = drew?.app ?? "dev.fleetwidget.app"
if drew == nil && arguments.first == "--app" && arguments.count > 1 {
    appID = arguments[1]
    arguments.removeFirst(2)
}
let places = ["desktop", "notification-center"]

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

if arguments.first == "--drew" && !(3...4).contains(arguments.count) {
    stop("Usage: swift scripts/placed.swift --drew <app identifier> <stamp> [reads.json]")
}
let wanted = drew == nil ? arguments : []
if let unknown = wanted.first(where: { !places.contains($0) }) {
    stop("Unknown place \"\(unknown)\". Use \(places.joined(separator: " or ")).")
}

func plist(_ data: Data?) -> [String: Any]? {
    data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
}

/// One widget of the app that macOS shows now, with its texts. A closed Notification Center shows none.
struct Shown: Decodable {
    let place: String
    var texts: [String] = []
}
/// What a reads file holds: how many widgets are placed where, and what is shown.
struct Reads: Decodable {
    let placed: [String: Int]
    let shown: [Shown]
}
var reads: Reads?
if drew != nil && arguments.count == 4 {
    guard let data = FileManager.default.contents(atPath: arguments[3]),
        let decoded = try? JSONDecoder().decode(Reads.self, from: data)
    else { stop("Cannot read \(arguments[3]).") }
    reads = decoded
}

// Notification Center saves every placed widget, and separately the layout of those on the desktop.
// A widget missing from that layout is in Notification Center itself.
let unreadable = "Cannot read the list of placed widgets. macOS may keep it in another form now."
let store = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: "Library/Containers/com.apple.notificationcenterui/Data/Library/Preferences/com.apple.notificationcenterui.plist")
func savedWidgets() -> (instances: [Data], desktopLayout: Data) {
    guard let widgets = plist(try? Data(contentsOf: store))?["widgets"] as? [String: Any],
        let instances = widgets["instances"] as? [Data],
        let desktopLayout = widgets["DesktopWidgetPlacementStorage"] as? Data
    else { stop(unreadable) }
    return (instances, desktopLayout)
}

func placedWidgets() -> [String: Int] {
    if let reads { return reads.placed }
    let (instances, desktopLayout) = savedWidgets()
    var count: [String: Int] = [:]
    for data in instances {
        guard let instance = plist(data), let id = instance["uuid"] as? String,
            let objects = plist(instance["widget"] as? Data)?["$objects"] as? [Any]
        else { stop(unreadable) }
        guard objects.contains(where: { $0 as? String == appID }) else { continue }
        count[desktopLayout.range(of: Data(id.utf8)) == nil ? places[1] : places[0], default: 0] += 1
    }
    return count
}

// What VoiceOver reads. A widget on the desktop is a window of its own.
if reads == nil && !AXIsProcessTrusted() {
    // With no widget of the copy placed there is nothing to read, so the permission can wait.
    if drew != nil && placedWidgets().isEmpty {
        print("No widget of this copy is placed.")
        exit(3)
    }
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
func read(_ element: AXUIElement, in place: String, insideWidget: Bool, into shown: inout [Shown]) {
    let identifier = attribute(element, kAXIdentifierAttribute) as? String ?? ""
    let isWidget = !insideWidget && identifier.hasPrefix("widget-local:\(appID):")
    if isWidget { shown.append(Shown(place: place)) }
    if insideWidget {
        let text = [kAXDescriptionAttribute, kAXValueAttribute]
            .lazy.compactMap { attribute(element, $0) as? String }.first { !$0.isEmpty }
        if let text { shown[shown.count - 1].texts.append(text) }
    }
    for child in children(element) { read(child, in: place, insideWidget: insideWidget || isWidget, into: &shown) }
}
func readShown() -> [Shown] {
    if let reads { return reads.shown }
    var shown: [Shown] = []
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui") {
        for window in children(AXUIElementCreateApplication(app.processIdentifier)) {
            let isDesktop = attribute(window, kAXTitleAttribute) as? String == "Fleet Widget"
            read(window, in: isDesktop ? places[0] : places[1], insideWidget: false, into: &shown)
        }
    }
    return shown
}

if let drew {
    if placedWidgets().isEmpty && readShown().isEmpty {
        print("No widget of this copy is placed.")
        exit(3)
    }
    let end = Date.now + (reads == nil ? 60 : 0)
    var shown: [Shown]
    repeat {
        shown = readShown()
        if !shown.isEmpty && shown.allSatisfy({ $0.texts.contains { $0.contains(drew.stamp) } }) {
            print("Drawn: every readable widget of this copy shows this build.")
            exit(0)
        }
        Thread.sleep(forTimeInterval: 2)
    } while Date.now < end
    if shown.isEmpty && placedWidgets()[places[0]] == nil {
        print("Cannot check: Notification Center must be open to read the widget in it.")
        exit(4)
    }
    let why = shown.contains { !$0.texts.isEmpty }
        ? "A placed widget does not show this build." : "The placed widget has nothing to read."
    FileHandle.standardError.write(Data("Not drawn: \(why)\n".utf8))
    exit(1)
}

let count = placedWidgets()
let shown = readShown()
for place in places {
    guard let placed = count[place] else {
        print("\(place): not placed")
        continue
    }
    print("\(place): \(placed) placed")
    let texts = shown.filter { $0.place == place }.flatMap(\.texts)
    for text in texts { print("  VoiceOver: \(text)") }
    if texts.isEmpty { print("  VoiceOver: nothing to read. Notification Center must be open for that.") }
}
exit(wanted.allSatisfy { count[$0] != nil } ? 0 : 1)
