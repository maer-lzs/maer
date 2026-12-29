# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
"""Runs the built suite once on every runtime, split over several simulators
at the same time, one runtime after the other. Each simulator is a process
of its own with its own settings, keychain, database and player, so suites
stay whole and serial inside their part.

  verteilt.py <built products> <store> <durations.json> <measured.json> <tree> <runtime>=<udid>,<udid> ...

What was green at the same tree counts: a run that was cut short, or had a
red, is taken up where it stopped, and only the missing suites run. A suite
that was red at this tree before is named, never silently green.
A part that hangs is ended; the suites it had not finished run once more,
on the other simulators where there are any. A part whose simulator did not
start the app runs once more on that one, booted anew and with no other part
beside it.

The cases come from the built suite itself (-enumerate-tests), never from a
list: a new suite is in a part without an entry. Every part has to run
exactly the cases it was given; a part that ends without its closing line
counts as not measured. Ends with 0 when every part is green, 1 on a red,
3 when a part was not measured. Prints one line per part and the counts.
With LAUF_SUITEN, a file that names suites one per line (MaerTests/<Suite>),
only their cases are split and counted; one the built suite does not hold is
named, and the run is never green.
Each part says how long its cases took, how long the run around them and how
long the whole call. A case over three seconds that langsame-faelle.txt does
not name is named at the end; it turns nothing red."""
import glob, json, os, re, shutil, signal, subprocess, sys, threading, time

# No cache beside the scripts: a new file there is an open tree.
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rote

XB = os.environ.get("LAUF_XCODEBUILD", "xcodebuild").split()
SIMCTL = os.environ.get("LAUF_SIMCTL", "xcrun simctl").split()
CHILDREN = []
RAN = re.compile(r"Test run with (\d+) tests? in ")
DEFAULT_SECONDS = 0.05
STANDS_S = float(os.environ.get("LAUF_STEHT_S", "240"))
NAMED = re.compile(r'[◇✔✘➜] Test ')
LAST = re.compile(r'◇ Test (.+) started\.')
# A case left out, or ended by itself with Test.cancel. The name ends with a
# quote or a bracket, so a title that holds one of the words is read whole.
LEFT_OUT = re.compile(r'➜ Test .+?[")] (?:skipped|was cancelled after \S+ seconds?)(?:: "(.*?)")?')
# A case that is red, also in a suite that never came to its end.
RED_CASE = re.compile(r'✘ Test (?!run with )(.+?) (?:recorded an issue|failed after)')
SUITE = re.compile(r'([✔✘]) Suite "?([^"\n]+?)"? (?:passed|failed) after')
# A case with its seconds; several arguments say their number in between.
TOOK = re.compile(r'[✔✘] Test (".+?"|[^"\s]\S*\)) (?:with \d+ test cases? )?(?:passed|failed) after ([\d.]+) seconds')
WHOLE = re.compile(r"[✔✘] Test run with .+? after ([\d.]+) seconds")
SLOW_S = 3.0
SLOW_KNOWN = os.path.join(os.path.dirname(os.path.abspath(__file__)), "langsame-faelle.txt")
# What xcodebuild says when the simulator did not start the app.
NO_START = "Simulator device failed to launch"


def end(*_):
    for child in CHILDREN:
        if child.poll() is None:
            child.terminate()
    os._exit(143)


def call(args, log, stands=None):
    env = {k: v for k, v in os.environ.items() if k not in ("MAER_SERVER_ACCESS_FILE", "TEST_RUNNER_MAER_SERVER_ACCESS")}
    with open(log, "w") as out:
        child = subprocess.Popen(["nice", "-n", "10", *XB, *args], stdout=out, stderr=subprocess.STDOUT, env=env)
        CHILDREN.append(child)
        # A part that names no further case for this long waits for something
        # that never comes; it is ended and counts as not measured. The log
        # itself is no sign, the system writes into it on and on. Before the
        # first case the start of the app has three times as long.
        named, since = 0, time.time()
        with open(log, errors="replace") as read:
            while child.poll() is None:
                time.sleep(1)
                new = len(NAMED.findall(read.read()))
                if new:
                    named, since = named + new, time.time()
                elif stands and time.time() - since > (stands if named else stands * 3):
                    child.terminate()
                    child.wait()
                    return None
        return child.returncode


