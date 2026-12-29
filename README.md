# Fleet Widget

A small macOS widget that shows how one of your machines is doing: its name, whether it is online, the
number of open Claude Code and Codex sessions, its installed RAM and the share in use. Hermes, an assistant that
works in the background, can count as one more. Add the widget once for
each machine. It reads the Mac it runs on, and Windows PCs over SSH. A PC with its own GPU memory also
shows that as VRAM.

The line under each figure is the last hour, a point per minute. It survives a restart of the app.
Minutes without a reading, such as while the Mac sleeps, leave a gap.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/widget-dark.png">
  <img src="docs/screenshots/widget-light.png" width="344" alt="Two widgets in demo mode, each showing a made-up machine">
</picture>

A click on a widget opens a floating panel: a large card for that machine and a small one for each other
machine. A click on a small card makes it the large one. The numbers change with every reading. Escape or a click anywhere else closes it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/panel-dark.png">
  <img src="docs/screenshots/panel-light.png" width="466" alt="The panel in demo mode, with a large card for one made-up machine and a small one for another">
</picture>

A background app with no Dock icon and no menu bar item reads the machines every 5 seconds and saves the
result for the widget, then asks the widget to reload, so its numbers are about 5 seconds old. That
pace was measured on one Mac in [issue #13](https://github.com/gsajith/fleet-widget/issues/13). If the
app stops, the widget says after a minute how old its numbers are, and after two it turns grey.

## Build and run

You need macOS 26, Xcode 27 and an "Apple Development" signing certificate, which Xcode creates
under Settings, Accounts.

1. `cp Local.example.xcconfig Local.xcconfig`, then put your team identifier in it. Git ignores it.
2. `./run.sh` builds the app, installs it in `~/Applications` and starts it.
3. Right-click the desktop, choose Edit Widgets, and add Fleet Widget. It shows this Mac.
4. For another machine, add it again, right-click it, choose Edit "Fleet Widget" and pick the machine.

### Add a Windows PC

The PC needs Windows' own OpenSSH server, and `ssh <alias>` has to work from your Mac's terminal without
asking for a password. By default Windows refuses the readings this app needs to a standard account over
SSH, so the login is normally an administrator. To have agents in WSL counted, it has to be the account that
runs them: WSL shows an account only its own distributions. An administrator's SSH session is elevated, so
the commands this app runs inside WSL run from an elevated session.

1. `mkdir -p ~/Library/Application\ Support/FleetWidget`
2. `cp config.example.json ~/Library/Application\ Support/FleetWidget/config.json`, then edit it.
3. `pkill -x FleetWidget; open -g ~/Applications/FleetWidget.app`, because the app reads the file when it
   starts.

| Field | What it holds |
|---|---|
| `thisMac.name` | Shown in place of the computer name. Optional |
| `thisMac.hermes`, `machines[].hermes` | Text in the name or command line of that machine's Hermes process, in upper or lower case. All processes that hold it count as one agent, with what they started, so pick a text that no other process has. On a PC it is looked for in Windows, not inside WSL. Optional |
| `machines[].ssh` | A host alias from your `~/.ssh/config`, which keeps the address and user name |
| `machines[].name` | Shown on the card. Optional, the alias without it |
| `agents` | The program names that count as an agent, on every machine. Optional, `["claude", "codex"]` without it |

Each name is used once: a widget remembers its machine by name, so pick the machine again after a
rename. When the file has a mistake, every widget says which field to fix. The file stays outside the
checkout. Git also ignores a `local/` folder.

The app keeps one SSH connection to each PC open. It sends a PowerShell script through standard input,
which reads the PC's memory and GPU memory every 5 seconds and its processes every 30, and writes nothing
there. It looks inside the WSL 2 distributions that are running and leaves a stopped one stopped. When WSL
does not answer, the card shows no agent count. The script ends when the
connection does, and the connection ends when the app does. A PC that gave no sample for 30 seconds
turns grey and says when it was last seen. The app keeps trying it, and waits at most 60 seconds after
a failed try.

### Use your own pictures

1. `mkdir -p ~/Library/Application\ Support/FleetWidget/Pictures`
2. Put a PNG, JPEG or HEIC there, named after the machine as its widget shows it, such as `Attic PC.png`.

It shows within about 10 seconds, with no restart. Remove the file and the drawing comes back, which is
also what a file that cannot be read gives. A picture with a clear background looks best. Any size works:
the widget gets a copy of at most 640 pixels and under 200 KB. The clear and tinted looks of macOS show a
symbol instead.

`./run.sh demo` shows made-up machines instead.

## Open at login and Quit

Right-click or Control-click the panel for both. VoiceOver lists them as actions on the panel's cards.

- **Open at login** is turned on the first time the app runs. The checkmark is what macOS reports, so
  turning it off under Login Items in System Settings turns it off here too. macOS then only lets you
  turn it on again there, and the entry in the menu takes you to that page.
- **Quit Fleet Widget** stops the app and its SSH connections, also with Command-Q while the panel is open. The
  widgets turn grey after two minutes. A click on one starts the app again.

## Remove it

1. Turn off Open at login in the panel's right-click menu, then choose Quit Fleet Widget.
2. Remove the widgets: right-click each one and choose Remove Widget.
3. Delete the app, your config, your pictures and its data. `ABCDE12345` stands for your team identifier.

```sh
rm -rf ~/Applications/FleetWidget.app
rm -rf ~/Library/Group\ Containers/ABCDE12345.dev.fleetwidget.shared
rm -rf ~/Library/Application\ Support/FleetWidget
rm -rf ~/Library/Containers/dev.fleetwidget.app.widget
defaults delete dev.fleetwidget.app
```

## Preview copies

`./run.sh preview` installs a second app, Fleet Widget Preview, with made-up machines and its own data,
and leaves the real one alone. `./run.sh preview 25` names the copy and its data after that suffix, and
without one it takes the number the branch name starts with. The first time, add that widget to the desktop and run the command
again: it says "ready" once a placed widget of the copy shows the new build. It reads the widget's VoiceOver text, not its pixels, which needs the
Accessibility permission for your terminal. A widget in Notification Center can only be read while it
is open. `./run.sh preview --remove` removes the copy, its data and its login item.
A copy turns on Open at login only from its panel's menu, or when started with `-firstRun YES`.
`./run.sh preview --snapshot <file>` shows the machines of a saved snapshot in place of the made-up
ones, such as a short line or a gap. A snapshot is the `snapshot.json` the app keeps in its group
container. `--once` saves one time and quits the copy, so the widget can be watched as its numbers get
old and turn grey. A click on the widget then starts the copy again with the made-up machines.
`./run.sh preview --stop` quits the copy. A square of a copy with a suffix shows it in its corner.
`./run.sh preview --panel` opens the copy's panel at the pointer, without a widget.
`swift scripts/placed.swift --app dev.fleetwidget.preview25` says where the widgets of a copy are placed.
Demo pictures show layout and text only: glass is judged on a placed widget.

## Work on it

- `swift test --package-path Core` runs the tests. Those that run the PC's script need PowerShell 7, as
  `pwsh` on the `PATH` or in `build/pwsh`: `brew install powershell`. Without it they are skipped, and
  the last line of the output says so.
  `OffScreenPanel.swift` there draws the real panel beside your screens, without taking the keyboard, and
  `--filter PanelWindowTests` runs only its tests.
- `~/Applications/FleetWidget.app/Contents/MacOS/FleetWidget -screenshots <folder>` draws demo
  widgets and the panel to PNG files, in light and dark. With `-snapshot <file>` it draws that file.
- `swift scripts/placed.swift desktop notification-center` checks that the widget is placed there.
- `scripts/check-ram.py` checks the app's RAM figure against Activity Monitor, open on its Memory tab.

### Workers

Run `scripts/cleanup.sh` in your worktree before you report a clean Mac. It lists what the worktree left:
registered apps and widgets, preview copies, the data of preview and live copies, and processes.
`scripts/cleanup.sh --remove` removes them. It leaves the real app and its data alone. It knows the
copies by what is in `build/`, so keep that folder until it has run.

`scripts/cleanup.sh --stale` lists registrations whose build folder is gone, such as from a removed
worktree, and `--stale --remove` unregisters them.

| Folder | What it holds |
|---|---|
| `Core` | A Swift package with no UI: reads the machine and sets the pace |
| `App` | The background app: runs the core, saves the snapshot and shows the panel |
| `Widget` | The widget extension: picks one machine from the snapshot |
| `Shared` | The view, the machine drawings and the location of the saved files, used by both |
| `Glass` | A hand-written declaration of the WidgetKit call for the glass background |

The glass background uses a WidgetKit call that Apple does not document, so a macOS update can remove
it. The widget checks for the call when it starts, and falls back to the plain opaque background.

The laptop and the tower are drawn in code, in `Shared/MachineDrawings.swift`. They were made for this
repo and copy no photo or found artwork. The drawings are free for any use under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
