#!/bin/bash
# Mär — an audio player for self-hosted open ecosystems
# Copyright (C) 2026 Laurenz Schröder
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms apply — see LICENSE-ADDITIONAL-TERMS
#
# lauf.sh: the one way to run the unit tests and to push.
#   auswahl [--basis REV] [--nur-zeigen]  the selection after the change
#   voll [--nur-zeigen]                   the whole suite on iOS 27
#   abschluss                             the whole suite on 27, then 18.6,
#                                         on own simulators, the app reset
#                                         (erased only when new); green
#                                         writes the note at the head
#   texte                                 the selection of the staged change
#                                         in a throwaway worktree of the
#                                         staged tree; green marks the tree
#                                         for the commit hook
#   push <zweig|dev|nachzug|doku>         checks the note and pushes
#   wiederhole <Suite[/Fall]> [Anzahl]   one case many times in one run,
#                                         then three cold runs; counts reds
#   release <tag> <build> [--sha S] [--main]
#                                         the one way to a tag and to main:
#                                         the commit is the GitSHA of the
#                                         uploaded build, on origin/dev, with
#                                         the note of the final run (a commit
#                                         from before this script needs none),
#                                         the tag new, main only forward to it;
#                                         origin only, never another remote
#   aufraeumen [Zweig ...]                deletes branches on the server that
#                                         dev holds whole and no worktree
#                                         holds; without a name shows them
# Every run: at least LAUF_MIN_GB GiB free (25), waits while a foreign simulator
# is booted, no parallel testing, nice 10 for xcodebuild and the processes of
# its simulator, no access file, the store of the run
# removed afterwards (green, red or aborted), the build state kept. The full
# and the final run wait for a quiet machine: at least 50 % CPU free over
# 120 s and at least 20 % memory free; the load stands in the note only.
#
# Limits, named: the pre-push hook knows this script by LAUF_PUSH=1, and a
# note under refs/notes/lauf can be written by hand with git notes add. Both
# can be faked; the hook keeps the habit, not a will. The notes are pushed,
# so whoever reviews reads them.
set -u
ROOT="$(git rev-parse --show-toplevel)" || exit 2
cd "$ROOT" || exit 2
XB="${LAUF_XCODEBUILD:-xcodebuild}"
SIMCTL="${LAUF_SIMCTL:-xcrun simctl}"
SYSCTL="${LAUF_SYSCTL:-sysctl}"
TOP="${LAUF_TOP:-top}"
MEMORY_PRESSURE="${LAUF_MEMORY_PRESSURE:-memory_pressure}"
MIN_GB="${LAUF_MIN_GB:-25}"
FENSTER_S="${LAUF_FENSTER_S:-120}"
CPU_FREI_MIN="${LAUF_CPU_FREI:-50}"
SPEICHER_FREI_MIN="${LAUF_SPEICHER_FREI:-20}"
ABLAGE_ROOT="${LAUF_ABLAGE:-$HOME/Developer/maer-lauf/ablage}"
BAU_ROOT="${LAUF_BAU:-$HOME/Developer/maer-lauf/bau}"
TEMP_ROOTS="${LAUF_TEMP_ROOTS:-/private/tmp/ /tmp/ /private/var/folders/ /var/folders/}"
WARTE_S="${LAUF_WARTE_S:-1800}"
TICK_S="${LAUF_TICK_S:-30}"
SIM_ARBEIT="${LAUF_SIM:-C1F0240C-E988-41D2-9081-4CFF0B8EA34B}"
SIM_27_NAME="${LAUF_SIM_27_NAME:-Maer-Abschluss-27}"
SIM_18_NAME="${LAUF_SIM_18_NAME:-Maer-Abschluss-18}"
SIM_DEVICES="${LAUF_SIM_DEVICES:-$HOME/Library/Developer/CoreSimulator/Devices}"
SILENT_DEVICE="${LAUF_STILLES_GERAET:-BlackHole2ch_UID}"
ARCHIVE_ROOT="${LAUF_ARCHIVE:-$HOME/Library/Developer/Xcode/Archives}"
NM="${LAUF_NM:-xcrun nm}"
DEMANGLE="${LAUF_DEMANGLE:-xcrun swift-demangle --simplified}"
STRINGS="${LAUF_STRINGS:-strings}"
NOTES=refs/notes/lauf
AUSWAHL="python3 -I $ROOT/scripts/lauf/auswahl.py"

say() { echo "lauf: $*"; }
stop() { echo "lauf: $*" >&2; exit "${2:-1}"; }
# A git that ends with an error has not answered: what it did not say is
# neither an empty list nor an equal tree. Every call reads its end, or says
# beside it with "git:" why the end does not matter. A measurement returns
# 0 yes, 1 no, 2 not measured, with this reason; a question of the hook that
# was not measured gets no answer (answer), and a run stops.
unmeasured() { echo "git $1 scheiterte: nicht gemessen"; }
# The short form of a commit for a message; the given name without one.
short() { git rev-parse --short "$1" 2>/dev/null || echo "$1"; }
# The last known origin/dev lies further back than the real one, so more
# commits are measured, not fewer: the run goes on and says so.
fetch_or_say() { git fetch -q origin 2>/dev/null || say "origin nicht erreicht, gemessen gegen den letzten bekannten Stand"; }

