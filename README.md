<div align="center">

<img src="docs/images/icon.png" alt="The WhoBrokeMyMac icon: eight white dots and one bigger red dot with eyes" width="128">

# WhoBrokeMyMac

**Your Mac is slow. Find out who did it.**

A Mac app that lives in the notch and names the app slowing your Mac down.<br>
Every app is a little dot creature. The more of your Mac it uses, the taller its column. Trouble turns it red.

**[whobrokemymac.com](https://whobrokemymac.com)**

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple-silicon-555555)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Licence: GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-3DA639)
![Status: beta](https://img.shields.io/badge/status-beta-E6A23C)

<img src="docs/images/demo.gif" alt="The notch names Tab Hoarder as using the most CPU, opens to show every app as a dot creature, then warns before quitting it. The creature bursts into dots." width="80%">

<sub>Cut from the launch film. App names and readings are made up.</sub>

</div>

## Why

The fan spins up, everything stutters, and Activity Monitor offers you a table of hundreds of processes with names like `Google Chrome Helper (Renderer)`.

WhoBrokeMyMac gives you the answer instead: which app it is, what it's doing, and what happens if you stop it. The rest of the time it looks like an ordinary notch.

## Features

<div align="center">

<img src="docs/images/open.png" alt="The open panel: Google Chrome is using the most CPU, shown as a tall red column beside eight shorter ones" width="80%">

<img src="docs/images/surfacing.png" alt="The notch stretched to say Google Chrome, 31% of all CPU, for 35 seconds" width="60%">

<sub>The real app with made-up readings.</sub>

</div>

**See it**
- CPU, memory, GPU, energy, network and disk, for the whole Mac and for each app.
- Hover over the notch for the top culprit. Click for everything.
- Drag back through the last hour to see what was slowing your Mac earlier.
- No notch? It lives in the menu bar as a small pill instead. A MacBook on an external screen gets a pill at the top centre.
- Already have a notch app? It notices, and offers to move to a pill in the menu bar. The pill hides in full screen unless you choose otherwise.

**Understand it**
- Look inside an app to see its processes. Each one says what it does, when it gets busy and what you'd lose by stopping it.
- If it doesn't recognise a process, it says so and never guesses.

**Hear about it only when it matters**
- The notch speaks up when an app strains the Mac for long enough to count, not at every spike.
- It notices memory that keeps climbing, and stray processes left running after their parent has gone.
- It can tell you when a Claude Code session finishes or needs an answer. This is off until you turn it on.
- It stays quiet over full-screen apps, and you can ignore any app.

**Fix it**
- Quit an app, stop one process or shut down a simulated iPhone, always after a warning. If it comes back within a minute, WhoBrokeMyMac says so, and says why when it can tell.
- See roughly how much memory came back.

**Keep your Mac awake**
- For an hour or two, until you say so, or until a build or download finishes.
- See which apps are keeping it awake already.

<div align="center">
<img src="docs/images/inside.png" alt="Inside Google Chrome: five processes with their share of the CPU and a Stop button each" width="32%">
<img src="docs/images/meet.png" alt="A tab helper introducing itself: I run what's inside one or more of your open tabs" width="32%">
<img src="docs/images/quit.png" alt="The warning before quitting, with the choices Keep it open and Quit anyway" width="32%">
</div>

## Privacy

- **No network requests, no account, no analytics.**
- **Nothing about your usage is saved.** The last hour is held in memory and gone when the app closes. Only your settings are kept.
- **No admin access.** macOS keeps some processes private, so those appear together as "macOS" with their use estimated.
- **Process arguments can hold secrets,** so only the parts it recognises are shown. Their environment, where passwords often live, is never shown or saved.
- **For Claude Code** it reads each open session's status and folder, never the conversation. Messages about them are off until you turn them on in Settings.

## Status

**This is a beta, tested on one Mac so far:** an M5 MacBook Air with macOS 26.6. If something looks wrong, please [report it](https://github.com/HiteshGarg098/WhoBrokeMyMac/issues/new/choose).

| | |
|---|---|
| ✅ Built | Live readings, alerts, looking inside apps, quitting and stopping, the last hour, Keep awake, settings |
| 🧪 Still to test | Other Macs, macOS 15, a Mac that really has no notch, a second screen, VoiceOver, the 20% battery cut-off on a battery that is really running down |
| 🔜 Next | A signed download that opens without warnings |
| 💭 Later | What drained the battery overnight, which port a process is using |

**Known gaps:** some of macOS's own processes are private, so they are grouped together as macOS and not named one by one. Energy figures are macOS's own estimates, so they are shown but never trigger an alert. It can't tell when you're sharing your screen, so an alert could appear during a call. GPU readings and app grouping rely on undocumented parts of macOS, and Claude Code messages on an undocumented file, so an update could break them.

## Getting started

You need a Mac with Apple silicon and macOS 15 or later.

1. Download **WhoBrokeMyMac.dmg** from the [releases page](https://github.com/HiteshGarg098/WhoBrokeMyMac/releases) and open it.
2. Drag **WhoBrokeMyMac** onto **Applications**.
3. Allow it once, as below.

### Opening it the first time

macOS will block it, because we haven't joined Apple's paid Developer Program yet, so Apple hasn't checked this beta. If you trust it:

1. Open WhoBrokeMyMac from Applications. When macOS stops it, click **Done**.
2. In the installer window, double-click **Privacy & Security**, then scroll down. You can also find it in System Settings.
3. Click **Open Anyway** beside WhoBrokeMyMac, and confirm. macOS may ask for your password.

The notch then opens to say **You're all set**. If you'd rather not allow it, you can read the code and [build it yourself](#build-it-yourself).

To update, quit WhoBrokeMyMac, download the new version and drag it across again. macOS may ask you to allow it again.

To remove it, turn off **Open at login** in its Settings if you had turned it on, quit it, and drag it to the Bin. To delete its settings too, run `defaults delete app.whobrokemymac.notch` in Terminal.

### Using it

Hover over the notch to peek. Click it, or press **Control-Option-W**, to open it. Right-click it for Settings and Quit. If your Mac has no notch, or you chose the menu bar pill, click it to open the app or right-click it for the same menu. In Settings you can choose the notch, the shortcut or both.

<details>
<summary>Keyboard shortcuts</summary>

| Key | What it does |
|---|---|
| ← → | Pick a creature, or move along the line of processes |
| ↑ ↓ | Move through an app's process list |
| Return | Look inside, or confirm |
| Escape | Go back one step, or close |
| P | Pin the panel open, or unpin it |
| 1 to 6 | Switch resource |
| Shift ← → | Move through the last hour |
| Command-Delete | Quit the app or stop the process |

</details>

### Build it yourself

You also need [Xcode](https://apps.apple.com/app/xcode/id497799835), which is free. Open it once so it can finish installing, then run this in Terminal:

```bash
git clone https://github.com/HiteshGarg098/WhoBrokeMyMac.git
cd WhoBrokeMyMac
scripts/build-app.sh
open build/WhoBrokeMyMac.app
```

To keep it, drag `build/WhoBrokeMyMac.app` to Applications. To update, quit it, run `git pull` and `scripts/build-app.sh`, and replace the old copy.

### In the terminal

```bash
swift build -c release
.build/release/whobrokemymac          # the same readings, as text
.build/release/whobrokemymac --check  # which sources of readings work on this Mac
```

If `swift` can't find what it needs, prefix it with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

100% CPU means the whole Mac. Activity Monitor counts 100% per core, so its figures are higher.

### Tests

```bash
swift test
```

The window tests and the Keep awake experiment are described in [Development](docs/DEVELOPMENT.md).

## How it works

```mermaid
flowchart LR
    A[macOS counters<br>per process] --> B[Sampler]
    N[GPU, network<br>and power sources] --> B
    B --> C[Group processes<br>into apps]
    C --> D{Straining the Mac<br>for long enough?}
    D -->|no| E[Quiet notch]
    D -->|yes| F[The notch names it]
    C --> G[Open panel]
    H[Built-in guide<br>to processes] --> G
```

It takes a reading every 5 seconds while asleep and every second while open, off the main thread. On the M5 used for testing that costs about 0.4% of one core asleep and 5% open.

| Module | What it does |
|---|---|
| `WhoBrokeMyMacCore` | Readings, app grouping, alert rules, the last hour and the guide to processes |
| `WhoBrokeMyMacApp` | The notch, the creatures and everything you click |
| `whobrokemymac` | The command-line tool |

**Built with** Swift 6, SwiftUI and AppKit. There are no third-party libraries.

**Know a process it doesn't?** The explanations live in [`Guide.swift`](Sources/WhoBrokeMyMacCore/Guide.swift), and most need only one line. See [Contributing](CONTRIBUTING.md).

## Documentation

- [Product requirements](PRD.md)
- [Development: tests, checks and pictures](docs/DEVELOPMENT.md)
- [Contributing](CONTRIBUTING.md)
- [Reporting a security problem](SECURITY.md)

## Credits

- [Doto](https://fonts.google.com/specimen/Doto), the dot-matrix typeface, under the [SIL Open Font License](Resources/Fonts/Doto-OFL.txt)

## Licence

Copyright © 2026 HiteshGarg098. Released under [GPL-3.0](LICENSE). You can use, change and share it. If you share a changed version, you must share its code under the same licence.

Mac and macOS are trademarks of Apple Inc. WhoBrokeMyMac isn't affiliated with Apple or with the other companies named here.
