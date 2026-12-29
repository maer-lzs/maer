#!/usr/bin/env python3
# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
"""The selection of the run script: from a change to the test files to run.

`auswahl.py [--basis REV] [--kopf REV] [--nur PREFIX] [--voll]` prints one
line per decision, or with `--texte DIR` the selection of the text gate:
  datei <TestFile>    a test file under MaerTests/ to run
  voll                a build file changed: the full run
  art: doku           only documents changed
  art: pakete         only tools/fences and tools/rules changed: the run ends
                      after its first stage, no suite of the app reads them
  ui: ja              a path of the journeys changed
  keine UI-Tests: kein Pfad der Liste beruehrt
  keine eigene Suite getroffen: <path>
  filter <regex>      --texte: the fences of tools/fences that read a document
  faelle <n>          --texte: how many cases those fences have
  bleibt <TestFile>   --texte: a suite of the app that reads one and is left
                      for the selection, since it needs a simulator

The one map from file to suite:
  - a changed test file selects itself; one without a suite, a helper,
    selects the suites that name one of its types, through other helpers too;
  - a changed string catalog selects the test files that name it;
  - a changed Swift source selects every test file that names one of its
    types or its file name, read at the base for a deleted or renamed file
    and at the head otherwise;
  - a change under tools/ outside the two packages selects the test files
    that name its folder; the fences of tools/fences always run before;
  - karte.txt maps path prefixes to test files, each line with its reason;
  - the fences always run: every test file that reads the whole source
    (sourceFiles, allSources, a directory walk) and those in zaeune.txt;
  - a change of a document runs every test file that reads one (a path of
    the docs, the changelog or a readme, or the docs asked for);
  - the measurements in nur-voll.txt run only with --voll;
  - project, package, xcconfig, Info.plist and entitlements select the full
    run, since a type name finds nothing there and the effect reaches all.
With `--faelle DIR` it prints how many cases stand written below a folder.
With `--seit TREE` it measures from the tree of a red full run, for a
correction after it: a project file that changed in nothing but the version
counts for nothing; a path of no known group, and a helper whose users
cannot be told, print `voller Lauf: <path>` and nothing else counts; the
suites that read a document always run, and a test file that changed runs
also when it is a measurement.
Without --kopf the head is the working tree, uncommitted changes included.
"""
import functools
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = "MaerTests/"
UI_PREFIXES = ("Sources/Views/", "Sources/Localizable.xcstrings", "MaerWidgets/", "LiveActivityWidget/", "MaerUITests/")
# The packages of the fences and of the pure rules, whose tests run in the
# first stage of every run.
PACKAGES = ("tools/fences/", "tools/rules/")
# What no build of the app and no case of it reads: the run script and the
# hooks, which their testbeds and the fences ask, and the pictures and forms
# of the repository. The other scripts are phases of the build.
BESIDE_THE_APP = ("scripts/lauf.sh", "scripts/lauf/", "scripts/hooks/", "screenshots/", ".github/")
STAMP = re.compile(r"^(\s*(?:MARKETING_VERSION|CURRENT_PROJECT_VERSION) = )[0-9.]+;$", re.M)
DOCUMENT = re.compile(r"(^docs/|^site/|\.md$|^README)")
TYPE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|private|fileprivate|internal|open|final|nonisolated|indirect)\s+)*"
                  r"(?:class|struct|enum|actor|protocol|extension|typealias)\s+([A-Z]\w*)", re.M)


def git(*args, answers=(0,)):
    """What git says, the one place that starts it. A return outside answers
    is a failure and stops the selection: a smaller one would look whole."""
    result = subprocess.run(["git", *args], capture_output=True, text=True)
    if result.returncode not in answers:
        raise SystemExit(f"git {' '.join(args)}: {result.stderr.strip()}")
    return result.stdout


@functools.lru_cache(None)
def tests_here():
    """The paths below MaerTests in the index and beside it."""
    return git("ls-files", "--cached", "--others", "--exclude-standard", "--", TESTS).split("\n")


def is_build_file(path):
    name = os.path.basename(path)
    return (name in ("project.pbxproj", "Package.resolved") or name.endswith((".xcconfig", ".entitlements"))
            or name.endswith("Info.plist"))


