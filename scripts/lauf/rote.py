# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
"""The red cases of a run, by the name xcodebuild takes. A log names a case by
its title; the test files of the working tree say which suite and function
carry it. A case is written <runtime>:<Suite>/<function>(<labels>).

  rote.py voll <protocol> <measured.json> <tree> <log> ...
                                         a split run that ended: how many cases
                                         ran on each runtime and which were red
                                         (keine when all were green); a green
                                         part needs no log, the suites kept as
                                         green have to add up to every case
  rote.py nachlauf <suites> <protocol> <measured.json> <tree> <log> ...
                                         the same of a run of chosen suites
                                         (a file, MaerTests/<Suite> per line):
                                         on each runtime as many cases ran as
                                         the test files hold in them
  rote.py rot <runtime> <log>            the red cases of one log
  rote.py da <cases>                     whether each still stands in the tree
  rote.py gelaufen <runtime> <log> <cases>
                                         whether each that was red on this
                                         runtime ran in the log
  rote.py ausgelassen <log>              how many of the suites asked for (one
                                         per line on standard input, without
                                         MaerTests/) ran in the log, and those
                                         that did not, by name

Ends with 1 and the reason when a full run did not end on both runtimes, when
a case has no name of its own, or when the logs name fewer issues than their
closing line counts: lines of two writers can tear each other."""
import collections, json, os, re, subprocess, sys

RUNTIMES = ("27", "18.6")
RED = re.compile(r'✘ Test (".*?"|[^"\s]\S*) (?:with \d+ test cases? )?(?:recorded an issue(?:.*? at (\w+)\.swift:\d+)?'
                 r'|failed after [\d.]+ seconds with (\d+) issues?(?: \(including (\d+) known)?)')
CLOSING = re.compile(r"Test run with (\d+) tests? in .*?(?:passed|failed) after [\d.]+ seconds"
                     r"(?: with (\d+) (known )?issues?(?: \(including (\d+) known)?)?")
RED_SUITE = re.compile(r'✘ Suite (\w+) failed after')
PART = re.compile(r"^verteilt: Teil ((\S+)-\d+): (gruen|rot|nicht gemessen), Faelle (\S+) von (\d+)", re.M)
KIND = re.compile(r"\b(?:struct|class|enum|actor|extension) (\w+)")
TITLE = re.compile(r'@Test\(\s*"((?:[^"\\]|\\.)*)"')
SUITE_TITLE = re.compile(r'@Suite\(\s*"((?:[^"\\]|\\.)*)"[^{]*?\b(?:struct|class|enum|actor) (\w+)')
# What a log says of a suite or a case, whichever way it ended.
SAID_SUITE = re.compile(r'[◇✔✘➜━] Suite (".*?"|[^"\s]\S*) (?:started|passed|failed|skipped)')
SAID_CASE = re.compile(r'[◇✔✘➜━] Test (?:case passing .*? to )?(".*?"|[^"\s]\S*\)) (?:started|passed|failed|skipped|recorded|with)')


def cases_of(name, text):
    """The cases of a test file as (id, title or None, file). A type holds the
    lines up to the closing brace at its own indentation."""
    held, found, mark, quoted = [], [], None, False
    for line in text.split("\n"):
        opens = line.count('"""') % 2 == 1
        if quoted or line.lstrip().startswith("//"):
            quoted = quoted != opens
            continue
        quoted = opens
        indent, bare = len(line) - len(line.lstrip()), line.strip()
        while held and bare.startswith("}") and held[-1][0] >= indent:
            held.pop()
        if re.match(r"(?:@\w+(?:\(.*?\))?\s+)*@Test\b", bare):
            mark = ""
        elif mark is None:
            kind = KIND.search(bare.split("{")[0])
            if kind and bare.endswith("{") and not re.match(r"(?:\w+ )*(?:func|var|let|case) ", bare):
                held.append((indent, kind.group(1)))
        if mark is None:
            continue
        mark += line + "\n"
        head = re.search(r"\bfunc (\w+|`[^`]+`)(?:<[^>]*>)?\((.*)", mark, re.S)
        if head and closes(head.group(2)) is not None:
            labels = [p.split()[0].rstrip(":") + ":" for p in arguments(head.group(2)[:closes(head.group(2))])]
            title = TITLE.search(mark[:head.start()])
            path = [suite for _, suite in held] + [f"{head.group(1)}({''.join(labels)})"]
            found.append(("/".join(path), title and plain(title.group(1)), name))
            mark = None
    return found