def boot_anew(udid):
    """Whether it booted is no answer here: the part says it."""
    for args in (["shutdown", udid], ["bootstatus", udid, "-b"]):
        child = subprocess.Popen([*SIMCTL, *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        CHILDREN.append(child)
        child.wait()


def suites_of(cases):
    """The cases by their outermost suite, the unit a part is given."""
    found = {}
    for case in cases:
        found.setdefault("/".join(case.split("/")[:2]), []).append(case)
    return found


def split(suites, count, seconds):
    """Longest suite first, each to the part with the least time so far."""
    parts = [[0.0, []] for _ in range(count)]
    cost = {s: seconds.get(s, DEFAULT_SECONDS * len(cases)) for s, cases in suites.items()}
    for suite in sorted(suites, key=lambda s: (-cost[s], s)):
        part = min(parts, key=lambda p: p[0])
        part[0] += cost[suite]
        part[1].append(suite)
    return [part[1] for part in parts if part[1]]


def durations(bundle):
    """Seconds per outermost suite from a result bundle; empty when unread."""
    said = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle], capture_output=True, text=True)
    found = {}
    try:
        nodes = json.loads(said.stdout)["testNodes"]
    except (ValueError, KeyError):
        return found
    while nodes:
        node = nodes.pop()
        if node.get("nodeType") == "Test Case" and node.get("nodeIdentifier"):
            suite = "MaerTests/" + node["nodeIdentifier"].split("/")[0]
            # A case with several arguments says their mean, not their sum.
            each = [c.get("durationInSeconds") or 0 for c in node.get("children", []) if c.get("nodeType") == "Arguments"]
            found[suite] = found.get(suite, 0) + (sum(each) or node.get("durationInSeconds") or 0)
        else:
            nodes.extend(node.get("children", []))
    return found


def new_slow_ones(slow):
    """The lines for the cases over the limit that the list does not name."""
    try:
        known = {line.strip() for line in open(SLOW_KNOWN, encoding="utf-8") if not line.startswith("#")}
    except OSError:
        known = set()
    return [f"verteilt: neu ueber {SLOW_S:.0f} s: {case} {max(times.values()):.1f} s ({', '.join(sorted(times))})"
            for case, times in sorted(slow.items(), key=lambda s: -max(s[1].values())) if case not in known]


