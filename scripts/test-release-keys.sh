#!/bin/sh
# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
#
# test-release-keys.sh: the witnesses of scripts/release-keys.sh. Runs the
# script as Xcode runs its build phase, with the environment of an archive,
# a Release build that is no archive and a Debug build, and with the keys
# set or empty. Each set key carries a probe value, and no output may name
# one. ReleaseKeysFenceTests reads the script as text inside the simulator,
# where no process can be started; this file runs it. It is run by hand,
# like scripts/lauf/test-lauf.sh, not by the suite. Prints one line per
# case and exits non-zero when any case goes the wrong way.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/release-keys.sh"
failures=0
ok() { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; failures=$((failures + 1)); }

# Runs the script with CONFIGURATION, ACTION and the three keys; prints its
# exit code, then its output.
run() {
    env -i PATH=/usr/bin:/bin SRCROOT="$ROOT" CONFIGURATION="$1" ACTION="$2" \
        MAER_JAMENDO_CLIENT_ID="$3" MAER_PODCASTINDEX_KEY="$4" MAER_PODCASTINDEX_SECRET="$5" \
        /bin/sh "$SCRIPT" 2>&1
}
probe_free() { ! echo "$1" | grep -q "probe-"; }

out="$(run Release install probe-j probe-k probe-s)"; rc=$?
if [ $rc = 0 ] && [ -z "$out" ]; then ok "1 an archive with every key builds, silent"
else fail "1 an archive with every key builds, silent" "rc=$rc $out"; fi

out="$(run Release install probe-j probe-k "")"; rc=$?
if [ $rc = 1 ] && echo "$out" | grep -q "MAER_PODCASTINDEX_SECRET" && ! echo "$out" | grep -q "MAER_JAMENDO_CLIENT_ID" \
    && echo "$out" | grep -q "^error: " && probe_free "$out"; then
    ok "2 an archive with one key empty stops, names that key and no value"
else fail "2 an archive with one key empty stops, names that key and no value" "rc=$rc $out"; fi

out="$(run Release install "" "" "")"; rc=$?
if [ $rc = 1 ] && echo "$out" | grep -q "MAER_JAMENDO_CLIENT_ID MAER_PODCASTINDEX_KEY MAER_PODCASTINDEX_SECRET" \
    && echo "$out" | grep -q "Config"; then
    ok "3 an archive without keys stops and names all three and the folder"
else fail "3 an archive without keys stops and names all three and the folder" "rc=$rc $out"; fi

out="$(run Release build "" "" "")"; rc=$?
if [ $rc = 0 ] && [ -z "$out" ]; then ok "4 a Release build that is no archive builds without keys"
else fail "4 a Release build that is no archive builds without keys" "rc=$rc $out"; fi

out="$(run Debug install "" "" "")"; rc=$?
if [ $rc = 0 ] && [ -z "$out" ]; then ok "5 a Debug build builds without keys"
else fail "5 a Debug build builds without keys" "rc=$rc $out"; fi

echo "failures: $failures"
[ "$failures" -eq 0 ]
