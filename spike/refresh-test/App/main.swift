import AppKit
import WidgetKit

// Usage: open -g RefreshTest.app --args -run <name> -interval <seconds>
// Writes a counter and asks for a widget reload on every tick, until it is quit.
let defaults = UserDefaults.standard // includes the launch arguments
let run = defaults.string(forKey: "run") ?? "manual"
let interval = max(1, defaults.integer(forKey: "interval"))

// Keeps App Nap from slowing the timer, and still lets the Mac sleep.
let activity = ProcessInfo.processInfo.beginActivity(
    options: .userInitiatedAllowingIdleSystemSleep, reason: "Refresh test")

// The counter carries on across launches, so each value belongs to one run.
var counter = Store.read()?.counter ?? 0

func tick() {
    counter += 1
    do {
        try Store.write(Sample(counter: counter, written: .now))
    } catch {
        Store.log(["write failed: \(error)"], to: "errors.log")
        return
    }
    let front = NSApp.isActive ? "foreground" : "background"
    Store.log([run, String(interval), String(counter), front], to: "requests.log")
    WidgetCenter.shared.reloadAllTimelines()
}

let app = NSApplication.shared
let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
timer.schedule(deadline: .now() + 1, repeating: .seconds(interval), leeway: .milliseconds(50))
timer.setEventHandler(handler: tick)
timer.resume()
app.run()
