# Set up Fleet Widget

Follow this from a fresh clone to a running widget when someone says "build this for me". Run every command
from the root of the clone. Go on to the next step only when the check under "Works when" holds.

A quoted block marked **Ask the person** is a step only they can do. Stop there, show them the words, and
wait for the answer. Machine names in the examples, such as `attic-pc`, are made up.

If you came to change the code, read [docs/development.md](docs/development.md) instead.

## Never in a commit

This checkout may be pushed to a public repo. Keep these out of commits, issues and pull requests:

- the signing team identifier
- host names, addresses, user names, SSH aliases and SSH settings
- the names of their machines, and pictures of them
- the text that names a Hermes process

Put them only where they belong. Git ignores `Local.xcconfig` (the team), `build/`, `local/` and `.env*`. The
config and the pictures live outside the clone, in `~/Library/Application Support/FleetWidget`. Before a
commit, `git status --short` lists none of your setup.

The path of the snapshot in step 4 holds the team identifier, so leave it out of what you report too.

## 1. Check the Mac

```sh
sw_vers -productVersion
xcodebuild -version
xcodebuild -checkFirstLaunchStatus && echo ready
```

Works when macOS is 26 or later, Xcode is 27 or later, and the last line is `ready`. Otherwise:

> **Ask the person** (macOS or Xcode is missing or too old): "Fleet Widget needs macOS 26 and Xcode 27 or
> later. Please update macOS in System Settings, General, Software Update, or install Xcode from the App
> Store. Then open Xcode once, accept its licence and let it finish installing. Tell me when it is done."

When `xcodebuild` says that the active developer directory is a command line tools instance, run
`ls -d /Applications/Xcode*.app`. If it lists nothing, Xcode is missing: use the words above. If it lists an app, put
its path in these:

> **Ask the person** (Xcode is not selected): "Xcode is installed but not selected. Please run this in
> Terminal, it asks for your password: `sudo xcode-select -s /Applications/Xcode.app`"

> **Ask the person** (no `ready`): "Xcode has not finished its first start. Please open it once, accept the
> licence and let it install its components. Tell me when it is done."

## 2. Set the signing team

macOS shows the widget only when it is signed. Count the certificates that can do that:

```sh
security find-identity -v -p codesigning | grep -c "Apple Development"
```

With `0`:

> **Ask the person**: "I need a certificate to sign the app, and only you can create it. Open Xcode, Settings,
> Accounts. Add your Apple Account if it is not there. Select your team, choose Manage Certificates, click +
> and pick Apple Development. Tell me when it is in the list."

Nobody has tested this app with a free personal team, the kind an Apple Account has without a paid
developer membership. Xcode lists it as "Personal Team" under Settings, Accounts. Tell a person
who has only that before they start. The project uses no provisioning profile and no registered app group,
but whether macOS runs and shows the result is unknown.

With `1`, this writes the team into `Local.xcconfig` without printing it:

```sh
cp Local.example.xcconfig Local.xcconfig
team=$(security find-certificate -a -c "Apple Development" -p | openssl crl2pkcs7 -nocrl -certfile /dev/stdin |
  openssl pkcs7 -print_certs -noout | grep -oE 'OU ?= ?[A-Z0-9]{10}' | grep -oE '[A-Z0-9]{10}$' | sort -u)
sed -i '' "s/^DEVELOPMENT_TEAM = .*/DEVELOPMENT_TEAM = $team/" Local.xcconfig
grep -cE '^DEVELOPMENT_TEAM = [A-Z0-9]{10}$' Local.xcconfig
```

Works when the last command prints `1` and `grep -c ABCDE12345 Local.xcconfig` prints `0`.

The check fails when the keychain holds certificates of several teams, also expired ones. Then, or with `2` or
more, run only the `cp` line and:

> **Ask the person**: "Which team should sign the app? Open Keychain Access, double-click the Apple Development
> certificate you want to use and copy its Organizational Unit. Put it in `Local.xcconfig` in place of
> `ABCDE12345`. Tell me when it is saved."

## 3. Build, install and start

Show the person this and go on without waiting. The build can need them for the keychain question:

> **Tell the person**: "I am about to build and start the app. It installs in the Applications folder of your home
> folder and turns on Open at login, so macOS may say that a background item was added. If macOS asks
> whether codesign may use a key in your keychain, enter your Mac password and choose Always Allow."

```sh
./run.sh
```

It takes a few minutes the first time. It replaces a Fleet Widget that is already installed, and keeps its
config and pictures.