def closes(text):
    """Where the bracket opened before the text closes, or None."""
    depth = 1
    for at, sign in enumerate(text):
        depth += (sign in "([{") - (sign in ")]}")
        if depth == 0:
            return at
    return None


def arguments(text):
    """The arguments of a signature, split at the commas outside of brackets."""
    parts, depth = [""], 0
    for sign in text:
        depth += (sign in "([{<") - (sign in ")]}>")
        if sign == "," and depth == 0:
            parts.append("")
        else:
            parts[-1] += sign
    return [part.strip() for part in parts if part.strip()]


def plain(title):
    return title.replace("\\", "")


def files_here():
    """The test files of the working tree as (name, text)."""
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=True).stdout.strip()
    return [(file[:-6], read(os.path.join(at, file))) for at, _, files in os.walk(os.path.join(top, "MaerTests"))
            for file in sorted(files) if file.endswith(".swift")]


def cases_here():
    return [case for name, text in files_here() for case in cases_of(name, text)]


def cases_under(name, cases):
    """The cases a name asks for: a suite, one inside another, or one case,
    also without its arguments."""
    return [case for case in cases if (case[0] + "/").startswith(name + "/") or case[0].split("(")[0] == name]


def why_none(name, files, cases):
    """Why a name that no case stands under runs nothing: the suite that holds
    it, or that nothing is called so. None for a type beside the suites, which
    a selection names with its file and which holds no case."""
    last = name.split("/")[-1]
    held_by = sorted({"/".join(path[:path.index(last)]) for path in (case[0].split("/")[:-1] for case in cases) if last in path[1:]})
    if held_by:
        return "steht in " + ", ".join(held_by)
    if "/" not in name and any(re.search(rf"\b(?:struct|class|enum|actor|extension) {re.escape(name)}\b", text) for _, text in files):
        return None
    return "keine Suite dieses Namens"


def not_built(names, built):
    """The names asked for that the built suite does not hold, with the
    reason. One inside a suite that is asked for as well runs with it."""
    files = files_here()
    cases = [case for name, text in files for case in cases_of(name, text)]
    gone = []
    for name in sorted(set(names) - set(built)):
        if cases_under(name, cases):
            gone.append(name)
            continue
        why = why_none(name, files, cases)
        if why and not (why.startswith("steht in ") and set(why[9:].split(", ")) & set(built)):
            gone.append(f"{name} ({why})")
    return gone


def left_out(log, names):
    """How many of the names asked for left a trace in the log, of how many,
    and those that left none: a wrong name, or one of a suite inside another,
    runs nothing, and xcodebuild says so with no word. A torn line hides one
    trace of a suite, so its own line or that of any of its cases counts."""
    files = files_here()
    cases = [case for name, text in files for case in cases_of(name, text)]
    text = read(log)
    suites, said = set(SAID_SUITE.findall(text)), {plain(case) for case in SAID_CASE.findall(text)}
    titles = {kind: f'"{title}"' for _, source in files for title, kind in SUITE_TITLE.findall(source)}
    spoken = {case[0]: f'"{case[1]}"' if case[1] is not None else case[0].split("/")[-1] for case in cases}
    often = collections.Counter(spoken.values())
    ran, missing = 0, []
    for name in dict.fromkeys(names):
        last, own = name.split("/")[-1], cases_under(name, cases)
        if last in suites or titles.get(last) in suites \
                or any(spoken[case[0]] in said and (often[spoken[case[0]]] == 1 or case[0].split("(")[0] == name.split("(")[0]) for case in own):
            ran += 1
        elif own:
            missing.append(name)
        else:
            why = why_none(name, files, cases)
            if why:
                missing.append(f"{name} ({why})")
    return ran, ran + len(missing), missing