space() {
    local free
    free="$(python3 -c "import shutil,sys; print(shutil.disk_usage(sys.argv[1]).free // 2**30)" "$ROOT")"
    [ "$free" -ge "$MIN_GB" ] || stop "zu wenig Platz: frei $free GiB, verlangt $MIN_GB GiB" 3
}

sim_json() { $SIMCTL list devices -j 2>/dev/null; }

# The udid of a simulator by name or udid.
sim_id() {
    sim_json | python3 -c "
import json, sys
want = sys.argv[1]
for devices in json.load(sys.stdin)['devices'].values():
    for d in devices:
        if want in (d['name'], d['udid']):
            print(d['udid']); sys.exit(0)
sys.exit(1)" "$1"
}

# Waits while a booted simulator that is not the run's own stands; stops with
# its name once the wait is over.
wait_for_foreign() {
    local own="$1" waited=0 foreign
    while :; do
        foreign="$(sim_json | python3 -c "
import json, sys
own = sys.argv[1]
for devices in json.load(sys.stdin)['devices'].values():
    for d in devices:
        if d['state'] == 'Booted' and d['udid'] != own:
            print(d['name'] + ' (' + d['udid'] + ')'); sys.exit(0)" "$own")"
        [ -z "$foreign" ] && return 0
        [ "$waited" -ge "$WARTE_S" ] && stop "fremder Simulator gebootet: $foreign, Abbruch nach $waited s" 4
        [ "$waited" = 0 ] && say "fremder Simulator gebootet: $foreign, ich warte"
        sleep "$TICK_S"; waited=$((waited + TICK_S))
    done
}

# The load over one minute, only a number for the note: on macOS it counts
# the threads waiting for the disk as well, and a backup drives it far over
# the number of cores while the CPU stays mostly free (measured 02.12.2026:
# load 16, CPU 60 to 80 % free). sysctl prints the decimal mark of the locale
# (16,83); the note keeps a dot.
load_now() { $SYSCTL -n vm.loadavg | LC_ALL=C awk '{print $2}' | tr , .; }

# The free CPU in whole percent over the window: top takes two samples
# FENSTER_S apart, the second averages the window; the first counts since
# the boot and is not read. -1 when top answers nothing.
cpu_free() {
    $TOP -l 2 -n 0 -s "$FENSTER_S" 2>/dev/null | LC_ALL=C awk '/CPU usage/ { v = $7 }
        END { sub(/%/, "", v); sub(/,/, ".", v); if (v == "") print -1; else print int(v) }'
}
# The free memory in whole percent, as memory_pressure prints it; -1 when it
# answers nothing.
memory_free() {
    $MEMORY_PRESSURE 2>/dev/null | LC_ALL=C awk -F': ' '/free percentage/ { v = $2 }
        END { sub(/%/, "", v); if (v == "") print -1; else print int(v) }'
}

# Waits while the machine is loud: less than CPU_FREI_MIN percent CPU free
# over the window, or less than SPEICHER_FREI_MIN percent memory free. Stops
# with both measured once the wait is over. A run under heavy load measures
# nothing, red or green. The space is held before, by space().
wait_for_quiet() {
    local start=$SECONDS waited said="" cpu mem load state when="${1:-}"
    while :; do
        cpu="$(cpu_free)"; mem="$(memory_free)"; load="$(load_now)"
        if [ "$cpu" -ge "$CPU_FREI_MIN" ] && [ "$mem" -ge "$SPEICHER_FREI_MIN" ]; then
            [ -z "$when" ] && LOAD_START="$load"
            return 0
        fi
        waited=$((SECONDS - start))
        state="CPU frei $cpu % ueber $FENSTER_S s (verlangt $CPU_FREI_MIN), Speicher frei $mem % (verlangt $SPEICHER_FREI_MIN), Last $load"
        [ "$waited" -ge "$WARTE_S" ] && stop "die Maschine ist laut${when:+ $when}: $state, Abbruch nach $waited s" 5
        [ -z "$said" ] && { say "die Maschine ist laut: $state, ich warte"; said=1; }
        sleep "$TICK_S"
    done
}
LOAD_START=""

# The runtime of a simulator, as its key in the list of devices.
sim_runtime() {
    sim_json | python3 -c "
import json, sys
for runtime, devices in json.load(sys.stdin)['devices'].items():
    if any(d['udid'] == sys.argv[1] for d in devices):
        print(runtime); sys.exit(0)
sys.exit(1)" "$1"
}

# The final run resets the app instead of erasing the simulator: the first
# boot after an erase drives the load of the Mac far over a hundred for some
# minutes. Every bundle of the app goes (the runner of the UI tests as well),
# its permissions and the keychain are reset, and the container of the app
# group is emptied while the simulator is shut down. Any failing step stops.
APP_PREFIX=fm.maer.
APP_ID=fm.maer.app
APP_GROUP=group.fm.maer.app
GROUP_META=.com.apple.mobile_container_manager.metadata.plist
# The bundles of the app installed on a booted simulator. A list that cannot
# be read fails; it is not an empty list.
app_bundles() {
    local list
    list="$($SIMCTL listapps "$1" 2>/dev/null)" || return 1
    printf '%s' "$list" | plutil -convert json -o - - 2>/dev/null | python3 -c "
import json, sys
try: apps = json.load(sys.stdin)
except ValueError: sys.exit(1)
for key in sorted(apps):
    if key.startswith(sys.argv[1]): print(key)" "$APP_PREFIX"
}
# An uninstall can answer 0 and leave the bundle (iOS 18.6 right after the
# boot), so the list is asked again after each round.
reset_app() {
    local udid="$1" name="$2" id dir ids round
    BOOTED_SIM="$udid"
    $SIMCTL bootstatus "$udid" -b >/dev/null 2>&1 || stop "$name liess sich nicht booten" 2
    ids="$(app_bundles "$udid")" || stop "die Liste der Apps auf $name liess sich nicht lesen" 2
    ids="$(printf '%s\n' "$APP_ID" $ids | sort -u)"
    for round in 1 2 3; do
        for id in $ids; do
            $SIMCTL uninstall "$udid" "$id" >/dev/null 2>&1 || stop "$id liess sich auf $name nicht entfernen" 2
        done
        ids="$(app_bundles "$udid")" || stop "die Liste der Apps auf $name liess sich nicht lesen" 2
        [ -z "$ids" ] && break
        sleep 1
    done
    [ -z "$ids" ] || stop "auf $name bleibt installiert: $(echo $ids)" 2
    $SIMCTL privacy "$udid" reset all "$APP_ID" >/dev/null 2>&1 || stop "die Rechte auf $name liessen sich nicht zuruecksetzen" 2
    $SIMCTL keychain "$udid" reset >/dev/null 2>&1 || stop "der Schluesselbund auf $name liess sich nicht zuruecksetzen" 2
    # The simulator stays booted for the run; the app is gone, so nothing
    # holds the files of its group.
    for dir in "$SIM_DEVICES/$udid/data/Containers/Shared/AppGroup"/*/; do
        [ "$(plutil -extract MCMMetadataIdentifier raw "$dir$GROUP_META" 2>/dev/null)" = "$APP_GROUP" ] || continue
        find "$dir" -mindepth 1 -maxdepth 1 ! -name "$GROUP_META" -exec rm -rf {} + \
            || stop "die App-Gruppe auf $name liess sich nicht leeren" 2
    done
}

# Sound and microphone of a shut down simulator go to the silent device, so
# no run plays through the Mac. An erase clears this; it is written after.
silence() {
    local udid="$1" dir file
    $SIMCTL shutdown "$udid" >/dev/null 2>&1
    dir="$SIM_DEVICES/$udid/data/var/run"
    file="$dir/com.apple.coresimulator.audio.plist"
    mkdir -p "$dir" || stop "kein Ordner fuer den Ton von $udid" 2
    [ -f "$file" ] || plutil -create xml1 "$file"
    plutil -replace sim_output_device_uid -string "$SILENT_DEVICE" "$file" \
        && plutil -replace sim_input_device_uid -string "$SILENT_DEVICE" "$file" \
        && plutil -replace useHostDefaultOutputDevice -bool NO "$file" \
        && plutil -replace useHostDefaultInputDevice -bool NO "$file" \
        || stop "der Ton von $udid liess sich nicht stumm stellen" 2
}

# The processes of a simulator do not inherit nice from xcodebuild. While the
# run watched by pid goes on, launchd_sim of the udid and every process below
# it go to nice 10 each tick, the priority of xcodebuild, so a simulator
# booting late is caught as well. Only lowered, never raised, and nothing
# outside that tree.
below() {
    local p
    for p in $(pgrep -P "$1"); do echo "$p"; below "$p"; done
}
lower_simulator() {
    local udid="$1" watch="$2" root p n
    while kill -0 "$watch" 2>/dev/null; do
        for root in $(pgrep -f "launchd_sim .*$udid"); do
            for p in $root $(below "$root"); do
                n="$(ps -o ni= -p "$p" 2>/dev/null | tr -d ' ')"
                [ -n "$n" ] && [ "$n" -lt 10 ] && renice 10 -p "$p" >/dev/null 2>&1
            done
        done
        sleep "$TICK_S"
    done
}

STORE=""
CHILD=""
LOWER=""
# The simulator this run booted itself; every way out shuts it down.
BOOTED_SIM=""
# Ends the run's xcodebuild: TERM, ten seconds to end its test session,
# then KILL; xcodebuild can go on after TERM.
end_child() {
    local i
    kill -TERM "$1" 2>/dev/null || return 0
    for i in $(seq 1 20); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.5; done
    kill -KILL "$1" 2>/dev/null
}
# Removes a throwaway worktree of this script. One that stays is said with
# its path and remembered: the run ends with 6, its result standing. After a
# failed removal git no longer lists the worktree, only its folder stays.
LEFT_STANDING=""
remove_throwaway() {
    local place="$1"
    [ -n "$place" ] || return 0
    git -C "$ROOT" worktree remove --force "$place" >/dev/null 2>&1 || [ ! -e "$place" ] || {
        say "der Wegwerf-Worktree blieb stehen: $place"
        LEFT_STANDING="${LEFT_STANDING:+$LEFT_STANDING }$place"
        return 1
    }
    # git: only tidies its own list, the place itself is gone.
    git -C "$ROOT" worktree prune >/dev/null 2>&1
    return 0
}
# The end of a run that left a throwaway worktree standing.
end_standing() {
    [ -n "$LEFT_STANDING" ] || return 0
    say "stehengeblieben: $LEFT_STANDING"
    exit 6
}

cleanup() {
    [ -n "$LOWER" ] && kill "$LOWER" 2>/dev/null
    [ -n "$CHILD" ] && end_child "$CHILD"
    [ -n "$STORE" ] && rm -rf -- "$STORE"
    [ -n "$BOOTED_SIM" ] && $SIMCTL shutdown "$BOOTED_SIM" >/dev/null 2>&1
    [ -n "${TEXTE_WT:-}" ] && remove_throwaway "$TEXTE_WT"
    [ -n "${ZWISCHEN_WT:-}" ] && remove_throwaway "$ZWISCHEN_WT"
    STORE=""; CHILD=""; LOWER=""; BOOTED_SIM=""; TEXTE_WT=""; ZWISCHEN_WT=""
}
trap 'cleanup' EXIT
trap 'cleanup; exit 143' TERM INT

# Runs MaerTests on one simulator. Arguments after the udid go to xcodebuild.
run_tests() {
    local udid="$1"; shift
    mkdir -p "$ABLAGE_ROOT" "$BAU_ROOT/${udid:0:8}"
    STORE="$(mktemp -d "$ABLAGE_ROOT/lauf.XXXXXX")"
    nice -n 10 env -u MAER_SERVER_ACCESS_FILE -u TEST_RUNNER_MAER_SERVER_ACCESS \
        $XB test -scheme MaerTests -destination "id=$udid" -derivedDataPath "$BAU_ROOT/${udid:0:8}" \
        -resultBundlePath "$STORE/lauf.xcresult" -parallel-testing-enabled NO "$@" > "$STORE/lauf.log" 2>&1 &
    CHILD=$!
    lower_simulator "$udid" "$CHILD" &
    LOWER=$!
    wait "$CHILD"; local rc=$?
    kill "$LOWER" 2>/dev/null; wait "$LOWER" 2>/dev/null
    CHILD=""; LOWER=""
    grep -E 'Test run with|\*\* TEST' "$STORE/lauf.log" | tail -2
    if ! secret_in_string "$STORE/lauf.log" "$BAU_ROOT/${udid:0:8}"; then
        say "ein Geheimnis in einer Zeichenkette der App: rot"; rc=1
    fi
    # A run in which no case ran measured nothing: a selection that names
    # no suite ends with passed and 0, silently. The cases of Swift Testing
    # and of XCTest together, each by the line its runner writes.
    local ran
    ran="$(awk '/Test run with [0-9]+ tests? in / { for (i = 1; i <= NF; i++) if ($i == "with") { st += $(i + 1); break } }
               /Executed [0-9]+ tests?, / { for (i = 1; i <= NF; i++) if ($i == "Executed") { n = $(i + 1) + 0; if (n > xc) xc = n; break } }
               END { print st + xc }' "$STORE/lauf.log")"
    if [ $rc -eq 0 ] && [ "$ran" -eq 0 ]; then
        say "kein Fall gelaufen: rot"; rc=1
    fi
    # For a red note: whether the build went through (no line of the
    # compiler's errors) and how many cases ran.
    RAN="$ran"
    if grep -qE '\.swift:[0-9]+:[0-9]+: error:' "$STORE/lauf.log"; then BUILT=""; else BUILT=1; fi
    if [ $rc -ne 0 ]; then
        # The red cases by their markers, not every line with the word
        # error; the log stays in the store as the evidence of the red run.
        grep -E '✘ (Test|Suite) |Test Case .* failed|: error: |Fatal error|unexpected exit|crashed' "$STORE/lauf.log" | head -40
        local kept="$ABLAGE_ROOT/rot-$(date +%Y%m%d-%H%M%S)-${udid:0:8}.log"
        cp "$STORE/lauf.log" "$kept" && say "Beleg des roten Laufs: $kept"
    fi
    # The red cases by name, and how often a case failed (once per
    # repetition in a run that repeats).
    RED_NAMES="$(grep -o '✘ Test "[^"]*"' "$STORE/lauf.log" | sed 's/^✘ Test "//; s/"$//' | sort -u | paste -sd ';' -)"
    # A repeated run writes a start line per repetition and only issue
    # lines for a red one: a repetition (or a case) is red when an issue
    # line follows its start before the next start.
    RED_COUNT="$(awk '/^◇ Test .* started/ { if (bad) red++; bad = 0; next }
                     /^✘ Test "[^"]*" recorded an issue/ { bad = 1 }
                     END { if (bad) red++; print red + 0 }' "$STORE/lauf.log")"
    $SIMCTL --set "$HOME/Library/Developer/XCTestDevices" delete all >/dev/null 2>&1
    rm -rf -- "$STORE"; STORE=""
    return $rc
}

# The witness of the release keys (scripts/test-release-keys.sh) runs the
# check of the archive as Xcode does; the suite cannot, no process starts in
# the simulator. The final run asks it before its Release build: a check
# that prints a value or lets an empty key through leaves no note.
release_keys_witness() {
    local out
    if ! out="$(${LAUF_RELEASE_KEYS_ZEUGE:-sh "$ROOT/scripts/test-release-keys.sh"} 2>&1)"; then
        echo "$out" | grep -E '^FAIL ' | head -5
        stop "der Zeuge der Release-Schluessel ist rot: kein Vermerk" 1
    fi
}

RED_NAMES=""
RED_COUNT=0

# A secret set into a string in the app: the deprecated overload of Secret
# warns with this message. Only a place under Sources/ counts; a test sets a
# secret into a string on purpose, and a foreign deprecation stays a warning
# (a deprecation made an error breaks the build on an update of Xcode). Prints
# the places and fails when there is one. A file the build does not compile
# again prints its warning not again (measured on a second build without a
# change), but Xcode keeps its diagnostic file: the second argument, the
# build folder, is read for those of the app target (Maer.build), and one
# counts when a file of its name still stands under Sources/ (a deleted or
# renamed file leaves its old one behind).
SECRET_MESSAGE='a secret comes out only through reveal() at a door'
secret_in_string() {
    local log="$1" dd="${2:-}" hits dia name file
    hits="$(grep -F "$SECRET_MESSAGE" "$log" | grep -E '/Sources/[^:]*\.swift:[0-9]+:[0-9]+: warning: ')"
    if [ -n "$dd" ] && [ -d "$dd" ]; then
        while IFS= read -r dia; do
            name="$(basename "$dia" .dia)"
            file="$(cd "$ROOT" && find Sources -name "$name.swift" -print 2>/dev/null | head -1)"
            [ -n "$file" ] && hits="$hits${hits:+$'\n'}$file: die Diagnose des Baus traegt die Meldung"
        done < <(find "$dd" -path '*/Maer.build/*' -name '*.dia' -exec grep -l -a -F "$SECRET_MESSAGE" {} + 2>/dev/null)
    fi
    [ -z "$hits" ] && return 0
    echo "$hits" | sort -u | head -5
    return 1
}

# Whether the head changes tests. Stops when git does not say.
head_touches_tests() {
    local paths
    paths="$(git diff-tree --no-commit-id --name-only -r --root HEAD)" \
        || stop "git diff-tree scheiterte: ob der Commit Tests aendert, ist nicht gemessen, kein Vermerk" 2
    echo "$paths" | grep -qE '^(MaerTests|MaerUITests)/'
}

# The names of test hooks in a program, _testXxx and testXxx, among its
# symbols and in its text: a stripped program, as in an archive, keeps the
# names of its fields as text only. A name of the product that begins with
# test stands in scripts/lauf/release-namen.txt with its reason; an entry
# without a reason fails, as a program that is not there does.
test_hooks_in() {
    local list="$ROOT/scripts/lauf/release-namen.txt" allowed
    [ -f "$1" ] || { echo "kein Programm: $1"; return 2; }
    if [ -f "$list" ] && grep -vE '^[[:space:]]*(#|$)' "$list" | grep -vqE '^[A-Za-z0-9_]+[[:space:]]+#[[:space:]]*[^[:space:]]'; then
        echo "ein Eintrag in release-namen.txt ohne Grund: $(grep -vE '^[[:space:]]*(#|$)' "$list" | grep -vE '#[[:space:]]*[^[:space:]]' | head -1)"
        return 2
    fi
    allowed="$( [ -f "$list" ] && grep -vE '^[[:space:]]*(#|$)' "$list" | awk '{print $1}')"
    # The underscore form is the form of a test hook, never a product name.
    if echo "$allowed" | grep -q '^_'; then
        echo "ein Eintrag in release-namen.txt in Unterstrichform ist ein Test-Haken: $(echo "$allowed" | grep '^_' | head -1)"
        return 2
    fi
    { $NM -a "$1" 2>/dev/null | $DEMANGLE; $STRINGS -a "$1" 2>/dev/null; } \
        | grep -oE '(^|[^A-Za-z])_?test[A-Z][A-Za-z0-9]*' | sed -E 's/^[^_t]//' | sort -u \
        | grep -vxF -f <(printf '%s\n' $allowed "") | head -5
    return 0
}

# Builds the release program of the head and reads its symbols. On a branch
# the stamp fence of the project ends the build after the link (HEAD is not
# on origin/dev); that one line is expected, any other error is not.
release_symbols() {
    local dd="$BAU_ROOT/release" log began program hooks
    mkdir -p "$dd"; log="$(mktemp "$ABLAGE_ROOT/release.XXXXXX")"; began="$(date +%s)"
    nice -n 10 $XB build -scheme Maer -configuration Release -destination 'generic/platform=iOS' \
        CODE_SIGNING_ALLOWED=NO -derivedDataPath "$dd" > "$log" 2>&1
    if grep 'error:' "$log" | grep -qv 'HEAD is not on origin/dev'; then
        grep 'error:' "$log" | head -5; rm -f "$log"; stop "der Release-Bau ist rot: kein Vermerk" 1
    fi
    # The archive's compile carries no warning of a nonisolated place that
    # reads the main actor; the count of an archive is 0.
    local isolated
    isolated="$(grep -c 'actor-isolated' "$log")"
    if [ "$isolated" -gt 0 ]; then
        grep 'actor-isolated' "$log" | grep 'warning:' | head -3; rm -f "$log"
        stop "actor-isolated im Release-Bau: $isolated Zeilen, kein Vermerk" 1
    fi
    if ! secret_in_string "$log" "$dd"; then
        rm -f "$log"; stop "ein Geheimnis in einer Zeichenkette der App im Release-Bau: kein Vermerk" 1
    fi
    rm -f "$log"
    program="$dd/Build/Products/Release-iphoneos/Maer.app/Maer"
    # Xcode links the program again only when a source changed; the stamp
    # beside it is written on every build. The program is the head's when
    # that stamp is fresh and names the head.
    local plist="$dd/Build/Products/Release-iphoneos/Maer.app/Info.plist" stamp
    stamp="$(plutil -extract GitSHA raw "$plist" 2>/dev/null)"
    local stamped="" at=""
    stamped="$(git rev-parse --short "$stamp" 2>/dev/null)" && at="$(git rev-parse --short HEAD)" || stamped=""
    [ -f "$program" ] && [ -f "$plist" ] && [ "$(stat -f %m "$plist")" -ge "$began" ] \
        && [ -n "$stamped" ] && [ "$stamped" = "$at" ] \
        || stop "das Release-Programm ist nicht das des Kopfs (Stempel ${stamp:-keiner}): kein Vermerk" 1
    hooks="$(test_hooks_in "$program")" || stop "$hooks" 1
    [ -z "$hooks" ] || stop "Test-Haken im Release-Programm: $(echo "$hooks" | head -3 | tr '\n' ' '): kein Vermerk" 1
    say "Release-Programm ohne Test-Haken"
}

# R8, rule 10 of the coding rules (tests before the code, kontext/
# coding-regelwerk.md): the first commit of the branch that changes Sources/, or a commit
# before it, carries the note of a red selection at its content; a red
# commit may bring empty shells of a new function under Sources/, so its
# witnesses fail at the behaviour, not at the build. A branch of form, a follow-up after the review and a pure
# translation are named so and pass (form-, nachzug-, sprache-). The hook
# checks order and red, not whether the tests test the right thing.
r8_order() {
    local branch="$1" head="$2" c unproven="" proven="" list paths rc
    case "$branch" in form-*|nachzug-*|sprache-*) return 0;; esac
    git rev-parse -q --verify origin/dev >/dev/null || { echo "origin/dev fehlt hier: die Reihenfolge ist nicht gemessen"; return 2; }
    list="$(git rev-list --reverse "$head" --not origin/dev)" || { unmeasured rev-list; return 2; }
    for c in $list; do
        paths="$(git diff-tree --no-commit-id --name-only -r --root "$c")" || { unmeasured diff-tree; return 2; }
        red_note_ok "$c"; rc=$?
        [ $rc -ne 2 ] || { unmeasured "am Vermerk von $(short "$c")"; return 2; }
        if [ $rc = 0 ]; then
            proven=1
        elif echo "$paths" | grep -qE '^(MaerTests|MaerUITests)/'; then
            unproven="${unproven:-$(short "$c")}"
        fi
        if echo "$paths" | grep -q '^Sources/'; then
            [ -n "$proven" ] && return 0
            [ -n "$unproven" ] && { echo "kein roter Vermerk am Test-Commit $unproven vor dem Code $(short "$c")"; return 1; }
            echo "kein Test-Commit vor dem Code $(short "$c")"; return 1
        fi
    done
    return 0
}

# The -only-testing arguments for the top-level types of the chosen files.
# An attribute stands in a line above the type or in its own line
# (`@Suite struct`, `@MainActor @Suite struct`, `@Suite(.serialized) final
# class`); a suite whose attribute stood in its line was dropped without a
# word before. A private helper type is no suite.
types_of_files() {
    python3 -c "
import os, re, sys
root = sys.argv[1]
for name in sys.stdin.read().split():
    path = os.path.join(root, 'MaerTests', name + '.swift')
    text = open(path, encoding='utf-8', errors='replace').read()
    for t in re.findall(r'^(?:@\w+(?:\(.*\))?[ \t]*\n)*(?:@\w+(?:\(.*?\))?[ \t]+)*(?:final[ \t]+)?(?:struct|class|enum) (\w+)', text, re.M):
        print('-only-testing:MaerTests/' + t)" "$ROOT"
}

# Whether the tree is clean; what is open stands in OPEN_TREE. A state git
# did not say is not a clean one: the run stops.
OPEN_TREE=""
clean_tree() {
    OPEN_TREE="$(git status --porcelain)" || stop "git status scheiterte: ob der Baum sauber ist, ist nicht gemessen" 2
    [ -z "$OPEN_TREE" ]
}
# Writes a note line at the head, with its tree and the time: <fields before
# the tree> [fields after the time]. A note without its tree, or one git did
# not write, is none: the run stops and says so.
note_head() {
    local tree line
    tree="$(git rev-parse 'HEAD^{tree}')" || stop "git rev-parse scheiterte: kein Vermerk ohne den Baum des Commits" 2
    line="lauf $1 baum=$tree datum=$(date +%Y-%m-%dT%H:%M:%S)${2:+ $2}"
    git notes --ref=lauf append -m "$line" HEAD || stop "git notes scheiterte: kein Vermerk" 2
    say "Vermerk: $line"
}

# The testbeds of the scripts: test-hooks.sh for the commit hooks,
# test-lauf.sh for the run script, its selection and pre-push. A note runs
# the ones its change touches and names them; before, a commit of only
# scripts got a green note without them.
BENCH_NOTE=""
# The testbeds a change since the base touches, the working tree included;
# without a base, both. A change of the hooks touches both: the cases of
# pre-push, which reads rules.py through ask-rules.sh, are in test-lauf.sh.
benches_touched() {
    local base="$1" paths untracked
    [ -n "$base" ] || { echo "hooks,lauf"; return 0; }
    paths="$(git diff --name-only "$base")" || return 2
    untracked="$(git ls-files --others --exclude-standard -- scripts)" || return 2
    paths="$paths
$untracked"
    if echo "$paths" | grep -q '^scripts/hooks/'; then echo "hooks,lauf"
    elif echo "$paths" | grep -qE '^scripts/lauf(\.sh$|/)'; then echo "lauf"; fi
    return 0
}
# Runs the touched testbeds, each under the mark of a run inside a testbed.
# Returns 0 green, 1 a proven red (its last line `failures: N`, N above 0),
# 2 a testbed that ended without that line, neither green nor red. Under the
# mark none starts, and the note says so (pruefstaende=marke): no push takes
# that note, the mark is a way past the testbeds.
run_benches() {
    local list="$1" bench script log n
    BENCH_NOTE=""; BENCH_RAN=0; BENCH_RED=0; BENCH_RED_NAMES=""; BENCH_RED_OF=""
    [ -n "$list" ] || return 0
    if [ -n "${LAUF_IM_PRUEFSTAND:-}" ]; then
        say "unter der Marke eines Pruefstands: keiner startet, der Vermerk sagt es"
        BENCH_NOTE="marke"; return 0
    fi
    # The testbeds of the tree the run measures: in texte the throwaway
    # worktree of the staged tree, not the tree it started in.
    local top
    # git: without the folder no testbed is found, and the run stops there.
    top="$(git rev-parse --show-toplevel)"
    for bench in $(echo "$list" | tr ',' ' '); do
        case "$bench" in
            hooks) script="${LAUF_PRUEFSTAND_HOOKS:-$top/scripts/hooks/test-hooks.sh}";;
            *) script="${LAUF_PRUEFSTAND_LAUF:-$top/scripts/lauf/test-lauf.sh}";;
        esac
        log="$(mktemp "${TMPDIR:-/tmp}/lauf-bench.XXXXXX")"
        say "Pruefstand $bench"
        # Without the settings of the run around it: under zwischen the
        # testbed of the run script noted no red of its own witnesses. Every
        # LAUF_ variable goes, a later one as well; only the names of the
        # testbeds stay, and the mark is set.
        local keep=() name
        while IFS= read -r name; do
            case "$name" in LAUF_PRUEFSTAND_HOOKS|LAUF_PRUEFSTAND_LAUF) ;; LAUF_*) keep+=(-u "$name");; esac
        done < <(compgen -e)
        env "${keep[@]+"${keep[@]}"}" LAUF_IM_PRUEFSTAND=1 bash "$script" > "$log" 2>&1
        n="$(tail -1 "$log" | sed -n 's/^failures: \([0-9][0-9]*\)$/\1/p')"
        BENCH_RAN=$((BENCH_RAN + $(grep -cE '^(ok |FAIL )' "$log")))
        if [ -z "$n" ]; then
            grep -E '^FAIL' "$log" | head -10
            say "Pruefstand $bench endete ohne seine Schlusszeile (failures: N): weder gruen noch rot"
            rm -f "$log"; return 2
        fi
        if [ "$n" -gt 0 ]; then
            grep -E '^FAIL' -A3 "$log" | head -30
            BENCH_RED=$((BENCH_RED + n)); BENCH_RED_OF="${BENCH_RED_OF:+$BENCH_RED_OF,}$bench"
            BENCH_RED_NAMES="${BENCH_RED_NAMES:+$BENCH_RED_NAMES;}$(grep -E '^FAIL' "$log" | sed 's/^FAIL *//' | paste -sd ';' -)"
        fi
        rm -f "$log"
    done
    BENCH_NOTE="$list"
    [ "$BENCH_RED" -eq 0 ]
}
# Whether the head commit changes only testbeds of the scripts: its red is
# the proof of R8 for the code after it.
only_benches() {
    local paths
    paths="$(git diff --name-only HEAD^ HEAD)" || stop "git diff scheiterte: ob der Commit nur Pruefstaende aendert, ist nicht gemessen, kein Vermerk des Rots" 2
    [ -n "$paths" ] && ! echo "$paths" | grep -vqxE 'scripts/hooks/test-hooks\.sh|scripts/lauf/test-lauf\.sh'
}
# The one entry of every way to a note (auswahl and voll, abschluss, texte,
# and zwischen through auswahl): the suite, and after its first green run
# the testbeds of the scripts the change since the base touches, once per
# run of this script. Returns the suite's return; the testbeds stop the run
# themselves. Only wiederhole calls run_tests beside it: it notes nothing.
BENCHES_DONE=""
measured() {
    local base="$1"; shift
    run_tests "$@" || return $?
    [ -n "$BENCHES_DONE" ] && return 0
    benches_after "$base"
    BENCHES_DONE=1
}

# The testbeds after a green run of the suite: green goes on, a red at a
# commit of only testbeds notes its proven red, anything else stops.
benches_after() {
    local base="$1" rc list
    list="$(benches_touched "$base")" || stop "git diff oder git ls-files scheiterte: welche Pruefstaende die Aenderung beruehrt, ist nicht gemessen, kein Vermerk" 2
    run_benches "$list"; rc=$?
    [ $rc = 0 ] && return 0
    [ $rc = 2 ] && stop "ein Pruefstand endete ohne seine Schlusszeile: kein Vermerk" 1
    if [ "$kind" = auswahl ] && [ -z "${LAUF_ZWISCHEN:-}" ] && clean_tree && only_benches; then
        note_head "art=rot gebaut=ja gelaufen=$BENCH_RAN rot=$BENCH_RED" "pruefstand=$BENCH_RED_OF faelle=$BENCH_RED_NAMES"
    fi
    stop "Pruefstand rot ($BENCH_RED_OF): kein gruener Vermerk" 1
}

write_note() {
    local more=""
    [ -n "$BENCH_NOTE" ] && more="pruefstaende=$BENCH_NOTE"
    [ -n "$LOAD_START" ] && more="${more:+$more }last_beginn=$LOAD_START last_ende=$(load_now)"
    note_head "art=$1 laufzeiten=$2 ergebnis=gruen" "$more"
}

# A note line at the commit whose kind is one of the given and whose tree is
# the commit's tree. Prints why when there is none. Returns 2 when git did
# not say: a commit without a note ends git notes show with 1, a failure
# with more.
note_ok() {
    local commit="$1" kinds="$2" runtimes="${3:-}" notes tree rc
    notes="$(git notes --ref=lauf show "$commit" 2>/dev/null)"; rc=$?
    [ $rc -le 1 ] || { unmeasured "notes show"; return 2; }
    [ -n "$notes" ] || { echo "kein Vermerk am Commit $(short "$commit")"; return 1; }
    tree="$(git rev-parse "$commit^{tree}")" || { unmeasured rev-parse; return 2; }
    local line kind fits="" marked=""
    while read -r line; do
        kind="$(echo "$line" | sed -n 's/.*art=\([a-z]*\).*/\1/p')"
        case " $kinds " in *" $kind "*) ;; *) continue;; esac
        echo "$line" | grep -q "ergebnis=gruen" || continue
        # A note made under the mark of a run inside a testbed ran none of
        # them: it is never taken.
        if echo "$line" | grep -q "pruefstaende=marke"; then marked=1; continue; fi
        if [ -n "$runtimes" ]; then echo "$line" | grep -q "laufzeiten=$runtimes" || continue; fi
        fits=1
        echo "$line" | grep -q "baum=$tree" && return 0
    done <<< "$notes"
    if [ -n "$fits" ]; then echo "der Vermerk passt nicht zum Inhalt des Commits $(short "$commit")"; return 1; fi
    if [ -n "$marked" ]; then echo "der Vermerk am Commit $(short "$commit") entstand unter der Marke eines Pruefstands (pruefstaende=marke): kein Push nimmt ihn"; return 1; fi
    echo "kein Vermerk der Art ($kinds${runtimes:+, $runtimes}) am Commit $(short "$commit")"
    return 1
}