Works when it ends with `Fleet Widget is running in the background` and this prints a process number:

```sh
pgrep -x FleetWidget
```

If it says the build failed, read the `error:` lines in `build/build.log`. A build that stands still is
usually waiting for the keychain question above.

## 4. Check that it reads this Mac

```sh
snapshot=$(echo ~/Library/Group\ Containers/*.dev.fleetwidget.shared/snapshot.json)
stat -f %Sm "$snapshot"; sleep 12; stat -f %Sm "$snapshot"
plutil -p ~/Library/Group\ Containers/*.dev.fleetwidget.shared/snapshot.json | grep -E '"(name|online|agents|problem|picture)"'
```

Works when the second time is later than the first, and the list shows this Mac with `"online" => true` and
no `problem`. This Mac needs no config file. The app saves every 5 seconds.

macOS protects this folder. If a command stands still or says `Operation not permitted`:

> **Ask the person**: "macOS may ask whether your terminal may access data from other apps. I only read Fleet
> Widget's own numbers, to check that they are updating. Please choose Allow, then tell me."

## 5. Add the widget

> **Ask the person**: "The app is running. Now add its widget: right-click an empty part of the desktop, choose
> Edit Widgets, search for Fleet Widget and drag it to the desktop. It shows this Mac. Tell me what you see."

Works when they see the name of this Mac and its RAM. The setup is complete here. If they want
to add it later, go on and name it as open at the end. Offer steps 6 and 7, and do them only when they want them.

## 6. Add another machine (optional)

The app reads Windows PCs, other Macs and Linux machines over SSH, and finds out by itself which one it is.

When Tailscale runs on this Mac, a computer of the same tailnet needs no config file: Edit "Fleet Widget" lists it by its
Tailscale name. It still needs key-based SSH, so run the `ssh` check below with that name. When it passes, skip the
config and have them pick the machine. Write the config for a machine outside the tailnet, another name on the
widget, or a Hermes. Tailnet names are private too, so keep them out of what you report.

> **Ask the person**: "Do you want to add another machine? If so, tell me whether it runs Windows, macOS or Linux, its
> alias in `~/.ssh/config`, the name you want on the widget, and whether Hermes runs on it. If it does, tell me a text
> from its process name or command line that no other process has. The machine needs an SSH server, and a login with a key
> and no password, for the account that runs your agents. On a Mac that server is Remote Login, in System Settings, General,
> Sharing. On Windows it is Windows' own OpenSSH server, and the login normally has to be an administrator, because
> Windows refuses these readings to a standard account over SSH."

The default shell of a PC's SSH server must be cmd, as Windows sets it, or PowerShell. Bash, such as Git Bash, is not supported.

Setting up the SSH server, the key and the alias is theirs to do or to ask you for. Then check the alias. For a PC:

```sh
echo '$env:PSModulePath = "$PSHOME/Modules"; (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory' |
  ssh -o BatchMode=yes -o StrictHostKeyChecking=yes attic-pc 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -Command -'
```

For a Mac or a Linux machine:

```sh
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes shed-box 'uname; ps -A -o pid= -o comm= | wc -l'
```

Works when it asks nothing and prints one number, on a Mac or Linux after `Darwin` or `Linux`. Otherwise the message says what is missing:

| Message | What to do |
|---|---|
| `Could not resolve hostname` | The alias is not in `~/.ssh/config`, or its `HostName` is wrong |
| `Operation timed out`, `Connection refused` | The machine is off or asleep, or its SSH server is not running |
| `Host key verification failed` | Ask the person, with the words below |
| `Permission denied` | The key is not accepted. The app cannot type a password or a passphrase |
| `Access denied` from `Get-CimInstance` | The login is a standard account. It has to be an administrator |

> **Ask the person** (host key): "Your Mac has not met this machine yet. Please run `ssh attic-pc` in Terminal, compare
> the fingerprint with the machine's own, and answer yes only if they match. Then close it and tell me."

When they want the config before the machine can be reached, write it anyway. The machine then shows `"online" => false` with
no `problem`, and connects by itself once the check passes.

Then write the config. If the file exists already, `cp -n` keeps it, and you edit that one:

```sh
mkdir -p ~/Library/Application\ Support/FleetWidget
cp -n config.example.json ~/Library/Application\ Support/FleetWidget/config.json
```

