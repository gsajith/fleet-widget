// Prints "<window id> <percent covered by app windows>" for the placed widget with the given name.
import CoreGraphics
import Foundation

let name = CommandLine.arguments[1]
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w["kCGWindowBounds"] as! CFDictionary)! }

guard let widget = windows.first(where: {
    $0["kCGWindowOwnerName"] as? String == "Notification Center" && $0["kCGWindowName"] as? String == name
}) else { exit(1) }

let frame = rect(widget)
let apps = windows.filter { $0["kCGWindowLayer"] as? Int == 0 && ($0["kCGWindowAlpha"] as? Double ?? 1) > 0 }.map(rect)
let steps = 20
var covered = 0
for x in 0..<steps {
    for y in 0..<steps {
        let point = CGPoint(x: frame.minX + frame.width * (CGFloat(x) + 0.5) / CGFloat(steps),
                            y: frame.minY + frame.height * (CGFloat(y) + 0.5) / CGFloat(steps))
        if apps.contains(where: { $0.contains(point) }) { covered += 1 }
    }
}
print(widget["kCGWindowNumber"]!, covered * 100 / (steps * steps))