# A red note at the commit's tree that proves a red at the behaviour: it
# built and cases ran. A note of the older form says neither and counts as
# no red. Returns 2 when git did not say, as note_ok does.
red_note_ok() {
    local notes tree rc
    notes="$(git notes --ref=lauf show "$1" 2>/dev/null)"; rc=$?
    [ $rc -le 1 ] || return 2
    tree="$(git rev-parse "$1^{tree}")" || return 2
    echo "$notes" | grep "art=rot" | grep "gebaut=ja" \
        | grep -E "gelaufen=[1-9]" | grep -q "baum=$tree"
}

# Whether a commit of a package carries its note: 0 a green one, or a red one
# that proves a red (then it prints rot); a merge is never a red. 1 none, 2
# not measured, with the reason.
carries_note() {
    local commit="$1" why parents rc
    why="$(note_ok "$commit" "auswahl doku voll abschluss")"; rc=$?
    [ $rc -ne 2 ] || { echo "$why"; return 2; }
    [ $rc -ne 0 ] || return 0
    parents="$(git rev-list --parents -n 1 "$commit")" || { unmeasured "rev-list --parents"; return 2; }
    [ "$(echo "$parents" | wc -w)" -le 2 ] || return 1
    red_note_ok "$commit"; rc=$?
    case $rc in 0) echo rot;; 2) unmeasured "am Vermerk von $(short "$commit")";; esac
    return $rc
}

