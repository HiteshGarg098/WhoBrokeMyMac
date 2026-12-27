#!/usr/bin/env python3
"""Does Keep awake really keep this Mac awake? Run these from your own terminal:

    scripts/awake-test.py jobs  1 to 2 minutes, nothing to click. Real jobs that finish, fail, crash or pause.
    scripts/awake-test.py sleep About 12 minutes, nothing to click. The Mac stays awake for a job, then really sleeps.

Those two need scripts/build-app.sh --testing first. These use the app you have open, and you click in it:

    scripts/awake-test.py quick 2 minutes, screen on. Is it tied to the one job you pick?
    scripts/awake-test.py a     WhoBrokeMyMac off. The Mac should go to sleep.
    scripts/awake-test.py b     WhoBrokeMyMac waits for a 10-minute job. The Mac should sleep only after it.

For sleep, a and b, leave the Mac alone with the lid open once the screen goes dark. The script changes no settings.
"""
import http.server, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac")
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


def holders():
    """The process numbers macOS lists as stopping sleep."""
    text = subprocess.run(["pmset", "-g", "assertions"], capture_output=True, text=True).stdout
    return {int(m[1]) for m in re.finditer(r"^\s*pid (\d+)\(.+?\): \[\w+\] \S+ PreventUserIdleSystemSleep ", text, re.M)}


def hold(pid, *more):
    return subprocess.Popen([APP, "--hold-job", str(pid), *more], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)


def built():
    if not os.path.exists(APP):
        print("Run scripts/build-app.sh --testing first.")
    return os.path.exists(APP)


class Slow(http.server.BaseHTTPRequestHandler):
    """Sends a file over about 20 seconds. /broken stops halfway."""
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "200000")
        self.end_headers()
        for _ in range(50 if self.path == "/broken" else 100):
            self.wfile.write(b"x" * 2000)
            self.wfile.flush()
            time.sleep(0.2 if self.path != "/broken" else 0.36)

    def log_message(self, *_):
        pass