def main():
    products, store, kept, kept_green, tree = sys.argv[1:6]
    runtimes = [(a.split("=")[0], a.split("=")[1].split(",")) for a in sys.argv[6:]]
    signal.signal(signal.SIGTERM, end)
    signal.signal(signal.SIGINT, end)
    runs = sorted(glob.glob(os.path.join(products, "*.xctestrun")), key=os.path.getmtime)
    if not runs:
        print("verteilt: nicht gemessen, keine gebaute Suite"); return 3
    base = ["test-without-building", "-xctestrun", runs[-1]]
    listed = os.path.join(store, "faelle.json")
    # A simulator just booted on a busy machine may answer without a case; it
    # is asked again after a pause, and the log of a failed answer is kept.
    cases = []
    for attempt in range(3):
        log = os.path.join(store, "faelle.log")
        call([*base, "-destination", "id=" + runtimes[0][1][0], "-enumerate-tests", "-test-enumeration-style", "flat",
              "-test-enumeration-format", "json", "-test-enumeration-output-path", listed], log)
        try:
            cases = [t["identifier"] for v in json.load(open(listed))["values"] for t in v["enabledTests"]]
        except (OSError, ValueError, KeyError):
            cases = []
        if cases: break
        shutil.copy(log, os.path.join(os.path.dirname(store), f"faelle-{time.strftime('%Y%m%d-%H%M%S')}-{attempt + 1}.log"))
        if os.path.exists(listed): os.remove(listed)
        if attempt < 2: time.sleep(float(os.environ.get("LAUF_TICK_S", "30")))
    if not cases:
        print("verteilt: nicht gemessen, die Suite nennt keinen Fall"); return 3
    suites = suites_of(cases)
    gone = []
    if os.environ.get("LAUF_SUITEN"):
        wanted = set(open(os.environ["LAUF_SUITEN"]).read().split())
        suites = {suite: own for suite, own in suites.items() if suite in wanted}
        cases = [case for own in suites.values() for case in own]
        asked, built = ({name.split("/", 1)[-1] for name in names} for names in (wanted, suites))
        try:
            gone = rote.not_built(asked, built)
        except (OSError, subprocess.CalledProcessError):
            # Without the test files every name that is not built is named.
            gone = sorted(asked - built)
        print(f"verteilt: {len(suites)} von {len(suites) + len(gone)} verlangten Suiten sind gebaut"
              + (f", nicht gelaufen: {', '.join(gone)}" if gone else ""), flush=True)
        if not cases:
            print("verteilt: nicht gemessen, die Suite kennt keine der gewaehlten Suiten"); return 3
    try:
        known = json.load(open(kept))
    except (OSError, ValueError):
        known = {}
    # Green and red suites of this tree, per runtime. Another tree, or another
    # list of cases, begins empty.
    try:
        before = json.load(open(kept_green))
    except (OSError, ValueError):
        before = {}
    if before.get("tree") != tree or before.get("cases") != len(cases):
        before = {"tree": tree, "cases": len(cases), "green": {}, "red": {}}
    measured, slow, lock = {}, {}, threading.Lock()

    def keep(runtime, green, red):
        with lock:
            before["green"][runtime] = sorted((set(before["green"].get(runtime, [])) | set(green)) - set(red))
            before["red"][runtime] = sorted(set(before["red"].get(runtime, [])) | set(red))
            with open(kept_green, "w") as out:
                json.dump(before, out, indent=0)

    def part(name, runtime, udid, chosen, hung, unstarted=None):
        want, began = sum(len(suites[s]) for s in chosen), time.time()
        log, bundle = os.path.join(store, name + ".log"), os.path.join(store, name + ".xcresult")
        shutil.rmtree(bundle, ignore_errors=True)
        rc = call([*base, "-destination", "id=" + udid, "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
                   "-resultBundlePath", bundle, *["-only-testing:" + s for s in chosen]], log, STANDS_S)
        text = open(log, errors="replace").read()
        said = RAN.findall(text)
        ran = int(said[-1]) if said else None
        # Nothing ran, so nothing is kept; the second time it is not measured.
        if unstarted is not None and rc and not ran and NO_START in text and not NAMED.search(text):
            print(f"verteilt: Teil {name}: der Simulator startete die App nicht, danach einmal einzeln neu", flush=True)
            unstarted.append((name, runtime, udid, chosen, hung))
            return "nicht gestartet"
        # Suites are told apart by the name of their type; one with a title of
        # its own is not found and runs again.
        ends = {}
        for mark, suite in SUITE.findall(text):
            if "MaerTests/" + suite in chosen and ends.get("MaerTests/" + suite) != "✘":
                ends["MaerTests/" + suite] = mark
        red = [s for s, mark in ends.items() if mark == "✘"]
        # A red said before a part hung or was cut off stays a red.
        state = "rot" if red or RED_CASE.search(text) else "nicht gemessen" if rc is None or ran is None or (rc == 0 and ran != want) else "gruen" if rc == 0 else "rot"
        # A red case whose suite never ended is kept under its own name, so a
        # later run at this tree still says that something was red.
        if state == "rot" and not red:
            red = sorted({"MaerTests/Fall_" + re.sub(r"\W+", "_", case).strip("_") for case in RED_CASE.findall(text)})
        green = chosen if state == "gruen" else [s for s, mark in ends.items() if mark == "✔"]
        if rc is None:
            last = LAST.findall(text)
            print(f"verteilt: Teil {name}: steht seit {STANDS_S:.0f} s, zuletzt begonnen: {last[-1] if last else '-'}", flush=True)
            hung.append(udid)
        # A case the runtime or a condition leaves out, or that ends itself,
        # counts as run in the closing line; it is said apart, with its reason.
        left_out = LEFT_OUT.findall(text)
        for reason in sorted(set(left_out)):
            print(f"verteilt: Teil {name}: {left_out.count(reason)} ausgelassen: {reason or 'ohne Grund'}", flush=True)
        took = [(case.strip('"'), float(seconds)) for case, seconds in TOOK.findall(text)]
        with lock:
            for case, seconds in took:
                if seconds > SLOW_S: slow.setdefault(case, {})[runtime] = seconds
        whole = WHOLE.findall(text)
        if took and whole:
            print(f"verteilt: Teil {name}: in den Faellen {sum(s for _, s in took):.0f} s, im Lauf {float(whole[-1]):.0f} s, im Aufruf {time.time() - began:.0f} s", flush=True)
        keep(runtime, green, red)
        print(f"verteilt: Teil {name}: {state}, Faelle {ran if ran is not None else '-'} von {want}, {time.time() - began:.0f} s", flush=True)
        if state == "gruen":
            with lock:
                measured.setdefault(runtime, {}).update(durations(bundle))
        return state

    # One runtime after the other: six simulators at once overloaded the audio
    # of the Mac and its services, and cases failed or never came back.
    result = 0
    for runtime, udids in runtimes:
        was_red = before["red"].get(runtime, [])
        for suite in was_red:
            print(f"verteilt: Laufzeit {runtime}: {suite} war an diesem Baum schon rot", flush=True)
        had = set(before["green"].get(runtime, [])) & set(suites)
        if had:
            print(f"verteilt: Laufzeit {runtime}: {sum(len(suites[s]) for s in had)} Faelle an diesem Baum schon gruen", flush=True)
        free, number, saw_red = list(udids), 0, False
        for turn in range(2):
            left = {s: c for s, c in suites.items() if s not in set(before["green"].get(runtime, []))}
            if not left or not free: break
            chosen = split(left, len(free), known.get(runtime, {}))
            if sorted(s for p in chosen for s in p) != sorted(left):
                print("verteilt: nicht gemessen, die Teile decken die Suite nicht"); return 3
            hung, unstarted, states, threads = [], [], [], []
            for udid, own in zip(free, chosen):
                number += 1
                threads.append(threading.Thread(target=lambda *a: states.append(part(*a)), args=(f"{runtime}-{number}", runtime, udid, own, hung, unstarted)))
            for thread in threads: thread.start()
            for thread in threads: thread.join()
            for again in unstarted:
                boot_anew(again[2])
                states.append(part(*again))
            saw_red = saw_red or "rot" in states
            # Only a part that hung is given out again; a red stays a red.
            if saw_red or not hung: break
            free = [u for u in udids if u not in hung] or udids
        green = sum(len(suites[s]) for s in before["green"].get(runtime, []) if s in suites)
        print(f"verteilt: Laufzeit {runtime}: {green} von {len(cases)} Faellen", flush=True)
        if saw_red: result = 1 if result == 0 else result
        elif green != len(cases): result = 3
    for line in new_slow_ones(slow): print(line, flush=True)
    if gone and result == 0: result = 3
    for runtime, seconds in measured.items():
        known.setdefault(runtime, {}).update(seconds)
    with open(kept, "w") as out:
        json.dump(known, out, indent=0, sort_keys=True)
    return result


if __name__ == "__main__":
    sys.exit(main())