# Every commit of the package, the head and every merge among them, carries
# a green note at its tree, or a red note that proves a red; a merge is
# never a red. Prints the commits without one, oldest first.
package_ok() {
    local head="$1" c missing="" list how rc
    git rev-parse -q --verify origin/dev >/dev/null || { echo "origin/dev fehlt hier: das Paket ist nicht gemessen"; return 2; }
    list="$(git rev-list --reverse "$head" --not origin/dev)" || { unmeasured rev-list; return 2; }
    for c in $list; do
        how="$(carries_note "$c")"; rc=$?
        [ $rc -ne 2 ] || { echo "$how"; return 2; }
        [ $rc = 0 ] || missing="$missing $(short "$c")"
    done
    [ -z "$missing" ] && return 0
    echo "ohne Vermerk im Paket:$missing (lauf.sh zwischen faehrt sie nach)"
    return 1
}

# Whether a commit is from before this script: it does not hold
# scripts/lauf.sh, and it lies at or before the commit of origin/dev the
# script grew from. Such a commit had no final run to note.
before_the_script() {
    local commit="$1" added since
    # A file that is missing and a failure end alike here. What goes on still
    # has to lie at or before the commit the script grew from, so git: safe.
    git cat-file -e "$commit:scripts/lauf.sh" 2>/dev/null && return 1
    added="$(git log --diff-filter=A --format=%H HEAD -- scripts/lauf.sh)" || return 2
    added="$(echo "$added" | tail -1)"
    [ -n "$added" ] || return 1
    since="$(git merge-base "$added" origin/dev 2>/dev/null)" || return 1
    git merge-base --is-ancestor "$commit" "$since"
}