def jobs():
    """Each job gets its own copy of the app, which picks it from its own list. macOS's list is the judge."""
    if not built():
        return 1
    top, server = tempfile.mkdtemp(), http.server.ThreadingHTTPServer(("127.0.0.1", 0), Slow)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url, lines, lock, started = f"http://127.0.0.1:{server.server_port}", {}, threading.Lock(), []

    def run(name, command, during=None, unlisted=False, code=0, env=None):
        folder = os.path.join(top, name.replace(" ", "-"))
        os.mkdir(folder)
        problems, facts, job, app = [], [], None, None
        try:
            job = subprocess.Popen(command, cwd=folder, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
            app = hold(job.pid, *(["--unlisted"] if unlisted else []))
            started.extend([job, app])
            said = app.stdout.readline().strip()
            facts.append(said)
            if app.stdout.readline().strip() != "HOLDING":
                problems.append("the app never held it")
                return
            time.sleep(0.3)
            if job.poll() is not None:
                problems.append("the job ended before it could be checked")
                return
            if app.pid not in holders():
                problems.append("macOS doesn't list it")
            if during:
                threading.Thread(target=during, args=(job, app), daemon=True).start()
            looks = 0
            while job.poll() is None:
                held = app.pid in holders()
                if name == "the app crashes" and app.poll() is not None:
                    time.sleep(0.5)
                    if app.pid in holders():
                        problems.append("still held after the crash")
                    if job.poll() is not None:
                        problems.append("the job died with the app")
                    facts.append("macOS dropped the request, and the job carried on")
                    return
                if not held and job.poll() is None:
                    time.sleep(0.3)
                    if job.poll() is None:
                        problems.append("let go while the job was running")
                        return
                looks += 1
                time.sleep(0.5)
            end = time.time()
            if (job.returncode == 0) != (code == 0):
                problems.append(f"the job ended with {job.returncode}, which isn't what this test needs")
            while app.pid in holders() and time.time() - end < 5:
                time.sleep(0.1)
            if app.pid in holders():
                problems.append("still held 5 s after the end")
            elif app.poll() is not None:
                problems.append("the app closed, so letting go proves nothing")
            facts.append(f"held at all {looks} looks, let go {time.time() - end:.1f} s after the end")
        except Exception as e:
            problems.append(repr(e))
        finally:
            with lock:
                lines[name] = problems
                print("FAIL" if problems else "ok  ", f"{name}:", "; ".join(problems + facts), flush=True)
            for p in (job, app):
                if p and p.poll() is None:
                    p.kill()

    def pause(job, _):
        job.send_signal(signal.SIGSTOP)
        time.sleep(6)
        job.send_signal(signal.SIGCONT)

    with open(os.path.join(top, "Makefile"), "w") as f:
        f.write("all:\n" + "\t/bin/sleep 5\n" * 4)
    env = dict(os.environ)
    if os.path.isdir("/Applications/Xcode.app"):
        env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    cases = [
        ("a job that finishes", ["/bin/sleep", "20"]),
        ("a longer one beside it", ["/bin/sleep", "32"]),
        ("a job that is killed", ["/bin/sleep", "300"], lambda j, _: (time.sleep(6), j.kill()), False, 1),
        ("a job that is paused and resumed", ["/bin/sleep", "20"], pause),
        ("a download", ["/usr/bin/curl", "-sf", "-o", "file", url + "/file"]),
        ("a download that fails", ["/usr/bin/curl", "-sf", "-o", "file", url + "/broken"], None, False, 1),
        ("a build with several steps", ["/usr/bin/make", "-f", os.path.join(top, "Makefile")], None, False, 0, env),
        ("a real Swift build", ["/usr/bin/swift", "build", "-j", "2", "--package-path", ROOT, "--scratch-path", os.path.join(top, "build")], None, False, 0, env),
        ("a script picked on its own page", ["/usr/bin/python3", "-c", "import time; time.sleep(20)"], None, True, 0, env),
        ("the app crashes", ["/bin/sleep", "40"], lambda _, a: (time.sleep(3), a.kill())),
    ]
    if shutil.which("npm"):
        with open(os.path.join(top, "package.json"), "w") as f:
            json.dump({"name": "test", "version": "1.0.0", "scripts": {"build": "/bin/sleep 20"}}, f)
        cases.append(("an npm build", [shutil.which("npm"), "--prefix", top, "run", "build"]))
    if shutil.which("ffmpeg"):
        cases.append(("a video encode", [os.path.realpath(shutil.which("ffmpeg")), "-loglevel", "quiet", "-re", "-f", "lavfi", "-i", "testsrc=size=320x240:rate=10", "-t", "20", "out.mp4"]))
    threads = [threading.Thread(target=run, args=c) for c in cases]
    try:
        for t in threads:
            t.start()
        for t in threads:
            t.join()
    finally:
        for p in started:
            if p.poll() is None:
                p.kill()
        server.shutdown()
        shutil.rmtree(top, ignore_errors=True)
    failed = sum(1 for p in lines.values() if p) + len(cases) - len(lines)
    print("PASS: every job was held to its end and no longer." if not failed else f"FAIL: {failed} of {len(cases)}")
    return 1 if failed else 0


def real_sleep(minutes):
    """One run answers both questions: awake during the job, and asleep after it under the same conditions."""
    if not built():
        return 1
    print("The Mac must stay awake for a job, then go to sleep by itself.")
    wait_until_clear()
    job = subprocess.Popen(["/bin/sleep", str(int(minutes * 60))])
    app = hold(job.pid)
    try:
        print(app.stdout.readline().strip())
        if app.stdout.readline().strip() != "HOLDING":
            print("FAIL: the app never held the job.")
            return 1
        print(f"Holding for a {minutes:g}-minute job. Come back in {minutes + 5:g} minutes, then press a key to see the result.")
        screen_off()
        ended = []

        def stop(slept):
            if not ended and job.poll() is not None:
                ended.append(time.time())
            return bool(ended) and (slept or time.time() - ended[0] > 900)

        _, sleeps, samples = watch(stop, minutes * 60 + 1200)
        end = ended[0] if ended else time.time()
        after = [s for s in sleeps if s[0] >= end - 1]
        verdict, why = judge(end, sleeps, samples, after[0][0] - end if after else 0)
        why = why.split("\nWithout")[0]
        if verdict == "PASS":
            why += f"\nNothing else kept it awake for at least {span(longest_alone([s for s in samples if s[0] <= end]))} in a row."
        print(f"Job ended at {clock(end)}.\n{verdict}: {why}")
        return 0 if verdict == "PASS" else 1
    finally:
        for p in (job, app):
            if p.poll() is None:
                p.kill()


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
        if args[:1] == ["jobs"]:
            sys.exit(jobs())
        if args[:1] == ["sleep"]:
            sys.exit(real_sleep(float(args[1]) if len(args) > 1 else 8))
        if args[:1] == ["a"]:
            sys.exit(round_a())
        if args[:1] == ["b"]:
            sys.exit(round_b(float(args[1]) if len(args) > 1 else 10))
    except KeyboardInterrupt:
        print("\nStopped.")
        sys.exit(130)
    print(__doc__)
    sys.exit(2)