def is_ui(path):
    return path.startswith(UI_PREFIXES) or "Assets.xcassets/" in path


def read_list(name):
    """Names of a list beside this file, one per line, comments dropped."""
    path = os.path.join(HERE, name)
    if not os.path.exists(path):
        return []
    return [line.split("#", 1)[0].strip() for line in open(path, encoding="utf-8")
            if line.split("#", 1)[0].strip()]


# A test file that reads the whole source is a fence: any change of a source
# can move what it counts or finds, so it runs with every selection.
WHOLE_SOURCE = re.compile(r"sourceFiles\(|allSources|enumerator\(at")


# The mark of a case at the start of its line, other attributes before it; a
# sample inside a string stands behind a quote.
CASE = re.compile(r"^[ \t]*(?:@\w+(?:\([^)\n]*\))?\s+)*@Test\b", re.M)


def is_suite(text):
    """Whether a test file has a case of its own; one without is a helper and
    never runs by itself. A sample in a comment is no case."""
    return bool(CASE.search(text)) or any(
        "XCTestCase" in line and not line.lstrip().startswith("//") for line in text.split("\n"))


DOCUMENT_READER = re.compile(r'needsTheDocs|"docs/|"CHANGELOG\.md"|"README')


def document_readers():
    """Every test file that reads a document: it names a path of the docs,
    the changelog or a readme, or asks for the docs. They run with every
    change of a document, derived and not listed, so a new reader runs too
    (15 readers stood outside the selection of such a change, 21.12.2026)."""
    found = set()
    for path in tests_here():
        if path.endswith(".swift") and DOCUMENT_READER.search(content(None, path)):
            found.add(os.path.basename(path)[:-6])
    return found


# How a fence of tools/fences names a document, a page of the site included.
FENCE_READER = re.compile(r'"docs["/]|"CHANGELOG\.md"|"README|"site["/]|"\.md"|PublicTexts\.(?!carriesDash)')
APP_READER = re.compile(DOCUMENT_READER.pattern + r'|"site/')


def swift_files(folder):
    for place, _, names in sorted(os.walk(folder)):
        for name in sorted(names):
            if name.endswith(".swift"):
                yield name[:-6], content(None, os.path.join(place, name))


def text_gate(tree):
    """The selection of the text gate, read from the files of the tree, which
    need not be a worktree: the group TextGate, and outside it every suite
    whose block of the file reads a document, so a new reader runs without an
    entry in a list. A helper that reads one makes readers of the suites that
    name it. A block with cases and without a suite's name stops the gate."""
    found, count = {"TextGate"}, 0
    blocks = []
    for _, text in swift_files(os.path.join(tree, "tools/fences/Tests")):
        blocks += re.split(r"^(?=extension |struct |enum |@Suite)", text, flags=re.M)
    helpers = {name for block in blocks if FENCE_READER.search(block) and not CASE.search(block)
               for name in re.findall(r"^(?:enum|struct) (\w+)", block)} - {"PublicTexts"}
    for block in blocks:
        reads = FENCE_READER.search(block) or any(re.search(rf"\b{name}\.", block) for name in helpers)
        if block.startswith("extension TextGate"):
            count += len(CASE.findall(block))
        elif reads and CASE.search(block):
            names = re.findall(r"@Suite(?:\([^\n]*\))?\s+(?:\w+\s+)*?(?:struct|class|enum) (\w+)", block)
            if not names:
                raise SystemExit(f"a fence that reads a document has no suite with a name: {block[:120]!r}")
            found.update(f"[./]{name}/" for name in names)
            count += len(CASE.findall(block))
    later = {name for name, text in swift_files(os.path.join(tree, TESTS)) if APP_READER.search(text)}
    return sorted(found), count, sorted(later)


def whole_source_fences():
    found = set()
    for path in tests_here():
        if path.endswith(".swift") and WHOLE_SOURCE.search(content(None, path)):
            found.add(os.path.basename(path)[:-6])
    return found


