// Prints where Fleet Widget is placed and what VoiceOver reads there. Only reads.
// Usage: swift scripts/placed.swift [desktop] [notification-center]
//        swift scripts/placed.swift --drew <app identifier> <stamp>
// --drew looks for a placed widget of that app whose VoiceOver text holds the stamp, for up to 60
// seconds. It exits 0 when one does, 1 when a placed widget does not, 3 when none is placed and 4 when
// the only ones are in Notification Center and have nothing to read. It reads text only, so it cannot
// see colors, glass, layout or pictures.
// Exits 1 when a place named on the command line has no Fleet Widget, 2 when it cannot tell.
// The terminal needs the Accessibility permission. The output holds this Mac's name.
import AppKit
import ApplicationServices

let arguments = Array(CommandLine.arguments.dropFirst())
let drew = arguments.first == "--drew" ? (app: arguments.dropFirst().first ?? "", stamp: arguments.last ?? "") : nil
let appID = drew?.app ?? "dev.fleetwidget.app"
let places = ["desktop", "notification-center"]

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

if drew != nil && arguments.count != 3 { stop("Usage: swift scripts/placed.swift --drew <app identifier> <stamp>") }
let wanted = drew == nil ? arguments : []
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

func placedWidgets() -> [String: Int] {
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
func read(_ element: AXUIElement, in place: String, insideWidget: Bool, into spoken: inout [String: [String]]) {
    let identifier = attribute(element, kAXIdentifierAttribute) as? String ?? ""
    let isWidget = identifier.hasPrefix("widget-local:\(appID):")
    if insideWidget {
        let text = [kAXDescriptionAttribute, kAXValueAttribute]
            .lazy.compactMap { attribute(element, $0) as? String }.first { !$0.isEmpty }
        if let text { spoken[place, default: []].append(text) }
    }
    for child in children(element) { read(child, in: place, insideWidget: insideWidget || isWidget, into: &spoken) }
}
func readSpoken() -> [String: [String]] {
    var spoken: [String: [String]] = [:]
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui") {
        for window in children(AXUIElementCreateApplication(app.processIdentifier)) {
            let isDesktop = attribute(window, kAXTitleAttribute) as? String == "Fleet Widget"
            read(window, in: isDesktop ? places[0] : places[1], insideWidget: false, into: &spoken)
        }
    }
    return spoken
}

if let drew {
    if placedWidgets().isEmpty && readSpoken().isEmpty {
        print("No widget of this copy is placed.")
        exit(3)
    }
    let end = Date.now + 60
    var texts: [String]
    repeat {
        texts = readSpoken().values.flatMap { $0 }
        if texts.contains(where: { $0.contains(drew.stamp) }) {
            print("Drawn: a placed widget shows this build.")
            exit(0)
        }
        Thread.sleep(forTimeInterval: 2)
    } while Date.now < end
    if texts.isEmpty && placedWidgets()[places[0]] == nil {
        print("Cannot check: the widget in Notification Center has no text to read. Open Notification Center.")
        exit(4)
    }
    let why = texts.isEmpty ? "The placed widget has no text to read." : "The placed widget still shows something older."
    FileHandle.standardError.write(Data("Not drawn: \(why)\n".utf8))
    exit(1)
}

let count = placedWidgets()
let spoken = readSpoken()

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