def case_now(name, cases):
    """The case of this id in the tree; one whose arguments changed is the
    only function of its name in its suite. None when it is gone."""
    same = [case for case in cases if case[0] == name] \
        or [case for case in cases if case[0].split("(")[0] == name.split("(")[0]]
    return same[0] if len(same) == 1 else None


def read(path):
    with open(path, encoding="utf-8", errors="replace") as file:
        return file.read()


def issues_of(closing):
    """The issues a closing line counts, the known ones aside."""
    _, count, known, among = closing
    return 0 if known or not count else int(count) - int(among or 0)


def red_in(log, cases):
    """The ids of the red cases of a log."""
    text = read(log)
    lines, ends, files = collections.Counter(), collections.Counter(), collections.defaultdict(set)
    for name, file, count, known in RED.findall(text):
        if count:
            ends[name] += int(count) - int(known or 0)
        else:
            lines[name] += 1
            files[name].update([file] if file else [])
    named = sum(max(lines[name], ends[name]) for name in lines | ends)
    closing = CLOSING.findall(text)
    if closing and named < issues_of(closing[-1]):
        sys.exit(f"{os.path.basename(log)} nennt {named} von {issues_of(closing[-1])} Fehlern beim Namen")
    suites = set(RED_SUITE.findall(text))
    found = set()
    for name in lines | ends:
        title = plain(name[1:-1]) if name.startswith('"') else None
        fits = [c for c in cases if (c[1] == title if title is not None else c[1] is None and c[0].split("/")[-1] == name)]
        for narrower in ([c for c in fits if c[2] in files[name]], [c for c in fits if suites & set(c[0].split("/"))]):
            fits = narrower or fits
        if len(fits) != 1:
            sys.exit(f"der rote Fall {name} gehoert zu {len(fits)} Faellen der Testdateien")
        found.add(fits[0][0])
    return found