def read_map(existing):
    """karte.txt: `<path prefix> <TestFile> ... # reason`. A line without a
    reason, or naming a test file that is not there, stops the selection."""
    path = os.path.join(HERE, "karte.txt")
    entries = []
    if not os.path.exists(path):
        return entries
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        body, _, reason = line.partition("#")
        words = body.split()
        if not reason.strip():
            raise SystemExit(f"karte.txt:{number}: a line without its reason: {line.strip()}")
        if len(words) < 2:
            raise SystemExit(f"karte.txt:{number}: a prefix and at least one test file: {line.strip()}")
        unknown = [w for w in words[1:] if w not in existing]
        if unknown:
            raise SystemExit(f"karte.txt:{number}: no such test file: {' '.join(unknown)}")
        entries.append((words[0], words[1:]))
    return entries


def is_known(path):
    """Whether the selection after a red full run knows what a path can move:
    a test file, a source, a string catalog, a document, a fence or a rule,
    and what lies beside the app (BESIDE_THE_APP). Everything else (a build
    phase, the project, a package, a setting, a fixture, a folder added
    later) is not known, which is never "not hit"."""
    if is_build_file(path):
        return False
    if path.startswith(BESIDE_THE_APP):
        return True
    if path.startswith(PACKAGES):
        return path.split("/")[2] == "Tests" and path.endswith(".swift")
    if path.startswith((TESTS, "Sources/")):
        return path.endswith(".swift") or (path.startswith("Sources/") and path.endswith(".xcstrings"))
    return path.startswith(("docs/", "site/")) or bool(re.fullmatch(r"README[^/]*|[^/]+\.md", path))


def only_stamped(path, basis, kopf):
    """Whether a project file differs in nothing but the numbers of the version."""
    before, after = (STAMP.sub(r"\1;", content(rev, path)) for rev in (basis, kopf))
    return path.endswith("project.pbxproj") and bool(after) and before == after


def users_untold(path):
    """Whether the search by name can miss a user of a test file: what it
    declares for others has no name to look for (a conformance, an init, a
    subscript, an operator), or it is a helper nobody names."""
    for block in re.split(r"^(?=\S)", content(None, path), flags=re.M):
        if re.match(r"\s*$|//|/\*|[)}\]#\"]|(?:@\w+ )?import |(?:(?:@\w+|nonisolated)\s+)*(?:private|fileprivate) |@\w+(?:\(.*\))?\s*$", block):
            continue
        head = re.match(r"(?:@\w+\s+|nonisolated\s+)*extension [\w.]+\s*(:?)", block)
        if head and (head.group(1) or re.search(r"^    (?!private |fileprivate )(?:\w+ )*(?:init\b|subscript\b|func [^\w`])", block, re.M)):
            return True
        if not head and not helper_names(block)[0]:
            return True
    return not is_suite(content(None, path)) and not users_of([path], None)


def helpers_among(names):
    """The names whose file stands in the working tree and has no suite."""
    found = set()
    for path in tests_here():
        if path.endswith(".swift") and os.path.basename(path)[:-6] in names and not is_suite(content(None, path)):
            found.add(os.path.basename(path)[:-6])
    return found


def users_of(paths, kopf, through_suites=False):
    """The test files with a suite that name a type of these helpers, through
    other helpers too; if asked, through the blocks without a case as well
    that a suite holds beside its cases and that name one."""
    found, asked, waiting = set(), set(), [(path, content(kopf, path)) for path in paths]
    while waiting:
        path, text = waiting.pop()
        if (path, text) in asked:
            continue
        asked.add((path, text))
        words, members = helper_names(text)
        named = (files_naming(kopf, words) | files_naming(kopf, members, words=False)) - {os.path.basename(path)[:-6]}
        named = {name for name in named if uses(name, words, members)}
        more = helpers_among(named)
        found |= named - more
        for p in tests_here():
            if p.endswith(".swift") and os.path.basename(p)[:-6] in more:
                waiting.append((p, content(kopf, p)))
            elif through_suites and p.endswith(".swift") and os.path.basename(p)[:-6] in named:
                beside = [block for block in re.split(r"^(?=\S)", content(kopf, p), flags=re.M)
                          if not CASE.search(block) and names_one(block, words, members)]
                waiting += [(p, "".join(beside))] if beside else []
    return found


