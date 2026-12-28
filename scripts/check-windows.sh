#!/bin/sh
# Every test that needs the real screen, one after the other: scripts/check-windows.sh FOLDER
# Needs scripts/build-app.sh --testing first. Quit WhoBrokeMyMac, stay on the desktop and leave the Mac alone until it says it has finished.
cd "$(dirname "$0")/.."
OUT=$(mkdir -p "$1" && cd "$1" && pwd) || exit 2
[ -x build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac ] || { echo "Run scripts/build-app.sh --testing first."; exit 2; }
if pgrep -x WhoBrokeMyMac > /dev/null; then
  echo "Right-click the notch or the pill and choose Quit WhoBrokeMyMac. Waiting."
  while pgrep -x WhoBrokeMyMac > /dev/null; do sleep 1; done
fi
echo "Go to the desktop, with no app in full screen. Then take your hands off. Starting in 15 seconds."
sleep 15
BAD=0
check() {
  NAME=$1; shift
  echo "Testing $NAME..."
  "$@" > "$OUT/$NAME.log" 2>&1; CODE=$?
  if [ $CODE = 0 ] && ! grep -qE '^(FAIL|STOPPED)' "$OUT/$NAME.log"; then echo "ok    $NAME"
  else BAD=$((BAD+1)); echo "FAIL  $NAME (exit $CODE)"; grep -E '^(FAIL|STOPPED)' "$OUT/$NAME.log"; fi
}
check sharing scripts/share-test.sh "$OUT/sharing"
check notch scripts/self-test.sh "$OUT/notch"
check pill scripts/self-test.sh "$OUT/pill" --virtual-notch
mkdir -p "$OUT/no-notch"
check no-notch build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --no-notch --no-notch-test "$OUT/no-notch"
check swipe scripts/swipe-test.sh "$OUT/swipe"
afplay /System/Library/Sounds/Glass.aiff 2>/dev/null
[ $BAD = 0 ] && echo "Finished: all passed." || echo "Finished: $BAD of 5 need a look. The details are in $OUT."
exit $BAD
