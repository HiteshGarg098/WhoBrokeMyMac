#!/usr/bin/env python3
"""Does Keep awake really keep this Mac awake? Run these from your own terminal, in this order:

    scripts/awake-test.py quick 2 minutes, screen on. Is it tied to the one job you pick?
    scripts/awake-test.py a     WhoBrokeMyMac off. The Mac should go to sleep.
    scripts/awake-test.py b     WhoBrokeMyMac waits for a 10-minute job. The Mac should sleep only after it.

For a and b, leave the Mac alone with the lid open once the screen goes dark. The script changes no settings.
"""
import json, os, re, subprocess, sys, tempfile, time

NOTES = os.path.join(tempfile.gettempdir(), "whobrokemymac-awake-test.json")
DISPLAY = "Prevent sleep while display is on"
KINDS = ("PreventUserIdleSystemSleep", "PreventSystemSleep", "PreventUserIdleDisplaySleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion")


def asleep():
    """Seconds spent asleep since the Mac started. One of these clocks stops during sleep, the other doesn't."""
    return time.clock_gettime(time.CLOCK_MONOTONIC_RAW) - time.clock_gettime(time.CLOCK_UPTIME_RAW)


def parse(text):
    """(WhoBrokeMyMac is holding, the screen is on, everything else that is holding)"""
    ours, screen, others = False, False, set()
    for line in text.splitlines():
        m = re.match(r'\s*pid \d+\((.+?)\): \[\w+\] \S+ (\w+) named: "(.*)"', line)
        if not m or m[2] not in KINDS:
            continue
        if m[1] == "powerd":
            screen = screen or DISPLAY in m[3]
        elif m[1] == "WhoBrokeMyMac":
            ours = True
        else:
            others.add(m[1])
    return ours, screen, others


def holding():
    return parse(subprocess.run(["pmset", "-g", "assertions"], capture_output=True, text=True).stdout)


def clock(t):
    return time.strftime("%H:%M:%S", time.localtime(t))


def span(s):
    return f"{int(s // 60)} min {int(s % 60)} s" if s >= 60 else f"{int(s)} s"


def wait_until_clear():
    said, clear = None, 0
    while clear < 3:
        ours, _, others = holding()
        names = sorted(others) + (["WhoBrokeMyMac"] if ours else [])
        clear = 0 if names else clear + 1
        if names and names != said:
            print("Waiting, because these are keeping your Mac awake:", ", ".join(names))
            said = names
        time.sleep(2)


def screen_off():
    for n in range(5, 0, -1):
        print(f"\rTake your hands off. The screen turns off in {n} ", end="", flush=True)
        time.sleep(1)
    print()
    subprocess.run(["pmset", "displaysleepnow"], check=True)


def watch(stop, limit):
    """Samples until stop(slept) is true or the limit passes. Returns the start, the sleeps and the samples."""
    start, last, sleeps, samples, checked = time.time(), asleep(), [], [], 0
    while time.time() - start < limit:
        time.sleep(1)
        now, total = time.time(), asleep()
        if total - last > 2:
            sleeps.append((now - (total - last), total - last))
        last = total
        if now - checked >= 3:
            samples.append((now, *holding()))
            checked = now
        if stop(bool(sleeps)):
            break
    return start, sleeps, samples


def longest_alone(samples):
    """The longest stretch in which WhoBrokeMyMac was the only thing keeping the Mac awake, screen included."""
    best, since = 0, None
    for t, ours, screen, others in samples:
        if ours and not screen and not others:
            since = since or t
            best = max(best, t - since)
        else:
            since = None
    return best


def judge(job_end, sleeps, samples, delay):
    """Pass, fail or unclear, and why. `delay` is how long round A took to fall asleep."""
    during = [s for s in sleeps if s[0] < job_end - 1]
    after = [s for s in sleeps if s[0] >= job_end - 1]
    if during:
        return "FAIL", f"your Mac slept at {clock(during[0][0])}, before the job ended."
    alone = longest_alone([s for s in samples if s[0] <= job_end])
    if alone < 2 * delay:
        return "UNCLEAR", f"WhoBrokeMyMac was the only thing keeping your Mac awake for just {span(alone)}. It needs {span(2 * delay)}."
    if not after:
        return "UNCLEAR", "your Mac stayed awake for the job, but didn't sleep afterwards."
    return "PASS", (f"your Mac stayed awake for the whole job, then slept {span(after[0][0] - job_end)} after it ended.\n"
                    f"Without WhoBrokeMyMac it slept after {span(delay)}. Nothing else was helping for at least {span(alone)} in a row.")


