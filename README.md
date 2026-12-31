# Fleet Widget

<picture>
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/header-narrow-dark.png">
  <source media="(max-width: 600px)" srcset="docs/header-narrow-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/header-dark.png">
  <img src="docs/header-light.png" alt="fleet-widget with its floating panel: glass squares, one per machine, each showing RAM, VRAM and open coding agent sessions.">
</picture>

fleet-widget is a macOS widget with one small glass square per machine.

- RAM with the last hour as a line, VRAM on a machine with its own GPU memory, and the number of open coding agent sessions.
- It reads this Mac, and other Macs, Linux machines and Windows PCs over SSH. Nothing is installed on them.
- Numbers are about 5 seconds old. Click a square for a larger live panel.
- There is no server, account or telemetry.

Point your coding agent at [AGENTS.md](AGENTS.md) and say "build this for me".

## How it works

Add the widget once for each machine. It counts open Claude Code and Codex sessions. Hermes, an assistant that
works in the background, can count as one more.

The line under each figure has a point per minute. It survives a restart of the app.
Minutes without a reading, such as while the Mac sleeps, leave a gap.

A click on a widget opens a floating panel: a large card for that machine and a small one for each other
machine. A click on a small card makes it the large one. The numbers change with every reading. Escape or a click anywhere else closes it.
The large card also has the RAM in use in GB, the free disk space, the uptime and the open agents by name, each with the time on its task, such as `42m` or `1.4h`. An agent
has the name of its Claude Code session, or else that of the folder it works in. Codex in Windows itself shows as
`codex`, because Windows has no command that names the folder. The time starts when the session got its name, or else when the session or its process
started. Hermes has none. The names and times stay in memory and are never saved, so a PC
that is offline when the app starts has only the count.

A background app with no Dock icon and no menu bar item reads the machines every 5 seconds and saves the
result for the widget, then asks the widget to reload, so its numbers are about 5 seconds old. That
pace was measured on one Mac in [issue #13](https://github.com/gsajith/fleet-widget/issues/13). If the
app stops, the widget says after a minute how old its numbers are, and after two it turns grey.

## Set it up yourself

You need macOS 26, Xcode 27 and an "Apple Development" signing certificate, which Xcode creates
under Settings, Accounts.

1. `cp Local.example.xcconfig Local.xcconfig`, then put your team identifier in it. Git ignores it.
2. `./run.sh` builds the app, installs it in `~/Applications` and starts it.
3. Right-click the desktop, choose Edit Widgets, and add Fleet Widget. It shows this Mac.
4. For another machine, add it again, right-click it, choose Edit "Fleet Widget" and pick the machine.

### Add another machine

`ssh <alias>` has to work from your Mac's terminal without asking for a password. The app finds out by itself whether
the machine runs Windows, macOS or Linux, and installs nothing there. The login is the account that runs your agents.

- **A Mac** needs Remote Login, in System Settings, General, Sharing. Its card has no VRAM, like this Mac's.
- **A Linux machine** needs an SSH server and `ps` from procps, which common distributions have. VRAM shows where
  `nvidia-smi` is installed. The card draws a laptop when the machine's firmware says it is one, and else a desktop.
- **A Windows PC** needs Windows' own OpenSSH server. By default Windows refuses the readings this app needs to a
  standard account over SSH, so the login is normally an administrator. To have agents in WSL counted, it has to be the
  account that runs them: WSL shows an account only its own distributions. An administrator's SSH session is elevated, so
  the commands this app runs inside WSL run from an elevated session.

1. `mkdir -p ~/Library/Application\ Support/FleetWidget`
2. `cp config.example.json ~/Library/Application\ Support/FleetWidget/config.json`, then edit it.
3. `pkill -x FleetWidget; sleep 2; open -g ~/Applications/FleetWidget.app`, because the app reads the file when it
   starts.

| Field | What it holds |
|---|---|
| `thisMac.name` | Shown in place of the computer name. Optional |
| `thisMac.hermes`, `machines[].hermes` | Text in the name or command line of that machine's Hermes process, in upper or lower case. All processes that hold it count as one agent, with what they started, so pick a text that no other process has. On a PC it is looked for in Windows, not inside WSL. Optional |
| `machines[].ssh` | A host alias from your `~/.ssh/config`, which keeps the address and user name |
| `machines[].os` | `windows`, `macos` or `linux`. Optional. With `windows` the app does not ask the PC first. When it is wrong, that machine's widget says so |
| `machines[].name` | Shown on the card. Optional, the alias without it |
| `detect` | `false` keeps the machines that Tailscale knows out of the list. Optional |
| `agents` | The program names that count as an agent, on every machine. Optional, `["claude", "codex"]` without it |

Each name is used once: a widget remembers its machine by name, so pick the machine again after a
rename. When the file has a mistake, every widget says which field to fix. The file stays outside the
checkout. Git also ignores a `local/` folder.

The app keeps one SSH connection to each machine open. It sends a script through standard input, for PowerShell on Windows
and for `sh` on a Mac or Linux. The script reads the machine's memory, GPU memory, free disk space and uptime every 5
seconds and its processes every 30, and writes nothing there. For the names of the agents and the time on their tasks it also reads Claude Code's
session records, the folders that agents work in and when agents started. The machine sends back only those of agents. On Windows it looks inside the WSL 2 distributions that are running and leaves a stopped one stopped. When WSL
does not answer, the card shows no agent count. The script ends when the
connection does, and the connection ends when the app does. A machine that gave no sample for 30 seconds
turns grey and says when it was last seen. The app keeps trying it, and waits at most 60 seconds after
a failed try.

### Pick a machine from Tailscale

When Tailscale runs on this Mac and is signed in, the list in Edit "Fleet Widget" also holds the other Windows, Mac and Linux
computers of your tailnet, by their Tailscale name. Phones and tablets are left out, and so are machines that
other people share with you. Pick one and the app connects to it as `ssh <name>` would.

- You need key-based SSH to that machine first. `ssh <name>` in Terminal has to get in without a question. Put a
  different user name in your `~/.ssh/config`. What each system needs is described above.
- The app connects only to machines that a widget on this Mac shows, or that the config names. It opens a connection to a
  detected machine only when Tailscale was on at the last look, at most a minute ago. When you remove the
  last widget of a detected machine, the app closes its connection.
- It reads the list once a minute with `tailscale status --json`, which changes nothing in your tailnet.
- A machine in the config wins: it keeps its name, picture and Hermes text, and is not listed a second time when its
  alias is its Tailscale name.

A detected machine that refuses the connection says what to do in place of when it was last seen. Start with
`ssh <name>` in Terminal, whatever the widget says. If it asks or warns about the key, do what the first row says:

| The widget says | What to do |
|---|---|
| Check its host key | Run `ssh <name>` in Terminal. For a new key, compare the fingerprint with the machine's own and answer yes only if they match. If SSH warns that the key has changed, stop: the machine was set up again, or another one answers in its place. Find out which first |
| Needs an SSH key | The machine refused the login. Put your public key on it, and check the user name in `~/.ssh/config` |
| Turn on SSH server | The machine is up and nothing answers on its SSH port |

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

## Work on it

Preview copies, tests, scripts and the folder layout are in [docs/development.md](docs/development.md).

The laptop and the tower are drawn in code, in `Shared/MachineDrawings.swift`. They were made for this
repo and copy no photo or found artwork. The drawings are free for any use under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
