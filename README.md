# Loadlings

A Mac app that lives in the notch and names the app slowing your Mac down.

Every app is a loadling: a small dot-matrix creature standing on a column that grows with its share of your CPU, memory, GPU, energy, network or disk. The notch stays quiet until an app strains the Mac for long enough to matter.

Click a creature to look inside its app. Each process introduces itself, says what happens if you stop it, and can be stopped there. You can also quit the app, after a warning, or drag back through the last hour.

This is an early version with no ready-made download yet. [PRD.md](PRD.md) describes the full plan.

## Requirements

- A Mac with Apple silicon and macOS 15 or later. Only macOS 26.6 on an M5 has been tested.
- Xcode. The build script finds it in Applications. For the `swift` commands below it must be the active developer directory: `sudo xcode-select -s /Applications/Xcode.app`

Macs and screens without a notch get a small black pill at the top centre instead.

## Build and run

```sh
scripts/build-app.sh
open build/Loadlings.app
```

- Hover over the notch to peek, and click it or press Control-Option-L to open it.
- Click a creature to look inside its app, and a process's **i** to meet it.
- Click the cup to see which apps are keeping your Mac awake, or to keep it awake yourself for a while.
- Press Escape to go back one step, or click elsewhere to close.
- Right-click the notch for Settings and Quit. Settings has open at login, the shortcut, which screen to use and how alerts behave.

| Key | What it does |
|---|---|
| ← → | Pick a creature, or move along the line of processes |
| ↑ ↓ | Move through an app's process list |
| Return | Look inside, or confirm |
| 1 to 6 | Switch resource |
| Shift ← → | Move through the last hour |
| Command-Delete | Quit the app or stop the process |

## Command line

```sh
swift build -c release
.build/release/loadlings
.build/release/loadlings --help
```

100% CPU means the whole Mac. Activity Monitor counts 100% per core, so its app figures are higher.

## Tests

```sh
swift test
scripts/build-app.sh
scripts/self-test.sh /tmp/loadlings
```

The last command opens the real window, checks each state and saves pictures to the folder you name. It makes three small throwaway apps there to practise quitting on, one of which briefly shows a save question, and touches no other app. Add `--virtual-notch` to test the pill. Quit Loadlings first.

## Privacy

Loadlings makes no network requests and saves no usage data. The last hour is held in memory only. It reads the arguments a process was started with, never its environment, and shows only the parts it recognises. It needs no admin rights, so it groups the processes macOS keeps private under "macOS" and estimates their use.

GPU readings and app grouping rely on undocumented parts of macOS, and an update could break them.

## Licence

[MIT](LICENSE). The Doto font has its own [Open Font License](Resources/Fonts/Doto-OFL.txt).