def whole_run(protocol, measured, tree, logs, suites=None):
    """How many cases ran per runtime and the red ones, from the lines
    verteilt.py prints, what it kept of the tree and the logs of its parts.
    With suites, a run of only these: every case of them has to have run."""
    said, cases = read(protocol), cases_here()
    chosen = suites and {line.split("/")[1] for line in read(suites).split()}
    wanted = suites and sum(case[0].split("/")[0] in chosen for case in cases)
    try:
        kept = json.loads(read(measured))
    except (OSError, ValueError):
        sys.exit(f"{measured} ist nicht lesbar: der Baum des Laufs ist nicht belegt")
    if kept.get("tree") != tree:
        sys.exit("der letzte verteilte Lauf mass einen anderen Baum")
    ran, red = {}, {runtime: set() for runtime in RUNTIMES}
    for runtime in RUNTIMES:
        total = re.search(rf"^verteilt: Laufzeit {re.escape(runtime)}: \d+ von (\d+) Faellen", said, re.M)
        had = re.search(rf"^verteilt: Laufzeit {re.escape(runtime)}: (\d+) Faelle an diesem Baum schon gruen", said, re.M)
        if not total:
            sys.exit(f"die Laufzeit {runtime} lief nicht zu Ende")
        ran[runtime] = int(had.group(1)) if had else 0
        for part, of, state, count, want in PART.findall(said):
            if of != runtime:
                continue
            if state == "nicht gemessen" or count != want:
                sys.exit(f"Teil {part} lief nicht zu Ende: {count} von {want} Faellen")
            ran[runtime] += int(want)
            if state == "gruen":
                continue
            own = [log for log in logs if log.endswith(part + ".log")]
            if len(own) != 1:
                sys.exit(f"{len(own)} Protokolle fuer den roten Teil {part}")
            closing = CLOSING.findall(read(own[0]))
            if not closing or closing[-1][0] != count:
                sys.exit(f"{os.path.basename(own[0])} ist nicht das Protokoll des Teils {part}")
            here = red_in(own[0], cases)
            if not here:
                sys.exit(f"Teil {part} ist rot und nennt keinen roten Fall")
            red[runtime] |= here
        if ran[runtime] != int(total.group(1)):
            sys.exit(f"die Laufzeit {runtime} lief nicht zu Ende: {ran[runtime]} von {total.group(1)} Faellen")
        if suites and ran[runtime] != wanted:
            sys.exit(f"auf {runtime} liefen {ran[runtime]} Faelle, die gewaehlten Suiten haben {wanted}")
        # What the run kept as red names the same suites, or the logs are
        # those of another run.
        was = kept.get("red", {}).get(runtime, [])
        strange = {case.split("/")[0] for case in red[runtime]} - {suite.split("/")[1] for suite in was}
        if strange and not any("/Fall_" in suite for suite in was):
            sys.exit(f"rot in den Protokollen, nicht im Lauf: {' '.join(sorted(strange))}")
        # A suite red at this tree in an earlier run and green now: which of
        # its cases it was is no longer said, so all of them count.
        for suite in re.findall(rf"^verteilt: Laufzeit {re.escape(runtime)}: MaerTests/(\S+) war an diesem Baum schon rot", said, re.M):
            if any(case.split("/")[0] == suite for case in red[runtime]):
                continue
            all_of_it = {c[0] for c in cases if c[0].split("/")[0] == suite}
            if not all_of_it:
                sys.exit(f"{suite} war an diesem Baum schon rot und ist keine Suite der Testdateien")
            red[runtime] |= all_of_it
    named = [f"{runtime}:{case}" for runtime in RUNTIMES for case in sorted(red[runtime])]
    for runtime in RUNTIMES if not named else ():
        green = {suite.split("/")[1] for suite in kept.get("green", {}).get(runtime, [])}
        held = sum(case[0].split("/")[0] in green for case in cases)
        if kept.get("red", {}).get(runtime) or held != ran[runtime]:
            sys.exit(f"gemessen sind auf {runtime} nur {held} von {ran[runtime]} Faellen als gruen")
    print("gelaufen=" + ",".join(f"{r}:{ran[r]}" for r in RUNTIMES), f"rot={len(named)}", "rote=" + (",".join(named) or "keine"))


def main():
    what, rest = sys.argv[1], sys.argv[2:]
    if what == "voll":
        whole_run(*rest[:3], rest[3:])
    elif what == "nachlauf":
        whole_run(*rest[1:4], rest[4:], rest[0])
    elif what == "rot":
        print(",".join(f"{rest[0]}:{case}" for case in sorted(red_in(rest[1], cases_here()))))
    elif what == "da":
        here = cases_here()
        gone = [case for case in rest[0].split(",") if not case_now(case.split(":", 1)[1], here)]
        if gone:
            sys.exit("nicht mehr in den Testdateien: " + " ".join(gone))
    elif what == "ausgelassen":
        ran, asked, missing = left_out(rest[0], sys.stdin.read().split("\n")[:-1])
        print(f"{ran} von {asked} gelaufen" + (f", nicht gelaufen: {', '.join(missing)}" if missing else ""))
        sys.exit(1 if missing else 0)
    elif what == "gelaufen":
        runtime, log, wanted = rest
        text, here = plain(read(log)), cases_here()
        for case in wanted.split(","):
            of, name = case.split(":", 1)
            if of != runtime:
                continue
            name, title, _ = case_now(name, here) or (name, None, None)
            said = f'"{title}"' if title is not None else name.split("/")[-1]
            if not re.search(r"(?:[◇✔━] Test (?:case passing .*? to )?)" + re.escape(said) + r" ", text):
                sys.exit(f"der rote Fall {case} lief nicht")


if __name__ == "__main__":
    main()