def quick(seconds=90):
    """Two jobs run at once. The hold must last as long as the one that was picked, and no longer."""
    if holding()[0]:
        print("WhoBrokeMyMac is already keeping your Mac awake. Turn that off first.")
        return 1
    with tempfile.TemporaryDirectory() as top:
        jobs = {}
        try:
            for name, length in (("ignore-me", seconds + 600), ("pick-me", seconds)):
                os.mkdir(os.path.join(top, name))
                jobs[name] = subprocess.Popen(["/bin/sleep", str(length)], cwd=os.path.join(top, name))
            pick, other = jobs["pick-me"], jobs["ignore-me"]
            print(f"Started two jobs, both called sleep. The one to pick ends in {seconds} s.")
            print("Click the notch, then the coffee cup, then Keep awake beside the one in the pick-me folder.")
            while not holding()[0]:
                if pick.poll() is not None:
                    print("The job ended before you picked it. Run this again.")
                    return 1
                time.sleep(0.5)
            print(f"{clock(time.time())}  macOS lists WhoBrokeMyMac as keeping your Mac awake. Now wait, and don't touch Keep awake.")
            while pick.poll() is None:
                # Look at the job again after a miss, so a hold that ends with the job isn't called early.
                if not holding()[0] and pick.poll() is None:
                    time.sleep(1)
                    if pick.poll() is None:
                        print("FAIL: it let go while the job was still running.")
                        return 1
                time.sleep(0.5)
            end = time.time()
            print(f"{clock(end)}  The pick-me job finished. The other one is still running.")
            while time.time() - end < 10:
                if not holding()[0]:
                    print(f"PASS: it held for the whole job and let go within {max(1, round(time.time() - end))} s of the end, with the other job still running.")
                    return 0
                time.sleep(0.5)
            other.terminate()
            other.wait()
            time.sleep(3)
            if not holding()[0]:
                print("UNCLEAR: it was waiting for the ignore-me job. Run this again and pick the other one.")
            else:
                print("FAIL: the job is over, but your Mac is still being kept awake. (If you chose a time limit and not a job, run this again.)")
            return 1
        finally:
            for j in jobs.values():
                if j.poll() is None:
                    j.terminate()


def round_a():
    print("Round A: WhoBrokeMyMac must not be keeping your Mac awake.")
    wait_until_clear()
    screen_off()
    start, sleeps, samples = watch(lambda slept: slept, 600)
    if not sleeps:
        others = sorted(set().union(*(s[3] for s in samples)))
        print("UNCLEAR: your Mac didn't sleep in 10 minutes, so round B would prove nothing.", "Also awake: " + ", ".join(others) if others else "")
        return 1
    delay = sleeps[0][0] - start
    with open(NOTES, "w") as f:
        json.dump({"delay": delay}, f)
    print(f"PASS: without WhoBrokeMyMac, your Mac slept at {clock(sleeps[0][0])}, after {span(delay)}. Now run round B.")
    return 0


def round_b(minutes):
    if not os.path.exists(NOTES):
        print("Run round A first, to show that your Mac does sleep on its own.")
        return 1
    with open(NOTES) as f:
        delay = json.load(f)["delay"]
    print("Round B: WhoBrokeMyMac must hold your Mac awake for a job.")
    wait_until_clear()
    job = subprocess.Popen(["/bin/sleep", str(int(minutes * 60))])
    try:
        print(f"Started a {minutes:g}-minute job called sleep. Click the notch, then the coffee cup, then Keep awake beside sleep.")
        while not holding()[0]:
            if job.poll() is not None:
                print("The job ended before WhoBrokeMyMac was asked to wait for it. Try again.")
                return 1
            time.sleep(1)
        print("macOS lists WhoBrokeMyMac. It works so far.")
        screen_off()
        ended = []

        def stop(slept):
            if not ended and job.poll() is not None:
                ended.append(time.time())
            return bool(ended) and (slept or time.time() - ended[0] > 600)

        _, sleeps, samples = watch(stop, minutes * 60 + 1200)
        verdict, why = judge(ended[0] if ended else time.time(), sleeps, samples, delay)
        print(f"Job ended at {clock(ended[0])}." if ended else "The job hadn't ended yet.")
        print(f"{verdict}: {why}")
        return 0 if verdict == "PASS" else 1
    finally:
        if job.poll() is None:
            job.terminate()


if __name__ == "__main__":
    args = sys.argv[1:]
    try:
        if args[:1] == ["quick"]:
            sys.exit(quick(int(args[1]) if len(args) > 1 else 90))
        if args[:1] == ["a"]:
            sys.exit(round_a())
        if args[:1] == ["b"]:
            sys.exit(round_b(float(args[1]) if len(args) > 1 else 10))
    except KeyboardInterrupt:
        print("\nStopped.")
        sys.exit(130)
    print(__doc__)
    sys.exit(2)