# The GitSHA of the archives of one version and build in the organizer, one
# per line.
archive_shas() {
    find "$ARCHIVE_ROOT" -maxdepth 2 -name '*.xcarchive' 2>/dev/null | while read -r a; do
        [ "$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw "$a/Info.plist" 2>/dev/null)" = "$1" ] || continue
        [ "$(plutil -extract ApplicationProperties.CFBundleVersion raw "$a/Info.plist" 2>/dev/null)" = "$2" ] || continue
        plutil -extract GitSHA raw "$a/Products/Applications/Maer.app/Info.plist" 2>/dev/null
    done | sort -u
}

# The program inside the archive of one version and build.
archive_program() {
    find "$ARCHIVE_ROOT" -maxdepth 2 -name '*.xcarchive' 2>/dev/null | while read -r a; do
        [ "$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw "$a/Info.plist" 2>/dev/null)" = "$1" ] || continue
        [ "$(plutil -extract ApplicationProperties.CFBundleVersion raw "$a/Info.plist" 2>/dev/null)" = "$2" ] || continue
        echo "$a/Products/Applications/Maer.app/Maer"; break
    done
}

# The answer to a question of the pre-push hook: one line that repeats the
# whole question, the command and every argument, with yes or no and the
# reason, and the return that belongs to it (0 yes, 1 no). The hook takes
# nothing else, so an empty or broken lauf.sh is no yes. What was not
# measured (any other return) gets no answer: the reason goes to standard
# error, the run ends with 2, and the hook says that it could not ask.
answer() { # <0 for yes, 1 for no> <reason of a no> <question...>
    local yes="$1" why="$2"; shift 2
    if [ "$yes" = 0 ]; then echo "antwort $*: ja"; exit 0; fi
    [ "$yes" = 1 ] || { say "keine Antwort ($*): ${why:-nicht gemessen}" >&2; exit 2; }
    echo "antwort $*: nein, $(echo "$why" | tr '\n' ' ' | sed 's/ *$//')"
    exit 1
}