def names_one(text, words, members):
    """Whether code names one of these; a mention in a comment is no use."""
    code = "\n".join(line for line in text.split("\n") if not line.lstrip().startswith("//"))
    return not words.isdisjoint(re.findall(r"\w+", code)) or any(member in code for member in members)


def uses(name, words, members):
    """Whether a test file in the working tree names one of these. A file read
    elsewhere counts."""
    paths = [p for p in tests_here() if os.path.basename(p) == name + ".swift" and os.path.exists(p)]
    return not paths or names_one("\n".join(content(None, p) for p in paths), words, members)


def helper_names(text):
    """What a test file names to use a helper: the words it declares at the
    top level, and the members it adds to a type declared elsewhere, as they
    are written: with the type of a suite, behind a dot for any other. The
    extended type alone says nothing, it may be one of the system."""
    names, members = set(), set()
    for block in re.split(r"^(?=\S)", text, flags=re.M):
        head = re.match(r"(?:@\w+\s+|nonisolated\s+)*extension (\w+)", block)
        if head:
            of = head.group(1) if head.group(1).endswith("Tests") else ""
            names.update([of] if of else [])
            members.update(f"{of}.{name}" for name in re.findall(r"^    (?:@\w+\s+)*(?:(?:static|nonisolated|mutating)\s+)*(?:func|var|let|enum|struct) (\w+)", block, re.M))
        else:
            names.update(re.findall(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:final|nonisolated|indirect)\s+)*"
                                    r"(?:class|struct|enum|actor|protocol|typealias|func|let|var)\s+(\w+)", block))
    return names, members


def with_users(names, kopf, through_suites=False):
    """The names, each helper among them replaced by the suites that use it. A
    suite that holds a helper beside its cases stays, with its users."""
    paths = [p for p in tests_here() if p.endswith(".swift") and os.path.basename(p)[:-6] in names]
    return (names - helpers_among(names)) | users_of(paths, kopf, through_suites)


def test_files(rev):
    """The test files at a revision, or in the working tree for None."""
    if rev is None:
        out = git("ls-files", "--cached", "--others", "--exclude-standard", "--", TESTS)
    else:
        out = git("ls-tree", "-r", "--name-only", rev, "--", TESTS)
    return {os.path.basename(p)[:-6] for p in out.split("\n") if p.endswith(".swift")}


@functools.lru_cache(None)
def content(rev, path):
    if rev is None:
        try:
            return open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            return ""
    return git("show", f"{rev}:{path}")


def names_of(rev, path):
    """The type names a Swift file declares, and its file name."""
    names = set(TYPE.findall(content(rev, path)))
    stem = os.path.basename(path)[:-6].split("+", 1)[0]
    if re.fullmatch(r"\w+", stem):
        names.add(stem)
    return names


def files_naming(rev, names, words=True):
    if not names:
        return set()
    args = ["grep", "-l", "-F"] + (["-w"] if words else [])
    for name in sorted(names):
        args += ["-e", name]
    if rev is None:
        args += ["--untracked", "--", TESTS]
    else:
        args += [rev, "--", TESTS]
    # git grep ends with 1 when no file names the type.
    out = git(*args, answers=(0, 1))
    found = set()
    for line in out.split("\n"):
        path = line.split(":", 1)[1] if rev is not None and ":" in line else line
        if path.endswith(".swift"):
            found.add(os.path.basename(path)[:-6])
    return found


def changes(basis, kopf, only):
    args = ["diff", "--name-status", "-M", basis] + ([kopf] if kopf else [])
    if kopf is None:
        # Untracked files of the working tree count as added.
        extra = [("A", p, p) for p in git("ls-files", "--others", "--exclude-standard").split("\n") if p]
    else:
        extra = []
    found = []
    for line in git(*args).split("\n"):
        if not line.strip():
            continue
        parts = line.split("\t")
        status = parts[0][0]
        old, new = (parts[1], parts[2]) if status in "RC" else (parts[1], parts[1])
        found.append((status, old, new))
    found += extra
    if only:
        found = [c for c in found if c[1].startswith(only) or c[2].startswith(only)]
    return found


