#!/usr/bin/env python3
# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
#
# optimizer-probe.py: whether the build setting still takes the fault of the
# Swift optimizer away. Run before every archive and at every new Xcode.
#
# The optimizer of Swift 6.4 breaks some forms of a task (Swift issues 92698,
# 93209, 95520), and `OTHER_SWIFT_FLAGS` of the app and the widgets carries
# the setting below against it. It is an inner switch of the compiler, and
# nobody promises that it stays. This builds `optimizer-probe.swift` for the
# Mac as a Release is built, once without the setting and once with it, and
# runs each form several times. A hang counts as broken.
#
# Two lines: the versions, and one of the four answers with its exit code.
#   0  breaks without the setting and holds with it: archive
#   1  breaks with the setting: it works no more, no archive
#   2  not measured: a build or a run did not come about
#   3  holds without the setting too: the fault is healed, the setting can go
#
# Usage: optimizer-probe.py [--setting "<flags>"] [--level -O]
#        optimizer-probe.py --self-check
# `--setting` tries another setting, `--level` another level of optimizing.
#
# It writes only into a temporary folder, which it removes, and needs no
# network. A signal is caught in the probe, so no crash report is written.
import argparse
import os
import shlex
import subprocess
import sys
import tempfile

# The setting of the project; ProjectFenceTests holds the two together.
SETTING = "-Xllvm -dse-memoryssa-scanlimit=0"
FORMS = ["tupleInDoCatch", "varSetAgain", "varEmptyFirst", "varInTuple", "varStruct", "varInGroupBody"]
RUNS, ROUNDS, LONGEST = 3, 1000, 15
SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "optimizer-probe.swift")


class NotMeasured(Exception):
    pass


def answer(without, with_it):
    """The exit code and its sentence. Each side names per form how many of
    its runs broke."""
    still = [form for form in FORMS if with_it[form]]
    broken = [form for form in FORMS if without[form]]
    if still:
        return 1, "NO ARCHIVE: the setting works no more, broken with it: " + ", ".join(still)
    if not broken:
        return 3, "HEALED: every form holds without the setting too, it can go"
    whole = [form for form in FORMS if form not in broken]
    return 0, f"GOOD: {len(broken)} of {len(FORMS)} forms break without the setting, all hold with it" + (
        "; whole without it: " + ", ".join(whole) if whole else "")


def version(command):
    try:
        out = subprocess.run(command, capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.TimeoutExpired):
        return "unknown"
    return " ".join(out.split("Target:")[0].split()) or "unknown"


def build(folder, name, level, flags):
    program = os.path.join(folder, name)
    command = ["xcrun", "swiftc", level, "-whole-module-optimization", "-swift-version", "6", "-parse-as-library",
               "-module-cache-path", os.path.join(folder, "modules"), *flags, SOURCE, "-o", program]
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=50, env={**os.environ, "TMPDIR": folder})
    except (OSError, subprocess.TimeoutExpired) as error:
        raise NotMeasured(f"the probe did not build {name} the setting: {type(error).__name__}")
    if done.returncode or not os.path.exists(program):
        said = [line for line in done.stderr.splitlines() if line.strip()] or [f"exit {done.returncode}"]
        raise NotMeasured(f"the probe did not build {name} the setting: {said[0].strip()}")
    return program


def broken_runs(program, form):
    broken = 0
    for _ in range(RUNS):
        try:
            code = subprocess.run([program, form, str(ROUNDS)], capture_output=True, timeout=LONGEST).returncode
        except subprocess.TimeoutExpired:
            return broken + 1
        except OSError as error:
            raise NotMeasured(f"the probe did not start: {type(error).__name__}")
        if code == 2:
            raise NotMeasured(f"the probe does not know the form {form}")
        broken += code != 0
    return broken


def measure(level, flags):
    with tempfile.TemporaryDirectory(prefix="optimizer-probe-") as folder:
        programs = [build(folder, "without", level, []), build(folder, "with", level, flags)]
        return answer(*({form: broken_runs(program, form) for form in FORMS} for program in programs))


def self_check():
    none, every = dict.fromkeys(FORMS, 0), dict.fromkeys(FORMS, RUNS)
    one = {**none, FORMS[0]: 1}
    cases = [("breaks without, holds with", every, none, 0), ("one form alone still breaks without", one, none, 0),
             ("breaks with", every, one, 1), ("breaks with alone", none, one, 1), ("holds both ways", none, none, 3)]
    wrong = [name for name, without, with_it, code in cases if answer(without, with_it)[0] != code]
    print("self-check: " + ("ok" if not wrong else "FAIL " + ", ".join(wrong)))
    return 1 if wrong else 0


def main():
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--setting", default=SETTING)
    parser.add_argument("--level", default="-O")
    parser.add_argument("--self-check", action="store_true")
    # A value that begins with a dash reads as an option unless it is joined.
    words = sys.argv[1:]
    for name in ("--setting", "--level"):
        if name in words[:-1]:
            at = words.index(name)
            words[at:at + 2] = [f"{name}={words[at + 1]}"]
    asked = parser.parse_args(words)
    if asked.self_check:
        return self_check()
    print(version(["xcrun", "swiftc", "--version"]) + ", " + version(["xcodebuild", "-version"]), flush=True)
    try:
        code, sentence = measure(asked.level, shlex.split(asked.setting))
    except NotMeasured as error:
        code, sentence = 2, f"NOT MEASURED: {error}"
    print(sentence)
    return code


if __name__ == "__main__":
    sys.exit(main())
