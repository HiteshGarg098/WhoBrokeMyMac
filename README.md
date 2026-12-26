# Loadlings

A Mac app that lives in the notch and names the app slowing your Mac down.

Every app is a loadling: a small dot-matrix creature standing on a column that grows with its share of your CPU, memory, GPU, energy, network or disk. The notch stays quiet until an app strains the Mac for long enough to matter.

This is an early version. You can't yet look inside an app, quit one, or look back through the last hour. [PRD.md](PRD.md) describes the full plan.

## Requirements

- A Mac with Apple silicon and macOS 15 or later. Only macOS 26.6 on an M5 has been tested.
- Xcode, selected as the active developer directory. If it isn't: `sudo xcode-select -s /Applications/Xcode.app`

Macs and screens without a notch get a small black pill at the top centre instead.

## Build and run

```sh
scripts/build-app.sh
open build/Loadlings.app
```

- Hover over the notch to peek, and click it or press Control-Option-L to open it.
- Press Escape or click elsewhere to close it.
- Right-click the notch to quit.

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
build/Loadlings.app/Contents/MacOS/Loadlings --self-test /tmp
```

The second command opens the real window, checks each state and saves pictures to the folder you name. It takes about a minute.

## Privacy

Loadlings makes no network requests and saves no usage data. It needs no admin rights, so it groups the processes macOS keeps private under "macOS" and estimates their use.

GPU readings and app grouping rely on undocumented parts of macOS, and an update could break them.

## Licence

[MIT](LICENSE). The Doto font has its own [Open Font License](Resources/Fonts/Doto-OFL.txt).