kind="${1:-}"; shift || true
case "$kind" in
auswahl|voll)
    show=""; basis=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --nur-zeigen) show=1;;
            --basis) basis="$2"; shift;;
            *) stop "unbekannt: $1" 2;;
        esac
        shift
    done
    if [ "$kind" = voll ]; then plan="$($AUSWAHL --voll)" || exit 2
    else plan="$($AUSWAHL ${basis:+--basis "$basis"})" || exit 2; fi
    if [ -n "$show" ]; then echo "$plan"; exit 0; fi
    space
    note_kind="$kind"
    echo "$plan" | grep -qx "art: doku" && note_kind=doku
    if [ "$kind" = voll ] || echo "$plan" | grep -qx "voll"; then
        [ "$kind" = auswahl ] && say "eine Bau-Datei ist geaendert: der volle Lauf"
        args=()
    else
        args=($(echo "$plan" | sed -n 's/^datei //p' | types_of_files))
    fi
    echo "$plan" | grep -v '^datei ' | sed 's/^/lauf: /'
    [ "$kind" = voll ] && wait_for_quiet
    wait_for_foreign "$SIM_ARBEIT"
    silence "$SIM_ARBEIT"
    # git: without a base both testbeds run.
    if ! measured "${basis:-$(git merge-base origin/dev HEAD 2>/dev/null)}" "$SIM_ARBEIT" "${args[@]+"${args[@]}"}"; then
        # A commit of only tests that is red at the selection notes its red
        # cases: the proof of R8 that the witnesses were red before the code.
        # Only a red at the behaviour: a build that failed, or a run in which
        # no case ran, proves no witness red. Under `zwischen` a red run
        # notes nothing, it stops the package.
        if [ "$kind" = auswahl ] && [ -z "${LAUF_ZWISCHEN:-}" ] && clean_tree && head_touches_tests; then
            if [ -z "$BUILT" ]; then
                say "Bau gescheitert: kein Rot"
            elif [ "${RAN:-0}" -eq 0 ]; then
                say "kein Fall gelaufen: kein Rot"
            elif [ -n "$RED_NAMES" ]; then
                red_cases="$(echo "$RED_NAMES" | tr ';' '\n' | grep -c .)"
                note_head "art=rot gebaut=ja gelaufen=$RAN rot=$red_cases" "faelle=$RED_NAMES"
            fi
        fi
        stop "rot" 1
    fi
    if clean_tree; then write_note "$note_kind" 27; else say "der Baum ist offen: kein Vermerk"; fi
    if echo "$plan" | grep -qx "ui: ja" && [ "$kind" = auswahl ]; then
        say "UI beruehrt: die Journeys laufen"
        # One folder of the run's build state, the same every run: a new
        # temporary one per run stayed behind with its 1.3 GB each.
        MAER_JOURNEY_DD="$BAU_ROOT/journeys" ${LAUF_JOURNEYS:-zsh scripts/journeys.sh} || stop "Journeys rot" 1
    fi
    ;;
texte)
    # The gate of a commit that changes a document, the changelog or a
    # readme (scripts/hooks/pre-commit): the selection of the staged change
    # runs in a throwaway worktree of exactly the staged tree, and a green
    # run marks that tree in the common git directory, where the hook of
    # every worktree finds it. A red run, a run that stops before the tests
    # and a copy without xcodebuild mark nothing: not knowing is no green.
    command -v "$XB" >/dev/null 2>&1 || stop "kein xcodebuild ($XB): die Textzaeune laufen hier nicht, kein Vermerk" 4
    space
    staged="$(git write-tree)" || stop "der gestagte Baum ist nicht lesbar" 2
    base="$(git rev-parse HEAD)" || stop "git rev-parse scheiterte: kein Commit unter dem gestagten Baum" 2
    marks="$(git rev-parse --path-format=absolute --git-common-dir)" || stop "git rev-parse scheiterte: kein Ort fuer den Vermerk" 2
    marks="$marks/lauf/texte"
    snapshot="$(git commit-tree "$staged" -p "$base" -m "lauf texte: der gestagte Baum")" || stop "kein Commit des gestagten Baums" 2
    TEXTE_WT="$(mktemp -d "${TMPDIR:-/tmp}/lauf-texte.XXXXXX")"
    rmdir "$TEXTE_WT"
    git worktree add -q --detach "$TEXTE_WT" "$snapshot" >/dev/null 2>&1 || stop "kein Wegwerf-Worktree des gestagten Baums" 2
    plan="$(cd "$TEXTE_WT" && $AUSWAHL --basis "$base")" || stop "die Auswahl des gestagten Baums scheiterte" 2
    if echo "$plan" | grep -qx "voll"; then args=()
    else args=($(echo "$plan" | sed -n 's/^datei //p' | ROOT="$TEXTE_WT" types_of_files)); fi
    say "die Textzaeune am gestagten Baum ${staged:0:8}: $(echo "$plan" | grep -c '^datei ') Testdateien"
    wait_for_foreign "$SIM_ARBEIT"
    silence "$SIM_ARBEIT"
    cd "$TEXTE_WT" || stop "der Wegwerf-Worktree fehlt" 2
    measured "$base" "$SIM_ARBEIT" "${args[@]+"${args[@]}"}"; rc=$?
    cd "$ROOT" || exit 2
    # A worktree that stays is said; it stays remembered, so the trap at the
    # end tries again.
    remove_throwaway "$TEXTE_WT" && TEXTE_WT=""
    [ $rc = 0 ] || stop "die Textzaeune sind rot: kein Vermerk" 1
    mkdir -p "$(dirname "$marks")"
    line="texte baum=$staged ergebnis=gruen datum=$(date +%Y-%m-%dT%H:%M:%S)"
    echo "$line" >> "$marks" && say "Vermerk: $line"
    end_standing
    ;;
