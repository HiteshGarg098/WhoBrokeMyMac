# Development

`scripts/make-dmg.sh` makes `build/WhoBrokeMyMac.dmg`, the installer people download. Finder opens a window for a few seconds to arrange it, and macOS may ask to let Terminal control Finder.

If `swift` can't find what it needs, prefix it with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. `scripts/build-app.sh` finds Xcode by itself.

## Unit tests

```bash
swift test
```

## Window tests

```bash
scripts/build-app.sh --testing
scripts/self-test.sh "$TMPDIR/whobrokemymac"
scripts/self-test.sh "$TMPDIR/whobrokemymac" --virtual-notch
```

`--testing` builds a separate copy in `build/testing` with extra options that the normal app leaves out.

The test opens the real window, checks each state and saves pictures to the folder you name. The second run tests the pill. It makes four small throwaway apps there to practise quitting on, one of which briefly shows a save question, and touches no other app.

Quit WhoBrokeMyMac first and leave the Mac alone while it runs, because a click or hover can spoil a check.

`scripts/check-windows.sh FOLDER` runs both, the notch-sharing and swipe tests below, and a pretend Mac without a notch, in one go.

`build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --welcome-test FOLDER` shows the first-launch welcome with its sound. Add `--no-notch` for the menu bar version.

To check only quitting, add `--quit-test` after the folder. That runs behind the desktop picture, so you can carry on using the Mac. Add `--still` as well to see it with Reduce Motion.

To check that an open panel leaves with its desktop, run `scripts/swipe-test.sh FOLDER`. It switches between the desktop and a stand-in full-screen app for about 20 seconds, and times how long the panel stays in the way.

To check sharing the notch with another notch app, run `scripts/share-test.sh FOLDER`, which builds a stand-in, or add a real one's program file, such as `Atoll.app/Contents/MacOS/Atoll`. It shows in the notch for about 30 seconds and never moves the pointer. Stay on the desktop: it stops if a full-screen app comes up, because the menu bar is then hidden. It asks macOS which window a click would reach. Clicks and the shortcut can disturb it.

To check that the app itself can be quit, run `build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --menu-test FOLDER`. It opens the real right-click menu for a moment, dismisses it, then quits with it. Add `--restart` to choose Restart instead; the copy that opens is left running for you to quit.

To check the memory warning on an app that really leaks, and Keep awake's 20% limit with a pretend battery, run `scripts/proof-test.sh FOLDER`. Nothing shows on screen. It speeds up the clock and takes over a minute; `--real-time` takes about 35.

## README pictures

```bash
build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --demo docs/images
```

This draws the real app with made-up readings, so nobody's own apps are in the pictures. It takes about a minute, and Google Chrome must be open for the quit question.

## Does Keep awake work?

After `scripts/build-app.sh --testing`:

```bash
scripts/awake-test.py jobs
scripts/awake-test.py sleep
```

`jobs` runs real jobs, such as a Swift build, a download, and ones that fail or are killed. The app picks each from its own list, and macOS must show the Mac held until that job ends and no longer. `sleep` turns the screen off and shows that the Mac stays awake for a job, then really goes to sleep. Quit anything else that keeps it awake first, Claude Code included.

To check the app you have open, by clicking in it, run these from your own terminal. The first shows that your Mac sleeps without it, and the second that it stays awake for a 10-minute job. Both turn the screen off and change no settings.

```bash
scripts/awake-test.py a
scripts/awake-test.py b
```

## After a macOS update

`whobrokemymac --check` tests each source of readings and says which one stopped working.