Replace every example value in it with theirs, and remove the `name` and `hermes` fields they do not need. No field for the system is needed. `thisMac` takes a
`hermes` text too, for a Hermes on this Mac. The
[README](README.md#add-another-machine) has a table of all fields. The app reads the file only when
it starts. Without the pause, macOS can refuse to open it with error -600:

```sh
pkill -x FleetWidget; sleep 2; open -g ~/Applications/FleetWidget.app
```

Wait 30 seconds, then run the `plutil` line of step 4 again. Works when the machine is listed with `"online" => true`
and there is no `problem`. A `problem` names the field to fix. `agents` counts Claude Code and Codex, on a PC in
Windows and in the WSL 2 distributions that are running. It is missing when WSL or `ps` did not answer.

> **Ask the person**: "The machine is connected. Add Fleet Widget to the desktop once more, right-click the new one,
> choose Edit "Fleet Widget" and pick the machine. Tell me what you see."

## 7. Use their own pictures (optional)

> **Ask the person**: "Do you want your own picture of a machine on its widget? If so, tell me which file to use. A
> PNG, JPEG or HEIC works, and one with a clear background looks best."

```sh
mkdir -p ~/Library/Application\ Support/FleetWidget/Pictures
```

Copy the file there, named after the machine exactly as its widget shows it, such as `Attic PC.png`. Works when
the `plutil` line of step 4 shows a `picture` for that machine within 10 seconds. No restart is needed.

## Tell them how to use it

A click on a widget opens a panel with every machine. A right-click on the panel has Open at login and Quit.
To remove everything, follow "Remove it" in the [README](README.md#remove-it).

## Try it without real numbers

- `./run.sh demo` replaces the running app's numbers with made-up machines. `./run.sh` brings the real ones back.
- `./run.sh preview` installs a second app with made-up machines beside the real one. Once its widget is on the
  desktop, a second run checks that it drew. `./run.sh preview --remove` removes it.
- `swift test --package-path Core` runs the tests. Works when a line near the end says that the test
  run passed. A last line with "SKIPPED" means that the tests of the PC's script need PowerShell 7.

Only the check scripts need the Accessibility permission: `./run.sh preview` with a placed widget, and
`swift scripts/placed.swift desktop`. They say so when it is missing:

> **Ask the person**: "The check reads the widget's text the way VoiceOver does. Please turn on your terminal under
> System Settings, Privacy & Security, Accessibility, then tell me."

## Troubleshooting

**Fleet Widget is missing from the widget gallery.** Check that `pgrep -x FleetWidget` prints a number and that
`codesign --verify --deep --strict ~/Applications/FleetWidget.app` prints nothing. Run `./run.sh` again,
then have the person close and reopen Edit Widgets.

**The gallery offers an old size, or the widget is missing after an update.** macOS still holds what an
earlier build declared. Run `./run.sh`: its new build number makes macOS read the widget again. Then have
the person close and reopen Edit Widgets.

**The widget is blank, or still draws an older build.** An old widget process can outlive its app.
`pkill -x FleetWidgetExtension` stops it, and macOS starts a new one. If it stays blank, have the person
remove the widget and add it again.

**The widget is grey or says how old its numbers are.** The app is not running. Start it with
`open -g ~/Applications/FleetWidget.app`.

**The gallery lists Fleet Widget twice, or a widget breaks when a checkout is deleted.** A build in another
checkout or worktree registered its own copy. `scripts/cleanup.sh` lists what this checkout left, and
`scripts/cleanup.sh --remove` removes it. For checkouts that are gone, use `scripts/cleanup.sh --stale` and
`scripts/cleanup.sh --stale --remove`. None of them touches the installed app.

**The background is flat and not glass.** The glass comes from a WidgetKit call that Apple does not document.
A macOS update can remove it, and the widget then draws a plain background. This is expected, and nothing
in the setup is wrong.

**A widget says "Check its host key", "Needs an SSH key" or "Turn on SSH server".** The machine
came from Tailscale and the connection failed. The [README](README.md#pick-a-machine-from-tailscale) says what each one needs. The app
tries again by itself.

**The list in Edit Widget holds no Tailscale machines.** `tailscale status` has to list them on this Mac, and the
config must not have `"detect": false`. The app looks once a minute.

**A machine stays offline.** Run the `ssh` check of step 6 and fix what it names. The app tries again by itself,
at most 60 seconds after a failed try. A changed alias in the config needs a restart of the app.

**Every widget says "Check config.json".** The text under it names the field. Fix it and restart the app as in
step 6.
