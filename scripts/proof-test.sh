#!/bin/sh
# Checks the memory warning on an app that really leaks, and Keep awake's 20% battery limit with a pretend battery: scripts/proof-test.sh FOLDER [--real-time]
# Needs scripts/build-app.sh --testing first. Nothing shows on screen. It takes over a minute, or about 35 minutes with --real-time.
# The leak reaches about 1.7 GB of memory that compresses well. It ends with the test, or if memory turns critical.
set -e
OUT=$(mkdir -p "$1" && cd "$1" && pwd); shift
cd "$(dirname "$0")/.."
A="$OUT/LeakTest.app/Contents"; mkdir -p "$A/MacOS"
STEP=1300000; [ "$1" != --real-time ] || STEP=43333
cat > "$OUT/leak.c" <<'S'
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
// Grows by argv[1] bytes 20 times a second. Ends when its parent does, or at 2.5 GB.
int main(int c, char **v) {
    size_t step = atol(v[1]), total = 104857600;
    pid_t parent = getppid();
    memset(malloc(total), 7, total);
    while (getppid() == parent && total < 2684354560UL) { char *p = malloc(step); if (!p) break; memset(p, 7, step); total += step; usleep(50000); }
    return 0;
}
S
cc -O0 "$OUT/leak.c" -o "$A/MacOS/LeakTest"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.whobrokemymac.test.LeakTest</string><key>CFBundleName</key><string>Leak test</string><key>CFBundleExecutable</key><string>LeakTest</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > "$A/Info.plist"
"$A/MacOS/LeakTest" $STEP & LEAK=$!
trap 'kill $LEAK 2>/dev/null || true' EXIT
CODE=0
build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --proof-test "$@" || CODE=$?
exit $CODE