abschluss)
    clean_tree || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    real="$(cd "$ROOT" && pwd -P)/"
    for t in $TEMP_ROOTS; do
        case "$real" in "$t"*|"$(cd "$t" 2>/dev/null && pwd -P)/"*) stop "der Baum liegt unter einem temporaeren Pfad: $ROOT";; esac
        case "$ROOT/" in "$t"*) stop "der Baum liegt unter einem temporaeren Pfad: $ROOT";; esac
    done
    space
    wait_for_quiet
    for pair in "27:$SIM_27_NAME" "18.6:$SIM_18_NAME"; do
        runtime="${pair%%:*}"; name="${pair#*:}"
        udid="$(sim_id "$name")" || stop "kein Simulator $name; einmal anlegen mit simctl create" 2
        wait_for_foreign "$udid"
        mark="$BAU_ROOT/${udid:0:8}/stand"
        want="udid=$udid laufzeit=$(sim_runtime "$udid")"
        # Silent before the one boot: the simulator reads its sound device
        # when it boots.
        if [ "$(cat "$mark" 2>/dev/null)" = "$want" ]; then
            silence "$udid"
            reset_app "$udid" "$name"
        else
            say "$name ist neu oder hat eine andere Laufzeit: ganz geloescht"
            $SIMCTL shutdown "$udid" >/dev/null 2>&1
            $SIMCTL erase "$udid" >/dev/null 2>&1 || stop "$name liess sich nicht loeschen" 2
            mkdir -p "${mark%/*}" && echo "$want" > "$mark"
            silence "$udid"
            BOOTED_SIM="$udid"
            $SIMCTL bootstatus "$udid" -b >/dev/null 2>&1 || stop "$name liess sich nicht booten" 2
        fi
        # The boot drives the load far up for minutes, and a start of the app
        # in that window can fail; xcodebuild starts the app only once it is
        # quiet.
        wait_for_quiet "nach dem Booten von $name"
        say "voller Lauf auf $runtime ($name)"
        # The run boots the simulator itself, so it shuts it down again,
        # green or red: the next one would wait for it as foreign.
        # git: without a base both testbeds run.
        if ! measured "$(git merge-base origin/dev HEAD 2>/dev/null)" "$udid"; then
            stop "rot auf $runtime: kein Vermerk" 1
        fi
        $SIMCTL shutdown "$udid" >/dev/null 2>&1
        BOOTED_SIM=""
    done
    release_keys_witness
    release_symbols
    write_note abschluss 27,18.6
    ;;
push)
    target="${1:-}"; shift || true
    [ $# -eq 0 ] || stop "push nimmt keine weiteren Angaben: $*; Umschreiben ist verboten" 2
    branch="$(git branch --show-current)" || stop "git branch scheiterte: der Zweig ist nicht gemessen" 2
    [ -n "$branch" ] || stop "kein Zweig ausgecheckt" 2
    clean_tree || stop "der Baum ist nicht sauber"
    fetch_or_say
    # The commit checked is the commit pushed: by its sha, not by a name
    # that a commit during the push could move. Without one the push below
    # would name a deletion (:refs/heads/...).
    sha="$(git rev-parse HEAD)" || stop "git rev-parse scheiterte: kein Commit zu pushen" 2
    [ -n "$sha" ] || stop "kein Commit zu pushen" 2
    case "$target" in
        zweig)
            case "$branch" in dev|main) stop "push zweig nicht auf $branch";; esac
            why="$(note_ok "$sha" "abschluss" "27,18.6")" || stop "push zweig verlangt den Vermerk eines vollen Laufs auf 27 und 18.6 am Kopf: $why"
            why="$(r8_order "$branch" "$sha")" || stop "R8: $why"
            why="$(package_ok "$sha")" || stop "push zweig: $why"
            remote="refs/heads/$branch";;
        dev)
            why="$(note_ok "$sha" "abschluss" "27,18.6")" || stop "push dev verlangt den Vermerk am Commit: $why"
            git merge-base --is-ancestor origin/dev "$sha" || stop "push dev ist kein Vorspulen von origin/dev"
            why="$(r8_order "$branch" "$sha")" || stop "R8: $why"
            why="$(package_ok "$sha")" || stop "push dev: $why"
            remote="refs/heads/dev";;
        nachzug)
            why="$(note_ok "$sha" "auswahl doku voll abschluss")" || stop "push nachzug verlangt den Vermerk der Auswahl: $why"
            remote="refs/heads/$branch";;
        doku)
            why="$(note_ok "$sha" "doku auswahl voll abschluss")" || stop "push doku verlangt den Vermerk der Dokument-Suiten: $why"
            remote="refs/heads/$branch";;
        *) stop "push zweig | dev | nachzug | doku" 2;;
    esac
    LAUF_PUSH=1 git push origin "$sha:$remote" "$NOTES:$NOTES" || stop "der Push wurde abgelehnt"
    ;;
zwischen)
    # Runs the selection of every commit of the package that carries no
    # green note and no red one, each in a throwaway worktree on the base of
    # its first parent (the fences it touched), and writes the note at that
    # commit. Stops at the first red, named; a red here notes nothing. The
    # push only checks; this measures.
    [ $# -eq 0 ] || stop "zwischen nimmt keine Angaben: $*" 2
    clean_tree || stop "der Baum ist nicht sauber"
    fetch_or_say
    git rev-parse -q --verify origin/dev >/dev/null || stop "origin/dev fehlt hier"
    list="$(git rev-list --reverse HEAD --not origin/dev)" || stop "zwischen: $(unmeasured rev-list)" 2
    for c in $list; do
        name="$(short "$c")"
        how="$(carries_note "$c")"; rc=$?
        [ $rc -ne 2 ] || stop "zwischen: $how" 2
        if [ $rc = 0 ]; then
            [ "$how" = rot ] && say "$name traegt sein Rot: bleibt"
            continue
        fi
        place="$(mktemp -d "${TMPDIR:-/tmp}/lauf-zwischen.XXXXXX")" || stop "kein Ort fuer den Worktree" 2
        # The trap knows the place from here on: an end in the middle, a
        # failed add among them, removes it.
        ZWISCHEN_WT="$place"
        if ! git worktree add -q --detach "$place" "$c"; then
            # A failed add can leave an empty place or a half worktree;
            # nobody worked in it, so it goes whole.
            git worktree remove --force "$place" >/dev/null 2>&1 || rm -rf -- "$place"
            # git: only tidies its own list, the place is read below.
            rm -rf -- "$place"; git worktree prune >/dev/null 2>&1
            [ -e "$place" ] && say "der Wegwerf-Worktree blieb stehen: $place"
            ZWISCHEN_WT=""
            stop "kein Worktree an $name" 2
        fi
        say "Auswahl an $name"
        # In the background, so the trap can end it before it removes the
        # place.
        (cd "$place" && LAUF_ZWISCHEN=1 bash scripts/lauf.sh auswahl --basis "$c^1") &
        CHILD=$!
        wait "$CHILD"; rc=$?
        CHILD=""
        remove_throwaway "$place"
        ZWISCHEN_WT=""
        [ $rc -eq 0 ] || stop "zwischen: rot an $name, kein Vermerk" 1
    done
    say "jeder Commit des Pakets traegt seinen Vermerk"
    end_standing
    ;;
r8)
    # For the pre-push hook: the order of R8 on a branch.
    [ -n "${1:-}" ] || stop "r8 <zweig> [commit]" 2
    why="$(r8_order "$1" "${2:-HEAD}")"; answer $? "$why" r8 "$@"
    ;;