def main():
    args = sys.argv[1:]
    def option(name):
        if name in args:
            i = args.index(name)
            return args[i + 1] if i + 1 < len(args) else None
        return None
    full = "--voll" in args
    kopf = option("--kopf")
    only = option("--nur")
    if option("--texte"):
        filters, count, later = text_gate(option("--texte"))
        for name in filters:
            print(f"filter {name}")
        print(f"faelle {count}")
        for name in later:
            print(f"bleibt {name}")
        return 0
    if option("--faelle"):
        print(sum(len(CASE.findall(text)) for _, text in swift_files(option("--faelle"))))
        return 0
    os.chdir(git("rev-parse", "--show-toplevel").strip())
    existing = test_files(None)
    fences = read_list("zaeune.txt")
    measurements = read_list("nur-voll.txt")
    unknown = [n for n in fences + measurements if n not in existing]
    if unknown:
        raise SystemExit(f"zaeune.txt or nur-voll.txt: no such test file: {' '.join(unknown)}")
    mapping = read_map(existing)

    if full:
        for name in sorted(existing):
            print(f"datei {name}")
        return 0

    since = option("--seit")
    basis = since or option("--basis")
    if not basis:
        basis = git("merge-base", "origin/dev", kopf or "HEAD").strip()
    at_head = test_files(kopf)
    chosen, lines = set(fences) | whole_source_fences(), []
    whole, ui, all_documents = False, False, True
    changed = changes(basis, kopf, only)
    if since:
        changed = [c for c in changed if c[0] != "M" or not only_stamped(c[2], basis, kopf)]
        untold = {p for c in changed for p in c[1:] if not is_known(p)}
        untold |= {old for status, old, _ in changed if status == "D" and old.startswith(TESTS)}
        untold |= {new for status, _, new in changed if status != "D" and new.startswith(TESTS) and is_known(new) and users_untold(new)}
        if untold:
            for path in sorted(untold):
                print(f"voller Lauf: {path}")
            return 0
        chosen |= document_readers()
    elif changed and all(p.startswith(PACKAGES) for c in changed for p in c[1:]):
        print("art: pakete")
        print("keine UI-Tests: kein Pfad der Liste beruehrt")
        return 0
    for status, old, new in changed:
        paths = {old, new}
        if all(p.startswith(PACKAGES) for p in paths):
            all_documents = False
            continue
        folders = {"/".join(p.split("/")[:2]) for p in paths if p.startswith("tools/") and p.count("/") > 1}
        if folders:
            chosen.update(files_naming(kopf, folders, words=False) & (existing | at_head))
        if not any(DOCUMENT.search(p) for p in paths):
            all_documents = False
        else:
            chosen.update(document_readers())
        if any(is_build_file(p) for p in paths):
            whole = True
        if any(is_ui(p) for p in paths):
            ui = True
        for prefix, files in mapping:
            if any(p.startswith(prefix) for p in paths):
                chosen.update(files)
        if any(p.endswith(".xcstrings") for p in paths):
            chosen |= with_users(files_naming(kopf, {os.path.basename(p) for p in paths}, words=False) & (existing | at_head), kopf)
        if new.startswith(TESTS) and new.endswith(".swift") and status != "D":
            name = os.path.basename(new)[:-6]
            chosen |= with_users({name}, kopf, bool(since)) if kopf is None else {name}
            if since:
                measurements = [n for n in measurements if n != name]
            continue
        if new.endswith(".swift") and not new.startswith(TESTS):
            names = names_of(basis, old) if status != "A" else set()
            if status != "D":
                names |= names_of(kopf, new)
            # A test that named the type at the base may break as well as one
            # that names it at the head: both are read.
            hits = files_naming(basis, names)
            if status != "D":
                hits |= files_naming(kopf, names)
            hits &= existing | at_head
            if hits:
                chosen.update(hits)
            else:
                lines.append(f"keine eigene Suite getroffen: {new}")
    # A helper never runs by itself, and a file deleted but not staged is not
    # there: neither may reach the list of suites.
    chosen -= helpers_among(chosen)
    if whole:
        print("voll")
    if changed and all_documents:
        print("art: doku")
    for name in sorted(chosen - set(measurements)):
        print(f"datei {name}")
    for line in lines:
        print(line)
    print("ui: ja" if ui else "keine UI-Tests: kein Pfad der Liste beruehrt")
    return 0


if __name__ == "__main__":
    sys.exit(main())
