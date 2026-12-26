# Development

If `swift` can't find what it needs, prefix it with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. `scripts/build-app.sh` finds Xcode by itself.

## Unit tests

```bash
swift test
```

## Window tests

```bash
scripts/build-app.sh --testing
scripts/self-test.sh /tmp/whobrokemymac
scripts/self-test.sh /tmp/whobrokemymac --virtual-notch
```

`--testing` builds a separate copy in `build/testing` with extra options that the normal app leaves out.

The test opens the real window, checks each state and saves pictures to the folder you name. The second run tests the pill. It makes three small throwaway apps there to practise quitting on, one of which briefly shows a save question, and touches no other app.

Quit WhoBrokeMyMac first and leave the Mac alone while it runs, because a click or hover can spoil a check.

## README pictures

```bash
build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --demo docs/images
```

This draws the real app with made-up readings, so nobody's own apps are in the pictures. It takes about a minute, and Google Chrome must be open for the quit question.

## Does Keep awake work?

Run these from your own terminal with WhoBrokeMyMac open. The first shows that your Mac sleeps without it, and the second that it stays awake for a 10-minute job. Both turn the screen off and change no settings.

```bash
scripts/awake-test.py a
scripts/awake-test.py b
```

## After a macOS update

`whobrokemymac --check` tests each source of readings and says which one stopped working.