wiederhole)
    target="${1:-}"; count="${2:-100}"
    [ -n "$target" ] || stop "wiederhole <Suite[/Fall]> [Anzahl]" 2
    echo "$count" | grep -Eq '^[1-9][0-9]*$' || stop "keine Anzahl: $count" 2
    space
    wait_for_quiet
    wait_for_foreign "$SIM_ARBEIT"
    silence "$SIM_ARBEIT"
    run_tests "$SIM_ARBEIT" "-only-testing:MaerTests/$target" -test-iterations "$count"; rc=$?
    once="$RED_COUNT"
    say "in einem Lauf: rot $once von $count"
    cold=0
    for i in 1 2 3; do
        silence "$SIM_ARBEIT"
        run_tests "$SIM_ARBEIT" "-only-testing:MaerTests/$target" >/dev/null || cold=$((cold + 1))
    done
    say "kalt: rot $cold von 3"
    [ $rc = 0 ] && [ $cold = 0 ] || stop "wackelt: rot $once von $count in einem Lauf, $cold von 3 kalt" 1
    ;;
aufraeumen)
    # Deletes branches on the server that dev holds whole. Without a name it
    # only shows which would go. Never dev or main, never a branch with a
    # commit dev does not hold, never one a worktree holds; the hook checks
    # the first two again (LAUF_AUFRAEUMEN).
    git fetch -q --prune origin 2>/dev/null || stop "origin nicht erreicht"
    trees="$(git worktree list --porcelain)" || stop "git worktree list scheiterte: welche Zweige ausgecheckt sind, ist nicht gemessen" 2
    held="$(echo "$trees" | sed -n 's|^branch refs/heads/||p')"
    goes() {
        case "$1" in dev|main|HEAD|"") echo "$1 bleibt immer"; return 1;; esac
        git rev-parse -q --verify "refs/remotes/origin/$1" >/dev/null || { echo "$1 steht nicht am Server"; return 1; }
        git merge-base --is-ancestor "refs/remotes/origin/$1" refs/remotes/origin/dev \
            || { echo "$1 haelt Commits, die dev nicht haelt"; return 1; }
        ! echo "$held" | grep -qxF -- "$1" || { echo "$1 ist in einem Arbeitsbaum ausgecheckt"; return 1; }
    }
    if [ $# -eq 0 ]; then
        heads="$(git for-each-ref --format='%(refname:lstrip=3)' refs/remotes/origin)" || stop "git for-each-ref scheiterte: die Zweige am Server sind nicht gemessen" 2
        dev_at="$(git rev-parse refs/remotes/origin/dev)" || stop "git rev-parse scheiterte: origin/dev ist nicht gemessen" 2
        for b in $heads; do
            goes "$b" >/dev/null || continue
            at="$(git rev-parse "refs/remotes/origin/$b")" || stop "git rev-parse scheiterte: $b ist nicht gemessen" 2
            # A branch on dev's own commit may be one begun a moment ago.
            if [ "$at" = "$dev_at" ]; then
                say "geht: $b (ohne eigenen Commit, steht auf dev)"
            else
                say "geht: $b"
            fi
        done
        exit 0
    fi
    refs=()
    for b in "$@"; do
        why="$(goes "$b")" || stop "aufraeumen: $why"
        refs+=(":refs/heads/$b")
    done
    LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin "${refs[@]}" || stop "das Loeschen wurde abgelehnt"
    ;;
vor-dem-skript)
    # For the pre-push hook: whether the commit is from before this script.
    [ -n "${1:-}" ] || stop "vor-dem-skript <commit>" 2
    commit="$(git rev-parse --verify -q "$1^{commit}")" || answer 1 "kein Commit: $1" vor-dem-skript "$@"
    before_the_script "$commit"; answer $? "der Commit ist nicht von vor dem Skript" vor-dem-skript "$@"
    ;;
vermerk)
    # For the pre-push hook: the judgement of note_ok, the one judge of a
    # note, with its reason. vermerk <commit> <kinds> [runtimes]
    [ -n "${1:-}" ] && [ -n "${2:-}" ] || stop "vermerk <commit> <arten> [laufzeiten]" 2
    commit="$(git rev-parse --verify -q "$1^{commit}")" || answer 1 "kein Commit: $1" vermerk "$@"
    why="$(note_ok "$commit" "$2" "${3:-}")"; answer $? "$why" vermerk "$@"
    ;;
release)
    tag="${1:-}"; build="${2:-}"; shift 2 2>/dev/null || stop "release <tag> <build> [--sha S] [--main]" 2
    sha=""; main=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --sha) sha="${2:-}"; shift;;
            --main) main=1;;
            *) stop "release nimmt nur --sha und --main: $1" 2;;
        esac
        shift
    done
    echo "$tag" | grep -Eq '^v[0-9]+\.[0-9]+(\.[0-9]+)?$' || stop "kein Tag der Form v3.8 oder v3.6.4: $tag" 2
    echo "$build" | grep -Eq '^[0-9]+$' || stop "kein Build: $build" 2
    version="${tag#v}"
    git fetch -q origin 2>/dev/null || stop "origin nicht erreicht: kein Release" 2
    found="$(archive_shas "$version" "$build")"
    [ "$(echo "$found" | grep -c .)" -le 1 ] || stop "mehrere Archive $version ($build) mit verschiedenem GitSHA: $(echo $found)"
    [ -n "$found$sha" ] || stop "kein Archiv $version ($build) unter $ARCHIVE_ROOT und kein --sha"
    commit="$(git rev-parse --verify -q "${found:-$sha}^{commit}")" || stop "der Commit ${found:-$sha} ist hier nicht bekannt"
    if [ -n "$found" ]; then
        program="$(archive_program "$version" "$build")"
        hooks="$(test_hooks_in "$program")" || stop "$hooks"
        [ -z "$hooks" ] || stop "Test-Haken im hochgeladenen Programm $version ($build): $(echo "$hooks" | head -3 | tr '\n' ' ')"
    else
        say "kein Archiv: die Symbole des hochgeladenen Programms sind nicht gelesen"
    fi
    if [ -n "$found" ] && [ -n "$sha" ]; then
        given="$(git rev-parse --verify -q "$sha^{commit}")" || given=""
        [ "$given" = "$commit" ] || stop "--sha $sha ist nicht der GitSHA $found des Archivs $version ($build)"
    fi
    git merge-base --is-ancestor "$commit" origin/dev || stop "$(short "$commit") liegt nicht auf origin/dev"
    if ! before_the_script "$commit"; then
        why="$(note_ok "$commit" abschluss 27,18.6)" || stop "release verlangt den Vermerk des vollen Laufs auf 27 und 18.6: $why"
    fi
    # git: a failure goes on to git tag below, which refuses a tag that is there.
    git rev-parse -q --verify "refs/tags/$tag" >/dev/null && stop "der Tag $tag ist hier schon da"
    there="$(git ls-remote origin "refs/tags/$tag")" || stop "git ls-remote scheiterte: ob der Tag $tag am Server steht, ist nicht gemessen" 2
    [ -z "$there" ] || stop "der Tag $tag ist am Server schon da"
    refs=("refs/tags/$tag")
    if [ -n "$main" ]; then
        git merge-base --is-ancestor origin/main "$commit" || stop "main geht nur vorwaerts: kein Vorspulen von origin/main auf $(short "$commit")"
        refs+=("$commit:refs/heads/main")
    fi
    git tag -a "$tag" "$commit" -m "Mär $version" || stop "der Tag liess sich nicht anlegen"
    if ! LAUF_PUSH=1 LAUF_RELEASE="$tag" git push origin "${refs[@]}"; then
        git tag -d "$tag" >/dev/null || stop "der Push wurde abgelehnt, und git tag -d scheiterte: der Tag $tag steht hier noch"
        stop "der Push wurde abgelehnt; der Tag ist lokal wieder weg"
    fi
    say "$tag an $(short "$commit")${main:+, main ebenso}, nur nach origin"
    ;;
*)
    stop "lauf.sh auswahl | voll | abschluss | texte | zwischen | push <zweig|dev|nachzug|doku> | wiederhole <Suite> [Anzahl] | release <tag> <build> | aufraeumen [Zweig ...]" 2;;
esac
