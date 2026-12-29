# Development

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
  `-picture <file>` is the image of the made-up machine that has its own picture.
- `scripts/header.sh` rebuilds the README header and `docs/social-preview.png` from fresh demo screenshots.
  Run it after a change to the look. It needs Google Chrome. `scripts/header.sh <photo>` shows that photo in place
  of the drawn PC, and so does a `local/header-pc.png`.
- `swift scripts/placed.swift desktop notification-center` checks that the widget is placed there.
- `scripts/check-ram.py` checks the app's RAM figure against Activity Monitor, open on its Memory tab.

### Workers

Run `scripts/cleanup.sh` in your worktree before you report a clean Mac. It lists what the worktree left:
registered apps and widgets, preview copies, the data of preview and live copies, and processes.
`scripts/cleanup.sh --remove` removes them. It leaves the real app and its data alone. It knows the
copies by what is in `build/`, so keep that folder until it has run. The apps built there remain, and
macOS registers them again, so delete `build/` once nothing else is left.

`scripts/cleanup.sh --stale` lists registrations whose build folder is gone, such as from a removed
worktree, and `--stale --remove` unregisters them.

| Folder | What it holds |
|---|---|
| `Core` | A Swift package with no UI: reads the machine and sets the pace |
| `App` | The background app: runs the core, saves the snapshot and shows the panel |
| `Widget` | The widget extension: picks one machine from the snapshot |
| `Shared` | The view, the machine drawings, the picker and the location of the saved files, used by both |
| `Glass` | A hand-written declaration of the WidgetKit call for the glass background |

The glass background uses a WidgetKit call that Apple does not document, so a macOS update can remove
it. The widget checks for the call when it starts, and falls back to the plain opaque background.
