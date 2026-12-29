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
#   verteilt [--voll "<reason>"]          the whole suite on 27, then on 18.6,
#                                         built once, split over three
#                                         simulators each; green
#                                         writes the same note as abschluss
#                                         A version has one full run: once one
#                                         ended behind the head, red or green,
#                                         verteilt and abschluss go the way of
#                                         nachlauf by themselves and say so.
#                                         --voll runs all of it again, and the
#                                         reason stands in the note
#   pruefstand                            the testbeds of the scripts the
#                                         package touches, with a note of
#                                         their own; the final runs ask them
#                                         after the note of the app stands
#   nachlauf [commit]                     after a correction of a full run, red
#                                         or green (the nearest behind the head,
#                                         or the one named): its red cases and what
#                                         the change since its tree touches, on
#                                         27 and 18.6, split as verteilt splits
#                                         them; a path nobody assigned demands
#                                         the full run; green is a note
#                                         of its own, for dev and a branch only
#                                         A nachlauf that ended on both
#                                         runtimes is a ground itself, red or
#                                         green: the next one starts from its
#                                         tree and its red cases
#   nachtrag                              after a green run only documents,
#                                         pictures or the version stamp
#                                         changed: the fences and rules alone,
#                                         and the note of a correction
#   grundlage <protocol> [log ...]        the note nachlauf starts from, of a
#                                         verteilt that ended on both runtimes
#                                         and whose script wrote none: red, or
#                                         green and stopped only afterwards
#   grundlage nachlauf <measured.json> <protocol> <log ...>
#                                         the same for a red nachlauf, with the
#                                         logs of all its parts
#   nacht                                 verteilt once at origin/dev in a
#                                         worktree of its own, or one line why
#                                         not; sends its note, nothing else
#   texte                                 the fences that read a document, at
#                                         the staged tree and without a
#                                         simulator; green marks the tree for
#                                         the commit hook
#   zwischen                              runs what the commits of the package
#                                         still need for the push
#   rotbeweis [commit]                    the proof that a commit of tests is
#                                         red, with only the suites it changes
#   push <zweig|dev|nachzug|doku>         checks the note and pushes
#   wiederhole <Suite[/Fall]> [Anzahl]   one case many times in one run,
#                                         then three cold runs; counts reds
#   release <tag> <build> [--sha S] [--main]
#                                         the one way to a tag and to main:
#                                         the commit is the GitSHA of the
#                                         uploaded build, on origin/dev, with
#                                         the notes of the final run and of
#                                         the documents (a commit from before
#                                         this script needs none),
#                                         the tag new, main only forward to it;
#                                         origin only, never another remote
#   dokumente bogen [commit] [--nach OLD] the sheet of the check of every
#                                         document at the commit: one line per
#                                         file of docs/documents.txt with its
#                                         version and an open verdict; --nach
#                                         takes over what an older sheet says
#                                         about files that are unchanged
#   dokumente vermerk <sheet> [commit]    sets the note of the documents from
#                                         a sheet without a gap; for whoever
#                                         takes the work off, not for whoever
#                                         built it
#   dokumente senden                      sends the notes of the documents
#   aufraeumen [Zweig ...]                deletes branches on the server that
#                                         dev holds whole and no worktree
#                                         holds; without a name shows them
# Every run of tests begins with the fence program (tools/fences) and the pure
# rules (tools/rules): two packages of this Mac, no simulator. A red there, a
# package that is missing and one in which no case ran stop the run before a
# simulator starts; the note names how many cases of each ran. wiederhole runs
# them only when no green mark of them stands for the same content.
# Every run: at least LAUF_MIN_GB GiB free (25), waits while a foreign simulator
# is booted, no parallel testing, nice 10 for xcodebuild and the processes of
# its simulator, no access file, the store of the run
# removed afterwards (green, red or aborted), the build state kept. No run
# waits for a quiet machine: the full and the final run measure the free CPU,
# the free memory and the load once and carry them in the note, so a red can
# be weighed; nachlauf asks a red again that only the load made.
# A suite asked for by name that did not run is named and the run is not
# green: a wrong name, or a suite inside another one, runs nothing without a
# word. A simulator that does not boot, or does not start the app, gets one
# more try on its own; the second failure ends the run as before.
#
# Limits, named: the pre-push hook knows this script by LAUF_PUSH=1, and a
# note under refs/notes/lauf can be written by hand with git notes add. Both
# can be faked; the hook keeps the habit, not a will. The notes are pushed,
# so whoever reviews reads them. The note of the documents proves that every
# file was given a verdict, not that its text is right, and nothing here tells
# who set it: all work under one git identity.
# A ground of nachlauf that lies far back stays one, as long as the selection
# finds everything in between; what it misses, the full run of the night finds.
# A green commit in between needs no note under a head with that of a full run
# or of its correction, so one may not even build by itself: what is checked is
# what lands on dev.
set -u
ROOT="$(git rev-parse --show-toplevel)" || exit 2
# The run script beside this one, also when it measures another worktree.
ROOT_OF_SCRIPT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT" || exit 2
XB="${LAUF_XCODEBUILD:-xcodebuild}"
SWIFT="${LAUF_SWIFT:-swift}"
# How long the text gate may take, its build included.
TEXTE_S="${LAUF_TEXTE_S:-120}"
SIMCTL="${LAUF_SIMCTL:-xcrun simctl}"
SYSCTL="${LAUF_SYSCTL:-sysctl}"
TOP="${LAUF_TOP:-top}"
MEMORY_PRESSURE="${LAUF_MEMORY_PRESSURE:-memory_pressure}"
MIN_GB="${LAUF_MIN_GB:-25}"
ABLAGE_ROOT="${LAUF_ABLAGE:-$HOME/Developer/maer-lauf/ablage}"
BAU_ROOT="${LAUF_BAU:-$HOME/Developer/maer-lauf/bau}"
TEMP_ROOTS="${LAUF_TEMP_ROOTS:-/private/tmp/ /tmp/ /private/var/folders/ /var/folders/}"
WARTE_S="${LAUF_WARTE_S:-1800}"
TICK_S="${LAUF_TICK_S:-30}"
SIM_ARBEIT="${LAUF_SIM:-C1F0240C-E988-41D2-9081-4CFF0B8EA34B}"
SIM_27_NAME="${LAUF_SIM_27_NAME:-Maer-Abschluss-27}"
SIM_18_NAME="${LAUF_SIM_18_NAME:-Maer-Abschluss-18}"
SIMS_27="${LAUF_SIMS_27:-$SIM_27_NAME $SIM_ARBEIT Maer-Journeys-iOS-27-0}"
SIMS_18="${LAUF_SIMS_18:-$SIM_18_NAME Maer-Probe-18 Maer-Journeys-iOS-18-6}"
SIM_DEVICES="${LAUF_SIM_DEVICES:-$HOME/Library/Developer/CoreSimulator/Devices}"
SILENT_DEVICE="${LAUF_STILLES_GERAET:-BlackHole2ch_UID}"
SILENT_DRIVER="${LAUF_STILLER_TREIBER:-/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver}"
ARCHIVE_ROOT="${LAUF_ARCHIVE:-$HOME/Library/Developer/Xcode/Archives}"
NM="${LAUF_NM:-xcrun nm}"
DEMANGLE="${LAUF_DEMANGLE:-xcrun swift-demangle --simplified}"
STRINGS="${LAUF_STRINGS:-strings}"
NOTES=refs/notes/lauf
SERVER_NOTES=refs/notes/vom-server
DOC_NOTES=refs/notes/dokumente
DOC_LIST=docs/documents.txt
# The one file of the project a version stamp changes beside documents.
STAMPED=Maer.xcodeproj/project.pbxproj
AUSWAHL="python3 -I $ROOT/scripts/lauf/auswahl.py"
ROTE="python3 -I $ROOT_OF_SCRIPT/lauf/rote.py"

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

free_gb() { python3 -c "import shutil,sys; print(shutil.disk_usage(sys.argv[1]).free // 2**30)" "$ROOT"; }
space() {
    local free
    free="$(free_gb)"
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

# Waits while a booted simulator that is not one of the run's own (udids,
# separated by spaces) stands; stops with its name once the wait is over.
wait_for_foreign() {
    local own="$1" waited=0 foreign
    while :; do
        foreign="$(sim_json | python3 -c "
import json, sys
own = sys.argv[1].split()
for devices in json.load(sys.stdin)['devices'].values():
    for d in devices:
        if d['state'] == 'Booted' and d['udid'] not in own:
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

# The free CPU in whole percent: top takes two samples a second apart, the
# second averages that second; the first counts since the boot and is not
# read. -1 when top answers nothing.
cpu_free() {
    $TOP -l 2 -n 0 -s 1 2>/dev/null | LC_ALL=C awk '/CPU usage/ { v = $7 }
        END { sub(/%/, "", v); sub(/,/, ".", v); if (v == "") print -1; else print int(v) }'
}
# The free memory in whole percent, as memory_pressure prints it; -1 when it
# answers nothing.
memory_free() {
    $MEMORY_PRESSURE 2>/dev/null | LC_ALL=C awk -F': ' '/free percentage/ { v = $2 }
        END { sub(/%/, "", v); if (v == "") print -1; else print int(v) }'
}

# Measures the machine once at the start of a run, says it and keeps it for the
# note. It holds nothing up and stops nothing.
machine_now() {
    CPU_START="$(cpu_free)"; MEMORY_START="$(memory_free)"; LOAD_START="$(load_now)"
    say "die Maschine am Start: CPU frei $CPU_START %, Speicher frei $MEMORY_START %, Last $LOAD_START"
}
# The fields of the note with what machine_now measured; none without it.
machine_fields() {
    [ -z "$LOAD_START" ] || echo "cpu_frei=$CPU_START speicher_frei=$MEMORY_START last_beginn=$LOAD_START last_ende=$(load_now)"
}
CPU_START=""; MEMORY_START=""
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
# Boots a simulator of this run, one try; the run shuts it down at its end.
boot_sim() { # <udid>
    case " $BOOTED_SIM " in *" $1 "*) ;; *) BOOTED_SIM="$BOOTED_SIM $1";; esac
    $SIMCTL bootstatus "$1" -b >/dev/null 2>&1
}
# On a busy Mac a boot can fail: the simulator is shut down and booted once
# more, on its own, before the run ends for it.
boot_again() { # <udid> <name>
    say "$2 startete nicht, einmal einzeln neu"
    $SIMCTL shutdown "$1" >/dev/null 2>&1
    boot_sim "$1" || stop "$2 liess sich nicht booten, auch einzeln nicht" 2
}

# The app goes from a booted simulator. An uninstall can answer 0 and leave
# the bundle (iOS 18.6 right after the boot), so the list is asked again
# after each round.
reset_app() {
    local udid="$1" name="$2" id dir ids round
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

# The log store of a simulator grows with every run. That of a run's own
# simulator is emptied before the run; one that is booted writes into it and
# is left alone.
empty_logs() {
    local logs="$SIM_DEVICES/$1/data/var/db/diagnostics" state
    [ -d "$logs" ] || return 0
    state="$(sim_json | python3 -c "
import json, sys
print(*[d['state'] for devices in json.load(sys.stdin)['devices'].values() for d in devices if d['udid'] == sys.argv[1]])" "$1")"
    if [ "$state" = Shutdown ]; then find "$logs" -mindepth 1 -delete || say "die Protokolle von $1 liessen sich nicht leeren"
    else say "die Protokolle von $1 bleiben: ${state:-unbekannt}"; fi
}

# A Mac without the driver of the silent device would play every run aloud,
# or hang at the sound: no run starts there.
silent_there() { [ -d "$SILENT_DRIVER" ] || stop "das stille Geraet fehlt auf diesem Mac: $SILENT_DRIVER" 2; }

# Sound and microphone of a shut down simulator go to the silent device, so
# no run plays through the Mac. An erase clears this; it is written after.
silence() {
    local udid="$1" dir file
    silent_there
    empty_logs "$udid"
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
# The simulators this run booted itself; every way out shuts them down.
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

# The lock on the standing tree, held by this run.
LOCK=""
cleanup() {
    [ -n "$LOWER" ] && kill "$LOWER" 2>/dev/null
    [ -n "$CHILD" ] && end_child "$CHILD"
    [ -n "$STORE" ] && rm -rf -- "$STORE"
    for booted in $BOOTED_SIM; do $SIMCTL shutdown "$booted" >/dev/null 2>&1; done
    [ -n "$LOCK" ] && rm -rf -- "$LOCK"
    [ -n "${ZWISCHEN_WT:-}" ] && remove_throwaway "$ZWISCHEN_WT"
    STORE=""; CHILD=""; LOWER=""; BOOTED_SIM=""; LOCK=""; ZWISCHEN_WT=""
    # A run split over simulators can stand on another Mac than the push:
    # what it noted, green or red, goes to the server when it ends.
    case "${kind:-}" in verteilt|nachlauf) [ -z "${UNSENT:-}" ] || { UNSENT=""; send_notes; };; esac
}
trap 'cleanup' EXIT
trap 'block_cut; cleanup; exit 143' TERM INT

# What a log of a test run says: how many cases ran (Swift Testing and XCTest,
# each by the line its runner writes), the names of the red cases, and in
# BUILT whether the build went through (no line of the compiler's errors).
cases_in() {
    awk '/Test run with [0-9]+ tests? in / { for (i = 1; i <= NF; i++) if ($i == "with") { st += $(i + 1); break } }
         /Executed [0-9]+ tests?, / { for (i = 1; i <= NF; i++) if ($i == "Executed") { n = $(i + 1) + 0; if (n > xc) xc = n; break } }
         END { print st + xc }' "$1"
}
red_names_in() { grep -o '✘ Test "[^"]*"' "$1" | sed 's/^✘ Test "//; s/"$//' | sort -u | paste -sd ';' -; }
built_in() { if grep -qE '\.swift:[0-9]+:[0-9]+: error:' "$1"; then BUILT=""; else BUILT=1; fi; }

# One tree outside every worktree that stands from run to run. A package
# compiles its own path in, so a throwaway worktree would build it whole each
# time; here only what differs from the last run is written, and the build
# goes on from there. The text gate and zwischen use it, one run at a time.
STAND_ROOT="$BAU_ROOT/stand"
STAND="$STAND_ROOT/baum"
at_stand() { GIT_INDEX_FILE="$STAND_ROOT/index" git --work-tree="$STAND" "$@"; }
standing_tree() { # <tree>
    local waited=0 holder place="$STAND_ROOT/schloss"
    mkdir -p "$STAND" || stop "kein Ort fuer den stehenden Baum: $STAND" 2
    while ! mkdir "$place" 2>/dev/null; do
        holder="$(cat "$place/pid" 2>/dev/null)"
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then rm -rf -- "$place"; continue; fi
        [ "$waited" -ge "$WARTE_S" ] && stop "der stehende Baum ist belegt (${holder:-ohne Kennung}, $place), Abbruch nach $waited s" 4
        [ "$waited" = 0 ] && say "der stehende Baum ist belegt, ich warte"
        sleep 1; waited=$((waited + 1))
    done
    LOCK="$place"
    echo $$ > "$place/pid"
    at_stand read-tree --reset -u "$1" || stop "git read-tree scheiterte: der stehende Baum ist nicht der verlangte" 2
}
# Whether the standing tree still holds exactly what was written there: no
# file changed, none added. One that does not goes whole, and the next run
# writes it anew.
standing_whole() {
    local more
    at_stand update-index --refresh >/dev/null \
        && more="$(at_stand ls-files --others --exclude-standard)" && [ -z "$more" ] && return 0
    rm -rf -- "$STAND" "$STAND_ROOT/index"
    return 1
}

# The build of the packages of a worktree, outside of it: a build folder
# inside tools/ would be read by the fences. A build whose worktree is gone
# is removed.
package_builds() {
    local place gone mine
    for place in "$BAU_ROOT/pakete"/*/; do
        gone="$(cat "$place/baum" 2>/dev/null)"
        [ -n "$gone" ] && [ ! -d "$gone" ] && rm -rf -- "$place"
    done
    mine="$BAU_ROOT/pakete/$(printf '%s' "$ROOT" | cksum | cut -d' ' -f1)"
    mkdir -p "$mine" && printf '%s\n' "$ROOT" > "$mine/baum" || return 1
    echo "$mine"
}

# Runs one package: <tree> <fences|rules> <build folder> <cases written>
# [arguments of swift test]. Red as well when no case ran, and when fewer ran
# than stand written: a target that lost its files builds and passes. A package that is not there was not
# measured, which is no green.
run_package() {
    local tree="$1" package="$2" builds="$3" written="$4" rc kept; shift 4
    RAN=0; RED_NAMES=""; BUILT=""
    [ -f "$tree/tools/$package/Package.swift" ] || { say "kein Paket tools/$package im Baum: nicht gemessen"; return 1; }
    mkdir -p "$ABLAGE_ROOT" "$builds"
    STORE="$(mktemp -d "$ABLAGE_ROOT/lauf.XXXXXX")"
    nice -n 10 "$SWIFT" test --package-path "$tree/tools/$package" --scratch-path "$builds/$package" "$@" > "$STORE/lauf.log" 2>&1 &
    CHILD=$!
    wait "$CHILD"; rc=$?
    CHILD=""
    RAN="$(cases_in "$STORE/lauf.log")"
    RED_NAMES="$(red_names_in "$STORE/lauf.log")"
    built_in "$STORE/lauf.log"
    if [ $rc -eq 0 ] && [ "$RAN" -eq 0 ]; then say "tools/$package: kein Fall gelaufen: rot"; rc=1; fi
    if [ $rc -eq 0 ] && [ "$RAN" -lt "$written" ]; then say "tools/$package: nur $RAN von $written Faellen gelaufen: rot"; rc=1; fi
    if [ $rc -ne 0 ]; then
        grep -E '✘ (Test|Suite) |error: |Fatal error|unexpected exit|crashed' "$STORE/lauf.log" | head -40
        kept="$ABLAGE_ROOT/rot-$(date +%Y%m%d-%H%M%S)-$package.log"
        cp "$STORE/lauf.log" "$kept" && say "Beleg des roten Laufs: $kept"
    fi
    rm -rf -- "$STORE"; STORE=""
    return $rc
}

# The content of the working tree as git would store it, open and new files
# included, from an index of its own, so the staged change stays as it is.
content_tree() {
    local index="$1/index" own tree
    own="$(git rev-parse --path-format=absolute --git-path index)" || return 1
    cp "$own" "$index" 2>/dev/null || return 1
    GIT_INDEX_FILE="$index" git add -A 2>/dev/null || return 1
    tree="$(GIT_INDEX_FILE="$index" git write-tree)" || return 1
    echo "$tree"
}
content_now() {
    local place tree rc
    place="$(mktemp -d "${TMPDIR:-/tmp}/lauf-inhalt.XXXXXX")" || return 1
    tree="$(content_tree "$place")"; rc=$?
    rm -rf -- "$place"
    [ $rc -eq 0 ] && [ -n "$tree" ] && echo "$tree"
}
# The green mark of the packages for a tree, in the common git directory like
# that of the text gate. A tree git does not name has no mark.
package_marks() {
    local common
    common="$(git rev-parse --path-format=absolute --git-common-dir)" || return 1
    echo "$common/lauf/pakete"
}
packages_marked() { # <tree>
    local marks
    marks="$(package_marks)" || return 1
    [ -n "$1" ] && grep -q "^pakete baum=$1 ergebnis=gruen" "$marks" 2>/dev/null
}
mark_packages() { # <tree>
    local marks
    marks="$(package_marks)" || return 1
    mkdir -p "$(dirname "$marks")" \
        && echo "pakete baum=$1 ergebnis=gruen datum=$(date +%Y-%m-%dT%H:%M:%S) zaeune=$FENCES_RAN regeln=$RULES_RAN" >> "$marks"
}

# The first stage of every run: the fences over the tree, then the pure
# rules, both also when the first is red. Leaves in RAN, RED_NAMES and BUILT
# what both said together. Under zwischen the tree is a throwaway worktree of
# a commit, so its packages are built at the standing tree. A green stage
# marks the content it read, when that content is the same after it.
FENCES_RAN=""
RULES_RAN=""
packages_first() {
    local tree="$ROOT" builds commit="" package written red=0 ran=0 names="" built=1 began=$SECONDS
    command -v "$SWIFT" >/dev/null 2>&1 || stop "kein swift ($SWIFT): die Zaeune und Regeln laufen hier nicht, kein Vermerk" 4
    if [ -n "${LAUF_ZWISCHEN:-}" ]; then
        commit="$(git rev-parse 'HEAD^{tree}')" || stop "git rev-parse scheiterte: kein Baum des Commits" 2
        standing_tree "$commit"
        tree="$STAND"; builds="$STAND_ROOT/bau"
    else
        builds="$(package_builds)" || stop "kein Ort fuer den Bau der Pakete unter $BAU_ROOT" 2
        commit="$(content_now)" || commit=""
    fi
    for package in fences rules; do
        written="$($AUSWAHL --faelle "$tree/tools/$package/Tests")" || stop "die Faelle von tools/$package liessen sich nicht zaehlen" 2
        run_package "$tree" "$package" "$builds" "$written" || red=1
        ran=$((ran + RAN)); names="${names:+$names${RED_NAMES:+;}}$RED_NAMES"; [ -n "$BUILT" ] || built=""
        if [ "$package" = fences ]; then FENCES_RAN="$RAN"; else RULES_RAN="$RAN"; fi
    done
    if [ -n "$LOCK" ]; then
        standing_whole || { say "der stehende Baum ist nicht mehr der des Commits: nicht gemessen"; red=1; built=""; }
        rm -rf -- "$LOCK"; LOCK=""
    elif [ "$red" = 0 ] && [ -n "$commit" ]; then
        [ "$(content_now)" = "$commit" ] || commit=""
    fi
    if [ "$red" = 0 ] && [ -n "$commit" ]; then
        mark_packages "$commit" || say "die Marke der Pakete liess sich nicht schreiben"
    fi
    RAN="$ran"; RED_NAMES="$names"; BUILT="$built"
    say "Stufe 1 ohne Simulator: $FENCES_RAN Zaeune, $RULES_RAN Regeln, $((SECONDS - began)) s"
    return $red
}
packages_or_stop() {
    packages_first || stop "Stufe 1 rot (tools/fences, tools/rules): kein Simulator gestartet, kein Vermerk" 1
}

# Whether every suite the arguments ask for left a trace in the log. Names
# those that did not and counts both; the whole suite asks for none by name.
suites_ran() { # <log> <arguments of xcodebuild>...
    local log="$1" names said rc; shift
    names="$(printf '%s\n' "$@" | sed -n 's|^-only-testing:MaerTests/||p')"
    [ -n "$names" ] || return 0
    said="$(echo "$names" | $ROTE ausgelassen "$log" 2>&1)"; rc=$?
    say "verlangte Suiten: $said"
    return $rc
}

# Runs MaerTests on one simulator. Arguments after the udid go to xcodebuild.
# A simulator that did not start the app (a busy Mac; no case began) is shut
# down, and the run begins once more.
run_tests() {
    local udid="$1" try rc; shift
    mkdir -p "$ABLAGE_ROOT" "$BAU_ROOT/${udid:0:8}"
    for try in 1 2; do
        STORE="$(mktemp -d "$ABLAGE_ROOT/lauf.XXXXXX")"
        nice -n 10 env -u MAER_SERVER_ACCESS_FILE -u TEST_RUNNER_MAER_SERVER_ACCESS \
            $XB test -scheme MaerTests -destination "id=$udid" -derivedDataPath "$BAU_ROOT/${udid:0:8}" \
            -resultBundlePath "$STORE/lauf.xcresult" -parallel-testing-enabled NO "$@" > "$STORE/lauf.log" 2>&1 &
        CHILD=$!
        lower_simulator "$udid" "$CHILD" &
        LOWER=$!
        wait "$CHILD"; rc=$?
        kill "$LOWER" 2>/dev/null; wait "$LOWER" 2>/dev/null
        CHILD=""; LOWER=""
        if [ $try = 2 ] || [ $rc = 0 ] || ! grep -q 'Simulator device failed to launch' "$STORE/lauf.log" \
            || grep -qE '[◇✔✘➜] Test ' "$STORE/lauf.log"; then break; fi
        say "der Simulator startete die App nicht: er faehrt herunter, und der Lauf beginnt einmal neu"
        $SIMCTL shutdown "$udid" >/dev/null 2>&1
        rm -rf -- "$STORE"; STORE=""
    done
    grep -E 'Test run with|\*\* TEST' "$STORE/lauf.log" | tail -2
    if ! secret_in_string "$STORE/lauf.log" "$BAU_ROOT/${udid:0:8}"; then
        say "ein Geheimnis in einer Zeichenkette der App: rot"; rc=1
    fi
    # A run in which no case ran measured nothing: a selection that names
    # no suite ends with passed and 0, silently. The cases of Swift Testing
    # and of XCTest together, each by the line its runner writes.
    # A suite that was asked for and did not run is named, and never green; a
    # run that ended red before its first case says why itself.
    local ran missing=""
    ran="$(cases_in "$STORE/lauf.log")"
    if [ $rc -eq 0 ] || [ "$ran" -gt 0 ]; then
        suites_ran "$STORE/lauf.log" "$@" || missing=1
    fi
    if [ $rc -eq 0 ] && [ "$ran" -eq 0 ]; then
        say "kein Fall gelaufen: rot"; rc=1
    fi
    if [ $rc -eq 0 ] && [ -n "$missing" ]; then rc=1; fi
    # For a red note: whether the build went through (no line of the
    # compiler's errors) and how many cases ran.
    RAN="$ran"
    built_in "$STORE/lauf.log"
    if [ $rc -ne 0 ]; then
        # The red cases by their markers, not every line with the word
        # error; the log stays in the store as the evidence of the red run.
        grep -E '✘ (Test|Suite) |Test Case .* failed|: error: |Fatal error|unexpected exit|crashed' "$STORE/lauf.log" | head -40
        KEPT="$ABLAGE_ROOT/rot-$(date +%Y%m%d-%H%M%S)-${udid:0:8}.log"
        cp "$STORE/lauf.log" "$KEPT" && say "Beleg des roten Laufs: $KEPT"
    fi
    # The red cases by name, and how often a case failed (once per
    # repetition in a run that repeats).
    RED_NAMES="$(red_names_in "$STORE/lauf.log")"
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

# The tree of a final run lies where it stays: never under a temporary path.
lasting_tree() {
    local real t
    real="$(cd "$ROOT" && pwd -P)/"
    for t in $TEMP_ROOTS; do
        case "$real" in "$t"*|"$(cd "$t" 2>/dev/null && pwd -P)/"*) stop "der Baum liegt unter einem temporaeren Pfad: $ROOT";; esac
        case "$ROOT/" in "$t"*) stop "der Baum liegt unter einem temporaeren Pfad: $ROOT";; esac
    done
}

RED_NAMES=""
RED_COUNT=0
# The kept log of the last red run of run_tests.
KEPT=""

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

# The paths of the tests: those of the app, which a simulator runs, and those
# of the packages.
APP_TESTS='^(MaerTests|MaerUITests)/'
PACKAGE_TESTS='^tools/(fences|rules)/Tests/'
# Whether the head changes tests: <APP_TESTS|PACKAGE_TESTS>. Stops when git
# does not say.
head_touches() {
    local paths
    paths="$(git diff-tree --no-commit-id --name-only -r --root HEAD)" \
        || stop "git diff-tree scheiterte: ob der Commit Tests aendert, ist nicht gemessen, kein Vermerk" 2
    echo "$paths" | grep -qE "$1"
}

# A commit of tests that is red notes its red cases: the proof of R8 that the
# witnesses were red before the code. Only a red at the behaviour: a build
# that failed, or a run in which no case ran, proves no witness red. Only the
# stage whose tests the commit changes: a red fence says nothing of a witness
# of the app that never ran. Under zwischen a red run notes nothing, it stops
# the package.
notes_red() { [ "$kind" = rotbeweis ] || { [ "$kind" = auswahl ] && [ -z "${LAUF_ZWISCHEN:-}" ]; }; }
note_red() { # <APP_TESTS|PACKAGE_TESTS>
    local cases
    notes_red && still_measured && head_touches "$1" || return 0
    if [ -z "$BUILT" ]; then
        say "Bau gescheitert: kein Rot"
    elif [ "${RAN:-0}" -eq 0 ]; then
        say "kein Fall gelaufen: kein Rot"
    elif [ -n "$RED_NAMES" ]; then
        cases="$(echo "$RED_NAMES" | tr ';' '\n' | grep -c .)"
        note_head "art=rot gebaut=ja gelaufen=$RAN rot=$cases" "faelle=$RED_NAMES"
    fi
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
# on origin/dev); that one line is expected, any other error is not. It runs
# before any simulator starts and from an empty folder: a file that is not
# compiled again prints no warning, which hid one for weeks.
release_symbols() {
    local dd="$BAU_ROOT/release" log began program hooks
    rm -rf -- "$dd"; mkdir -p "$dd"; log="$(mktemp "$ABLAGE_ROOT/release.XXXXXX")"; began="$(date +%s)"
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
        elif echo "$paths" | grep -qE "$APP_TESTS|$PACKAGE_TESTS"; then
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

# The -only-testing arguments for the suites of the chosen files, wherever
# below MaerTests a file lies. An attribute stands in a line above the type
# or in its own line (`@Suite struct`, `@MainActor @Suite struct`,
# `@Suite(.serialized) final class`), a modifier before the kind (`@Suite
# nonisolated struct`); tests in an extension belong to the suite it extends.
# A private type is no suite; a helper beside the suites names its other
# types too, which run nothing. A name without a file, and a file with a test
# that leads to no suite, beside other suites too, end with 1 and say so: a
# list cut short looked whole, and green was noted for what never ran.
types_of_files() {
    python3 -c "
import os, re, sys
places = {f[:-6]: os.path.join(at, f) for at, _, files in os.walk(os.path.join(sys.argv[1], 'MaerTests')) for f in files if f.endswith('.swift')}
kind = r'^(?:@\w+(?:\(.*\))?[ \t]*\n)*(?:@\w+(?:\(.*?\))?[ \t]+)*(?:(?:final|nonisolated|public|internal|package)[ \t]+)*(?:struct|class|enum|actor) (\w+)'
added = r'^extension (\w+)[^\n]*\{\n(.*?)^\}'
for name in sys.stdin.read().split():
    if name not in places:
        sys.exit('lauf: keine Testdatei ' + name)
    text = open(places[name], encoding='utf-8').read()
    suites = re.findall(kind, text, re.M) + [of for of, body in re.findall(added, text, re.M | re.S) if '@Test' in body]
    if not suites and re.search(r'^[ \t]*(?:@\w+(?:\(.*?\))?[ \t]+)*@Test\b', text, re.M):
        sys.exit('lauf: die Tests in ' + name + ' gehoeren zu keiner Suite')
    # A test outside every type begins at the margin; a mark in a text is none.
    if re.search(r'^(?:@\w+(?:\(.*\))?[ \t]*\n?)*@Test\b', re.sub(chr(34) * 3 + r'.*?' + chr(34) * 3, '', text, flags=re.S), re.M):
        sys.exit('lauf: Tests in ' + name + ' gehoeren zu keiner Suite')
    for t in dict.fromkeys(suites):
        print('-only-testing:MaerTests/' + t)" "$ROOT"
}

# Reads the suites of a plan into `args`; what does not read stops the run,
# and so does a plan without a suite, which xcodebuild would take for all; a
# change inside the two packages names none.
args_of_plan() { # <plan> <root>
    local suites
    suites="$(set -o pipefail; echo "$1" | sed -n 's/^datei //p' | ROOT="$2" types_of_files)" \
        || stop "die Suiten der Auswahl liessen sich nicht lesen: kein Lauf, kein Vermerk" 2
    args=($suites)
    [ ${#args[@]} -gt 0 ] || echo "$1" | grep -qx "art: pakete" || stop "die Auswahl nennt keine Suite: kein Lauf, kein Vermerk" 2
}

# Whether the tree is clean; what is open stands in OPEN_TREE. A state git
# did not say is not a clean one: the run stops.
OPEN_TREE=""
clean_tree() {
    OPEN_TREE="$(git status --porcelain)" || stop "git status scheiterte: ob der Baum sauber ist, ist nicht gemessen" 2
    [ -z "$OPEN_TREE" ]
}
# What a run measures is the tree of the commit it began at. A note is
# written only when the tree was clean then and is that very one at the end:
# a commit or an edit made meanwhile was not measured.
MEASURED_TREE=""
BEGAN_CLEAN=""
begin_measuring() {
    MEASURED_TREE="$(git rev-parse 'HEAD^{tree}')" || stop "git rev-parse scheiterte: kein Baum des Commits" 2
    if clean_tree; then BEGAN_CLEAN=1; else BEGAN_CLEAN=""; fi
}
still_measured() {
    local now
    now="$(git rev-parse 'HEAD^{tree}')" || stop "git rev-parse scheiterte: kein Vermerk ohne den Baum des Commits" 2
    [ -n "$BEGAN_CLEAN" ] && [ "$now" = "$MEASURED_TREE" ] && clean_tree
}
# The green note of a run: none for a tree that was open from the start, and
# a stop for one that changed meanwhile.
note_measured() { # <kind> <runtimes>
    if [ -z "$BEGAN_CLEAN" ]; then say "der Baum war offen: kein Vermerk"; return 0; fi
    still_measured || stop "der Baum hat sich waehrend des Laufs geaendert: kein Vermerk" 1
    write_note "$1" "$2"
}
# Writes a note line at a commit, with its tree and the time: <commit>
# <fields before the tree> [fields after the time]. A note without its tree,
# or one git did not write, is none: the run stops and says so.
note_at() {
    local tree line
    tree="$(git rev-parse "$1^{tree}")" || stop "git rev-parse scheiterte: kein Vermerk ohne den Baum des Commits" 2
    line="lauf $2 baum=$tree datum=$(date +%Y-%m-%dT%H:%M:%S)${3:+ $3}"
    git notes --ref=lauf append -m "$line" "$1" || stop "git notes scheiterte: kein Vermerk" 2
    UNSENT=1
    say "Vermerk: $line"
}
# The notes of the server beside the ones here. Two machines write notes, so
# neither side is ahead of the other: a commit both noted keeps the lines of
# both. Without a server, or without notes there, the ones here stay.
take_notes() {
    local before
    git fetch -q origin "+$NOTES:$SERVER_NOTES" 2>/dev/null || return 0
    if ! git rev-parse -q --verify "$NOTES" >/dev/null; then git update-ref "$NOTES" "$SERVER_NOTES"; return; fi
    before="$(git notes --ref=lauf list)" || { say "die Vermerke liessen sich nicht lesen"; return; }
    git notes --ref=lauf merge -q -s union "$SERVER_NOTES" 2>/dev/null \
        || { git notes --ref=lauf merge --abort 2>/dev/null; say "die Vermerke des Servers liessen sich nicht dazunehmen"; return; }
    notes_by_date "$before"
}
# The last line of a note is the last word, so the lines of every note that
# changed since the list given stand by their date, each once; a line without
# a date stays ahead. The date names no zone: this holds as long as the
# machines that write notes stand in the same one.
notes_by_date() { # <list of the notes before>
    local all c was now
    all="$(git notes --ref=lauf list)" || { say "die Vermerke liessen sich nicht lesen"; return; }
    for c in $(echo "$all" | grep -vFx -f <(printf '%s\n' "$1") | cut -d' ' -f2); do
        was="$(git notes --ref=lauf show "$c")" || { say "der Vermerk an $(short "$c") liess sich nicht lesen"; continue; }
        now="$(printf '%s\n' "$was" | awk 'NF && !seen[$0]++ { d = ""; if (match($0, / datum=[0-9T:-]+/)) d = substr($0, RSTART + 7, RLENGTH - 7); print d "\t" $0 }' \
            | LC_ALL=C sort -s -t "$(printf '\t')" -k1,1 | cut -f2-)"
        [ "$now" = "$(printf '%s\n' "$was" | grep .)" ] || git notes --ref=lauf add -f -F - "$c" <<< "$now" 2>/dev/null \
            || say "der Vermerk an $(short "$c") liess sich nicht ordnen"
    done
}
send_notes() {
    take_notes
    LAUF_PUSH=1 git push -q origin "$NOTES:$NOTES" 2>/dev/null || say "die Vermerke gingen nicht zum Server, der naechste Push nimmt sie mit"
}
note_head() { note_at HEAD "$@"; }

# A red full run that ended on both runtimes stays of use: its note
# (art=grundlage, ergebnis=rot) names every red case as xcodebuild takes it.
# It is no green and no red of R8. A run that was cut short, or a red case
# without a name of its own, leaves none, and it says why. One whose cases
# were all green and that stopped only afterwards is a ground without a red
# case (ergebnis=offen, rote=keine). <what rote.py read>
note_full_red() {
    local how=rot machine
    case "$1" in *" rote=keine") how=offen;; esac
    machine="$(machine_fields)"
    note_head "art=grundlage laufzeiten=27,18.6 ergebnis=$how" "${machine:+$machine }$1"
}
# The same for verteilt, from its lines, what it kept and the logs of its red
# parts.
note_split_red() { # <protocol> <log>...
    local protocol="$1" said; shift
    said="$($ROTE voll "$protocol" "$BAU_ROOT/gemessen.json" "$MEASURED_TREE" "$@" 2>&1)" \
        || { say "der volle Lauf ist keine Grundlage: $said"; return 1; }
    note_full_red "$said"
}
# And for abschluss, which stops at a red on 27: only a red on 18.6 ended on
# both, when as many cases ran there as on 27.
note_second_red() { # <cases on 27>
    local said
    [ -n "$BUILT" ] && [ "$RAN" = "$1" ] || { say "der rote volle Lauf ist keine Grundlage: auf 18.6 liefen $RAN von $1 Faellen"; return 1; }
    said="$($ROTE rot 18.6 "$KEPT" 2>&1)" && [ -n "$said" ] \
        || { say "der rote volle Lauf ist keine Grundlage: ${said:-kein roter Fall beim Namen}"; return 1; }
    note_full_red "gelaufen=27:$1,18.6:$RAN rot=$(echo "$said" | tr ',' '\n' | grep -c .) rote=$said"
}

# A full run that was red, or whose suite did not come to its end, and that
# left no ground blocks (art=sperre): nachlauf does not reach past it for an
# older one, whose selection need not hold what was red here. Only once a case
# began: a halt before the first one (space, build) blocks
# nothing. The next whole run at this commit or a later one lifts it.
block_ground() { # <log>...
    grep -qE '(◇|✔|✘|➜) Test ("|[A-Za-z_`]+[^ ]*\()' "$@" 2>/dev/null || return 0
    still_measured || return 0
    note_head "art=sperre laufzeiten=27,18.6 ergebnis=rot"
}
# Set while the suite of a full run goes: one that is ended there blocks too.
SUITE_RUNS=""
block_cut() {
    [ -n "$SUITE_RUNS" ] && [ -n "$STORE" ] || return 0
    SUITE_RUNS=""
    block_ground "$STORE"/27-*.log "$STORE"/18.6-*.log "$STORE/lauf.log"
}

# The run a correction is measured against, from the commit given or the
# nearest behind the head: a full run with such a note at its tree or the
# green note of a final run (abschluss), judged as a push judges it, or a
# nachlauf that ended on both runtimes, red (art=grundlage) or green
# (art=korrektur). One of a nachlauf names the run it started from (seit=)
# and the full run at the beginning (voll=), and counts only when each run
# behind it is exactly the one it names, down to that full run. A chain with
# a gap falls back to the nearest full run, and its red cases go along.
# Prints the commit, that of the full run and the red cases their lines name,
# those of a nachlauf that left no ground of its own included; a green one
# names none, and a full run that blocks says gesperrt when no whole one
# followed at its commit. Returns 1 without one, 2 when git did not say.
full_red() { # [commit]
    local list noted notes tree lines last link c rc
    local top="" root="" want="" reds="" lost=""
    list="$(git rev-parse --verify -q "${1:-HEAD}^{commit}")" || return 1
    noted="$(git notes --ref=lauf list)" || return 2
    [ -n "$noted" ] || return 1
    c="$list"
    list="$(git rev-list "$c")" || return 2
    list="$(echo "$list" | grep -Fxf <(echo "$noted" | cut -d' ' -f2))"
    # A commit that is named has to be a ground itself.
    [ -z "${1:-}" ] || [ "${list%%$'\n'*}" = "$c" ] || return 1
    for c in $list; do
        notes="$(git notes --ref=lauf show "$c" 2>/dev/null)"; rc=$?
        [ $rc -le 1 ] || return 2
        tree="$(git rev-parse "$c^{tree}")" || return 2
        last="$(echo "$notes" | grep -E '^lauf art=(grundlage|abschluss|sperre) ' | grep " baum=$tree " | grep -vE ' (nachlauf|voll)=' | tail -1)"
        case "$last" in "lauf art=sperre "*) echo "$c $c gesperrt"; return 0;; esac
        lines="$(echo "$notes" | grep '^lauf art=grundlage ' | grep " baum=$tree ")"
        link=""
        if [ -z "$last" ]; then
            link="$(echo "$notes" | grep -E '^lauf art=(grundlage|korrektur) ' | grep " baum=$tree " | grep -E ' seit=[0-9a-f]{40} voll=[0-9a-f]{40} ' | tail -1)"
            case "$link" in "lauf art=korrektur "*)
                note_ok "$c" korrektur 27,18.6 >/dev/null; rc=$?
                [ $rc -ne 2 ] || return 2
                [ $rc = 0 ] || link="";;
            esac
            # The last run at a tree says what is red there; the red cases of
            # later ones that left no ground join it.
            case "$link" in "lauf art=grundlage "*) last="$link";; esac
            [ -z "$link" ] || lines="$last
$(echo "$lines" | grep ' nachlauf=')"
        fi
        lines="$(echo "$lines" | sed -n 's/.* rote=//p')"
        if [ -z "$link" ] && { [ -z "$last" ] || [ -z "$lines" ]; }; then
            note_ok "$c" abschluss 27,18.6 >/dev/null; rc=$?
            [ $rc -ne 2 ] || return 2
            if [ $rc != 0 ]; then [ -z "${1:-}" ] || [ -n "$top" ] || return 1; continue; fi
        fi
        lines="$(echo "$lines" | tr ',' '\n' | grep -vx keine)"
        if [ -n "$link" ]; then
            # The tree measured now is no ground for itself: it runs again
            # against the one before.
            [ "$tree" != "${MEASURED_TREE:-}" ] || continue
            if [ -z "$top" ] || [ "$c" != "$want" ] || [[ "$link" != *" voll=$root "* ]]; then
                [ -z "$top" ] || lost="$lost
$reds"
                top="$c"; reds="$lines"
                root="$(echo "$link" | sed 's/.* voll=\([0-9a-f]*\) .*/\1/')"
            fi
            want="$(echo "$link" | sed 's/.* seit=\([0-9a-f]*\) .*/\1/')"
            continue
        fi
        if [ -z "$top" ] || [ "$c" != "$want" ] || [ "$c" != "$root" ]; then
            [ -z "$top" ] || lost="$lost
$reds"
            top="$c"; reds="$lines"
        fi
        echo "$top $c $(printf '%s\n' "$reds" "$lost" | grep . | sort -u | paste -sd ',' -)"
        return 0
    done
    return 1
}
# The one version a commit carries at all places of its project file; nothing
# when it names none or several.
version_at() { # <commit>
    local all
    # git: a commit without the project file names no version, which is the answer.
    all="$(git show "$1:$STAMPED" 2>/dev/null | sed -n 's/^[[:space:]]*MARKETING_VERSION = \([0-9.]*\);$/\1/p' | sort -u)"
    case "$all" in *$'\n'*) ;; *) echo "$all";; esac
}
# A version has one full run. The second one asked for becomes the correction
# after the first (kind nachlauf), unless a reason is given (--voll) or the
# selection cannot tell what the change touches; the reason stands in the
# note (grund=). It never stops a run, it takes the shorter way.
FULL_WHY=""
one_full_run() { # [--voll <reason>]
    local found version root why rc
    if [ "${1:-}" = --voll ]; then
        [ $# -eq 2 ] && [ -n "$2" ] || stop "$kind --voll verlangt einen Grund: --voll \"<Grund>\"" 2
        FULL_WHY="$2"; say "ein voller Lauf auf Verlangen: $2"; return 0
    fi
    [ $# -eq 0 ] || stop "$kind kennt nur --voll \"<Grund>\": $*" 2
    version="$(version_at HEAD)"
    [ -n "$version" ] || return 0
    found="$(full_red)"; rc=$?
    [ $rc -ne 2 ] || stop "die Vermerke liessen sich nicht lesen: nicht gemessen" 2
    root="$(echo "$found" | cut -d' ' -f2)"
    if [ $rc != 0 ] || [ "$(version_at "$root")" != "$version" ]; then say "der erste volle Lauf fuer $version"; return 0; fi
    # In a shell of its own: what demands the full run stops there.
    why="$(AUSWAHL="python3 -I $ROOT_OF_SCRIPT/lauf/auswahl.py"; after_red 2>&1)"; rc=$?
    [ $rc -ne 2 ] || stop "$(echo "$why" | tail -1 | sed 's/^lauf: //')" 2
    if [ $rc = 0 ]; then
        say "$version hat seinen vollen Lauf an $(short "$root"): nachlauf statt $kind (noch einmal ganz: $kind --voll \"<Grund>\")"
        kind=nachlauf; way=verteilt; return 0
    fi
    if note_ok HEAD "abschluss korrektur" 27,18.6 >/dev/null; then
        say "der gruene Vermerk an diesem Stand steht schon, kein Lauf (noch einmal ganz: $kind --voll \"<Grund>\")"; exit 0
    fi
    FULL_WHY="$(echo "$why" | tail -1 | sed 's/^lauf: //')"
    say "$version hat seinen vollen Lauf an $(short "$root"), doch nachlauf reicht nicht: $FULL_WHY"
}
# What the push will still ask besides this run, said before it begins, so
# both can go beside each other.
before_the_push() {
    local why rc
    git rev-parse -q --verify origin/dev >/dev/null || return 0
    why="$(package_ok HEAD 1)"; rc=$?
    [ $rc -ne 2 ] || { say "was dem Push fehlt, ist nicht gemessen: $why"; return 0; }
    why="$(echo "$why" | paste -sd ";" - | sed "s/;/; /g")"
    say "dem Push fehlt ausser diesem Lauf: ${why:-nichts}; frei sind $(free_gb) GiB, verlangt $MIN_GB"
}
# What nachlauf runs: the red cases of the run it starts from and the
# selection of everything that changed since its tree. Leaves SINCE (that
# run), FULL_RUN (the full one at the beginning), RED_CASES and CHOSEN for the
# note, and `args`. Whatever cannot be told demands the full run; what is not
# known is never "not hit".
SINCE=""
FULL_RUN=""
RED_CASES=""
CHOSEN=""
after_red() { # [commit]
    local found tree plan why red id rc
    found="$(full_red "${1:-}")"; rc=$?
    [ $rc -ne 2 ] || stop "die Vermerke liessen sich nicht lesen: nicht gemessen" 2
    [ $rc = 0 ] || stop "kein voller Lauf als Grundlage, der auf 27 und 18.6 zu Ende lief: voller Lauf verlangt" 1
    SINCE="${found%% *}"; found="${found#* }"
    FULL_RUN="${found%% *}"; found="${found#* }"
    tree="$(git rev-parse "$SINCE^{tree}")" || stop "git rev-parse scheiterte: kein Baum des Laufs davor" 2
    [ "$tree" != "$MEASURED_TREE" ] || stop "seit dem Lauf an $(short "$SINCE") ist nichts geaendert" 1
    [ "$found" != gesperrt ] || stop "gesperrt durch den vollen Lauf an $(short "$SINCE"), der rot war oder nicht zu Ende lief: voller Lauf verlangt" 1
    case ",$found," in *,unlesbar,*) stop "ein roter Fall eines Nachlaufs hat keinen Namen: voller Lauf verlangt" 1;; esac
    [ -z "$found" ] || why="$($ROTE da "$found" 2>&1)" || stop "voller Lauf verlangt: $why" 1
    plan="$($AUSWAHL --seit "$tree")" || stop "die Auswahl seit $(short "$SINCE") scheiterte: kein Lauf" 2
    why="$(echo "$plan" | sed -n 's/^voller Lauf: //p' | head -5 | paste -sd ' ' -)"
    [ -z "$why" ] || stop "voller Lauf verlangt, was sie treffen ist nicht bekannt: $why" 1
    args_of_plan "$plan" "$ROOT"
    CHOSEN="$(printf '%s\n' "${args[@]}" | sed 's|^-only-testing:MaerTests/||' | paste -sd ',' -)"
    # A red case runs with its suite, the unit verteilt.py splits.
    for red in $(echo "$found" | tr ',' ' '); do
        id="${red#*:}"
        args+=("-only-testing:MaerTests/${id%%/*}")
    done
    RED_CASES="$found"
    say "seit dem Lauf an $(short "$SINCE") (voller Lauf an $(short "$FULL_RUN")), rote Faelle: ${RED_CASES:-keine}"
    echo "$plan" | grep -v '^datei ' | sed 's/^/lauf: /'
    say "gewaehlt sind $(printf '%s\n' "${args[@]}" | sort -u | grep -c .) Suiten"
}
# A red nachlauf that ended on both runtimes is a ground itself, at its own
# tree: every suite it chose ran with all of its cases, and so did every red
# case it was given. What was green there is not run again.
note_link_red() { # <suites> <protocol> <measured> <log>...
    local suites="$1" protocol="$2" kept="$3" said; shift 3
    said="$(red_cases_ran "$@")" && said="$($ROTE nachlauf "$suites" "$protocol" "$kept" "$MEASURED_TREE" "$@" 2>&1)" \
        || { say "der Nachlauf ist keine Grundlage: $said"; return 1; }
    note_head "art=grundlage laufzeiten=27,18.6 ergebnis=rot" "seit=$SINCE voll=$FULL_RUN $said"
}
# What is red in a nachlauf that is no ground itself joins the red cases of
# the run it started from, so the next correction runs it again; also those
# of the nearest one, when another was named.
note_new_red() {
    local at to runtime log said rc all=""
    at="$(git rev-parse HEAD)" || stop "git rev-parse scheiterte: kein Vermerk ohne den Commit des Nachlaufs" 2
    for runtime in 27 18.6; do
        for log in "$STORE/$runtime"-*.log; do
            [ -f "$log" ] || continue
            said="$($ROTE rot "$runtime" "$log" 2>&1)" || { say "$said"; said=unlesbar; }
            [ -z "$said" ] || all="${all:+$all,}$said"
        done
    done
    [ -n "$all" ] || return 0
    to="$(full_red)" || stop "die Vermerke liessen sich nicht lesen: das Rot des Nachlaufs hat keinen Ort" 2
    to="${to%% *}"
    # An earlier nachlauf at this commit is what the next one starts from.
    said="$(git notes --ref=lauf show "$at" 2>/dev/null)"; rc=$?
    [ $rc -le 1 ] || stop "git notes scheiterte: das Rot des Nachlaufs hat keinen Ort" 2
    echo "$said" | grep -qE '^lauf art=(grundlage|korrektur) .* seit=' && to="$to $at"
    for to in $(printf '%s\n' "$SINCE" $to | sort -u); do
        note_at "$to" "art=grundlage laufzeiten=27,18.6 ergebnis=rot" "nachlauf=$at rote=$all"
    done
}
# The red cases of the run before have to have run: a name that finds nothing
# would end green as well. Says which did not and returns 1.
red_cases_ran() { # <log>...
    local runtime log all
    [ -n "$RED_CASES" ] || return 0
    all="$(mktemp "${TMPDIR:-/tmp}/lauf-rote.XXXXXX")" || { echo "kein Ort fuer die Protokolle"; return 1; }
    for runtime in 27 18.6; do
        for log in "$@"; do
            case "${log##*/}" in "$runtime"-[0-9]*.log|*-"$runtime"-[0-9]*.log) cat "$log";; esac
        done > "$all"
        $ROTE gelaufen "$runtime" "$all" "$RED_CASES" 2>&1 || { rm -f "$all"; return 1; }
    done
    rm -f "$all"
}

# The testbeds of the scripts: test-hooks.sh for the commit hooks,
# test-lauf.sh for the run script, its selection and pre-push. A note runs
# the ones its change touches and names them; before, a commit of only
# scripts got a green note without them.
BENCH_NOTE=""
# The testbeds a change since the base touches, the working tree included;
# without a base, both. A change of the hooks touches both: the cases of
# pre-push, which reads rules.py through ask-rules.sh, are in test-lauf.sh.
# So does a change of the two fences rules.py reads its names and shapes from.
HOOK_SOURCES='^scripts/hooks/|^tools/fences/Tests/FenceTests/(TextGate/PublicReadmeFenceTests|Repository/CommentReader)\.swift$'
benches_touched() {
    local base="$1" paths untracked
    [ -n "$base" ] || { echo "hooks,lauf"; return 0; }
    paths="$(git diff --name-only "$base")" || return 2
    untracked="$(git ls-files --others --exclude-standard -- scripts)" || return 2
    paths="$paths
$untracked"
    if echo "$paths" | grep -qE "$HOOK_SOURCES"; then echo "hooks,lauf"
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
    # The testbeds of the tree the run measures.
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
# The suite of auswahl and voll, and after a green one the testbeds of the
# scripts the change since the base touches: their note is that of a commit,
# and a commit of scripts is green with its testbeds. Returns the suite's
# return; the testbeds stop the run themselves.
measured() {
    local base="$1"; shift
    run_tests "$@" || return $?
    benches_after "$base"
}

# The testbeds after a green run of the suite: green goes on, a red at a
# commit of only testbeds notes its proven red, anything else stops.
benches_after() {
    local base="$1" rc list
    list="$(benches_touched "$base")" || stop "git diff oder git ls-files scheiterte: welche Pruefstaende die Aenderung beruehrt, ist nicht gemessen, kein Vermerk" 2
    run_benches "$list"; rc=$?
    [ $rc = 0 ] && return 0
    [ $rc = 2 ] && stop "ein Pruefstand endete ohne seine Schlusszeile: kein Vermerk" 1
    if notes_red && still_measured && only_benches; then
        note_head "art=rot gebaut=ja gelaufen=$BENCH_RAN rot=$BENCH_RED" "pruefstand=$BENCH_RED_OF faelle=$BENCH_RED_NAMES"
    fi
    stop "Pruefstand rot ($BENCH_RED_OF): kein gruener Vermerk" 1
}

# The testbeds of a final run do not hold the note of the app: they run once
# it stands and leave a line of their own (art=pruefstand) at the same tree.
# A red one ends the run red, and no push to dev takes the scripts then.
benches_own_note() {
    local list rc
    # git: without a base both testbeds run.
    list="$(benches_touched "$(git merge-base origin/dev HEAD 2>/dev/null)")" || stop "git diff oder git ls-files scheiterte: welche Pruefstaende die Aenderung beruehrt, ist nicht gemessen" 2
    [ -n "$list" ] && [ -z "${LAUF_IM_PRUEFSTAND:-}" ] || return 0
    run_benches "$list"; rc=$?
    [ $rc != 2 ] || stop "ein Pruefstand endete ohne seine Schlusszeile: kein Vermerk der Pruefstaende" 1
    still_measured || stop "der Baum hat sich waehrend der Pruefstaende geaendert: ihr Vermerk entfaellt" 1
    if [ $rc = 0 ]; then note_head "art=pruefstand pruefstaende=$list ergebnis=gruen gelaufen=$BENCH_RAN"; return 0; fi
    note_head "art=pruefstand pruefstaende=$list ergebnis=rot gelaufen=$BENCH_RAN rot=$BENCH_RED" "faelle=$BENCH_RED_NAMES"
    stop "Pruefstand rot ($BENCH_RED_OF): die Skripte gehen so nicht nach dev" 1
}
# Under the mark of a testbed none runs, and the note of the app says so.
benches_marked() {
    [ -n "${LAUF_IM_PRUEFSTAND:-}" ] || return 0
    local list
    # git: without a base both testbeds count as touched.
    list="$(benches_touched "$(git merge-base origin/dev HEAD 2>/dev/null)")" || stop "git diff oder git ls-files scheiterte: welche Pruefstaende die Aenderung beruehrt, ist nicht gemessen, kein Vermerk" 2
    run_benches "$list"
}
# A push of scripts: the last word of their testbeds at this tree. A red one
# stops it, a missing one is said.
benches_of_push() { # <commit>
    local list notes rc tree last
    # git: without a base both testbeds count as touched.
    list="$(benches_touched "$(git merge-base origin/dev "$1")")" || stop "git diff scheiterte: welche Pruefstaende die Aenderung beruehrt, ist nicht gemessen" 2
    [ -n "$list" ] || return 0
    notes="$(git notes --ref=lauf show "$1" 2>/dev/null)"; rc=$?
    [ $rc -le 1 ] || stop "push dev: $(unmeasured "notes show")" 2
    tree="$(git rev-parse "$1^{tree}")" || stop "push dev: $(unmeasured rev-parse)" 2
    last="$(echo "$notes" | grep -E '^lauf .*pruefstaende=(hooks|lauf)' | grep " baum=$tree " | tail -1)"
    case "$last" in
        "") say "nur ein Hinweis: die Pruefstaende $list liefen an diesem Stand nicht (lauf.sh pruefstand)";;
        *" ergebnis=rot "*) stop "push dev: die Pruefstaende der Skripte sind rot: $(echo "$last" | sed 's/.* faelle=//')";;
    esac
}

# Suites a split run found red at this tree in an earlier run.
RED_BEFORE=""
write_note() {
    local more=""
    [ -n "$RED_BEFORE" ] && more="vorher_rot=$RED_BEFORE"
    [ -n "$BENCH_NOTE" ] && more="${more:+$more }pruefstaende=$BENCH_NOTE"
    [ -n "$FENCES_RAN" ] && more="${more:+$more }zaeune=$FENCES_RAN regeln=$RULES_RAN"
    [ -n "$LOAD_START" ] && more="${more:+$more }$(machine_fields)"
    [ -z "$FULL_WHY" ] || more="${more:+$more }grund=$(echo "$FULL_WHY" | tr -cs '[:alnum:].,/-' '_' | sed 's/_$//')"
    [ -n "$FULL_RUN" ] && more="${more:+$more }seit=$SINCE voll=$FULL_RUN rote=${RED_CASES:-keine} auswahl=$CHOSEN"
    note_head "art=$1 laufzeiten=$2 ergebnis=gruen" "$more"
}

# A note line at the commit whose kind is one of the given and whose tree is
# the commit's tree. Prints why when there is none. Returns 2 when git did
# not say: a commit without a note ends git notes show with 1, a failure
# with more. The kind dokumente asks for the note of the documents instead,
# which lies under a name of its own.
note_ok() {
    local commit="$1" kinds="$2" runtimes="${3:-}" notes tree rc
    if [ "$kinds" = dokumente ]; then
        before_the_list "$commit"; rc=$?
        [ $rc -ne 0 ] || return 0
        [ $rc -ne 2 ] || { unmeasured "am Verzeichnis der Dokumente"; return 2; }
        notes="$(git notes --ref=dokumente show "$commit" 2>/dev/null)"; rc=$?
        [ $rc -le 1 ] || { unmeasured "notes show"; return 2; }
        [ -n "$notes" ] || { echo "kein Vermerk der Dokumente am Commit $(short "$commit")"; return 1; }
        documents_judged "$commit" "$notes"
        return
    fi
    notes="$(git notes --ref=lauf show "$commit" 2>/dev/null)"; rc=$?
    [ $rc -le 1 ] || { unmeasured "notes show"; return 2; }
    [ -n "$notes" ] || { echo "kein Vermerk am Commit $(short "$commit")"; return 1; }
    tree="$(git rev-parse "$commit^{tree}")" || { unmeasured rev-parse; return 2; }
    # A commit that holds the fence program needs a note that names its cases
    # and those of the rules: a run script without that stage did not ask
    # them, and MaerTests no longer holds them.
    local line kind fits="" marked="" unstaged="" stage
    stage="$(git ls-tree --name-only "$commit" -- tools/fences/Package.swift)" || { unmeasured ls-tree; return 2; }
    while read -r line; do
        kind="$(echo "$line" | sed -n 's/.*art=\([a-z]*\).*/\1/p')"
        case " $kinds " in *" $kind "*) ;; *) continue;; esac
        echo "$line" | grep -q "ergebnis=gruen" || continue
        # A note made under the mark of a run inside a testbed ran none of
        # them: it is never taken.
        if echo "$line" | grep -q "pruefstaende=marke"; then marked=1; continue; fi
        if [ -n "$runtimes" ]; then echo "$line" | grep -q "laufzeiten=$runtimes" || continue; fi
        if [ -n "$stage" ] && ! echo "$line" | grep -qE "zaeune=[1-9][0-9]* regeln=[1-9]"; then unstaged=1; continue; fi
        fits=1
        echo "$line" | grep -q "baum=$tree" && return 0
    done <<< "$notes"
    if [ -n "$fits" ]; then echo "der Vermerk passt nicht zum Inhalt des Commits $(short "$commit")"; return 1; fi
    if [ -n "$marked" ]; then echo "der Vermerk am Commit $(short "$commit") entstand unter der Marke eines Pruefstands (pruefstaende=marke): kein Push nimmt ihn"; return 1; fi
    if [ -n "$unstaged" ]; then echo "der Vermerk am Commit $(short "$commit") nennt keine Zaeune und Regeln (zaeune=, regeln=): sein Lauf hat sie nicht gefragt"; return 1; fi
    echo "kein Vermerk der Art ($kinds${runtimes:+, $runtimes}) am Commit $(short "$commit")"
    return 1
}

# Whether a commit is from before the list of the documents: dev has the
# commit that brought it, and this one does not stand on it. A commit that
# took the list out does, and stays refused. Returns 2 not measured.
before_the_list() { # <commit>
    local added rc
    added="$(git log --diff-filter=A --format=%H origin/dev -- "$DOC_LIST")" || return 2
    added="$(echo "$added" | tail -1)"
    [ -n "$added" ] || return 1
    git merge-base --is-ancestor "$added" "$1" 2>/dev/null; rc=$?
    case $rc in 0) return 1;; 1) return 0;; *) return 2;; esac
}
# The documents of a commit as its own list names them, one line each:
# <version> <kind> <path>. Returns 1 with the reason for a commit without the
# list, an empty list and an entry without a file, 2 not measured.
documents_at() { # <commit>
    local tree list listed
    tree="$(git ls-tree -r "$1")" || { unmeasured ls-tree; return 2; }
    echo "$tree" | grep -q "[[:space:]]$DOC_LIST\$" || { echo "der Commit $(short "$1") hat kein Verzeichnis $DOC_LIST"; return 1; }
    list="$(git show "$1:$DOC_LIST")" || { unmeasured show; return 2; }
    listed="$(awk 'NR == FNR { split($0, half, "\t"); split(half[1], part, " "); version[half[2]] = part[3]; next }
        /^[ \t]*(#|$)/ { next }
        { kind = $1; path = $0; sub(/^[^ ]+ +/, "", path); print (path in version ? version[path] : "-"), kind, path }' \
        <(echo "$tree") <(echo "$list"))"
    [ -n "$listed" ] || { echo "das Verzeichnis $DOC_LIST am Commit $(short "$1") ist leer"; return 1; }
    if echo "$listed" | grep -q '^- '; then
        echo "$DOC_LIST nennt am Commit $(short "$1") Dateien, die es nicht gibt: $(echo "$listed" | sed -n 's/^- [^ ]* //p' | paste -sd ',' -)"; return 1
    fi
    echo "$listed"
}
# Whether the project file differs between two commits in nothing but the
# numbers of the version stamp.
only_stamped() { # <commit> <commit>
    local one other
    one="$(git show "$1:$STAMPED")" || return 1
    other="$(git show "$2:$STAMPED")" || return 1
    unstamped() { sed -E 's/^([[:space:]]*(MARKETING_VERSION|CURRENT_PROJECT_VERSION) = )[0-9.]+;$/\1;/' <<< "$1"; }
    [ "$(unstamped "$one")" = "$(unstamped "$other")" ]
}
# The paths of code that differ between two commits: every path that is no
# document of the list at the second one, tests and tools included. Left out
# are a document that went and the version stamp. Returns 2 not measured.
code_between() { # <commit> <commit> <documents of the second>
    local changed before path rc
    changed="$(git diff --no-renames --name-status "$1" "$2")" || { unmeasured diff; return 2; }
    before="$(documents_at "$1")"; rc=$?
    case $rc in 1) before="";; 2) echo "$before"; return 2;; esac
    awk '{ mark = $1; path = $0; sub(/^[^ ]+ [^ ]+ /, "", path) }
        FILENAME == ARGV[1] { now[path] = 1; next }
        FILENAME == ARGV[2] { before[path] = 1; next }
        { path = $0; sub(/^[^\t]*\t/, "", path) }
        path != "" && !(path in now) && !(mark == "D" && path in before) { print path }' \
        <(echo "$3") <(echo "$before") <(echo "$changed") | while read -r path; do
        if [ "$path" = "$STAMPED" ] && only_stamped "$1" "$2"; then continue; fi
        echo "$path"
    done
}
# What changed between two commits beyond documents, pictures of the readmes
# and the version stamp, one path each. A document the app carries or a suite
# of the app reads counts as code here. Returns 2 not measured.
APP_READS='^(site/|LICENSE|docs/maer-sync-contract\.md$)'
PICTURES='^(screenshots/.*|docs/[^/]*)\.(png|jpe?g|webp|svg)$'
beyond_texts() { # <commit> <commit>
    local listed code changed rc
    listed="$(documents_at "$2")"; rc=$?
    [ $rc -ne 2 ] || { echo "$listed"; return 2; }
    [ $rc = 0 ] || listed=""
    code="$(code_between "$1" "$2" "$listed")" || { echo "$code"; return 2; }
    changed="$(git diff --no-renames --name-only "$1" "$2")" || { unmeasured diff; return 2; }
    printf '%s\n' "$code" "$(echo "$changed" | grep -E "$APP_READS")" | grep . | grep -vE "$PICTURES" | sort -u
    return 0
}
# The judgement of the text of a note of the documents at a commit: its first
# line says up to which commit the code was read, since which one, and the
# tree; below it one line per document with verdict and version. It holds when
# every document of the list stands in it with the version the commit has and
# no code came after the commit that was read. Prints why not.
documents_judged() { # <commit> <text>
    local commit="$1" head rest tree listed gaps read code rc
    head="$(sed -n 1p <<< "$2")"; rest="$(sed 1d <<< "$2" | grep .)"
    if ! echo "$head" | grep -qE '^dokumente gelesen=[0-9a-f]{40} seit=([0-9a-f]{40}|anfang) baum=[0-9a-f]{40} datum=[0-9T:-]+$' \
        || echo "$rest" | grep -qvE '^(stimmt|berichtigt) [0-9a-f]{40} .'; then
        echo "der Vermerk der Dokumente am Commit $(short "$commit") ist nicht lesbar"; return 1
    fi
    tree="$(git rev-parse "$commit^{tree}")" || { unmeasured rev-parse; return 2; }
    listed="$(documents_at "$commit")"; rc=$?
    [ $rc = 0 ] || { echo "$listed"; return $rc; }
    gaps="$(awk '{ version = $1; path = $0; sub(/^[^ ]+ [^ ]+ /, "", path) }
        FILENAME == ARGV[1] { checked[path] = $2; next }
        !(path in checked) { missing = missing (missing ? ", " : "") path; next }
        checked[path] != version { changed = changed (changed ? ", " : "") path }
        END { if (missing) print "nicht geprueft: " missing; if (changed) print "nach der Pruefung geaendert: " changed }' \
        <(echo "$rest") <(echo "$listed"))"
    [ -z "$gaps" ] || { echo "$gaps"; return 1; }
    echo "$head" | grep -q "baum=$tree" || { echo "der Vermerk der Dokumente gehoert zu einem anderen Inhalt als dem des Commits $(short "$commit")"; return 1; }
    read="$(echo "$head" | sed -E 's/.*gelesen=([0-9a-f]+).*/\1/')"
    git merge-base --is-ancestor "$read" "$commit" 2>/dev/null; rc=$?
    [ $rc -le 1 ] || { unmeasured "merge-base am gelesenen Commit $read"; return 2; }
    [ $rc = 0 ] || { echo "der gelesene Commit $(short "$read") liegt nicht vor $(short "$commit")"; return 1; }
    code="$(code_between "$read" "$commit" "$listed")"; rc=$?
    [ $rc = 0 ] || { echo "$code"; return 2; }
    [ -z "$code" ] || { echo "nach dem gelesenen Commit $(short "$read") kam Code dazu: $(echo "$code" | head -5 | paste -sd ',' - | sed 's/,/, /g')$([ "$(echo "$code" | wc -l)" -le 5 ] || echo " und $(($(echo "$code" | wc -l) - 5)) weitere")"; return 1; }
}
# Up to which commit the code was read at the last check: that of the nearest
# commit behind this one whose note of the documents holds, or anfang.
documents_since() { # <commit>
    local noted behind text c rc
    noted="$(git notes --ref=dokumente list)" || { unmeasured "notes list"; return 2; }
    behind="$(git rev-list "$1")" || { unmeasured rev-list; return 2; }
    for c in $(echo "$behind" | sed 1d | grep -Fxf <(echo "$noted" | sed -n 's/.* //p')); do
        note_ok "$c" dokumente >/dev/null; rc=$?
        [ $rc -ne 2 ] || { unmeasured "am Vermerk der Dokumente von $(short "$c")"; return 2; }
        [ $rc = 0 ] || continue
        text="$(git notes --ref=dokumente show "$c")" || { unmeasured "notes show"; return 2; }
        sed -nE '1s/.*gelesen=([0-9a-f]+).*/\1/p' <<< "$text"
        return 0
    done
    echo anfang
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
    why="$(note_ok "$commit" "auswahl doku voll abschluss korrektur")"; rc=$?
    [ $rc -ne 2 ] || { echo "$why"; return 2; }
    [ $rc -ne 0 ] || return 0
    parents="$(git rev-list --parents -n 1 "$commit")" || { unmeasured "rev-list --parents"; return 2; }
    [ "$(echo "$parents" | wc -w)" -le 2 ] || return 1
    red_note_ok "$commit"; rc=$?
    case $rc in 0) echo rot;; 2) unmeasured "am Vermerk von $(short "$commit")";; esac
    return $rc
}

# Whether a commit says it is red: its message begins with "Red: ". One that
# says so without a red is refused until the proof is there; one that is red
# and does not say so is no proof for R8, which asks for the red before the
# code. A wrong guess ends in a demand.
says_red() {
    local subject
    subject="$(git log -1 --format=%s "$1")" || return 2
    case "$subject" in "Red: "*) return 0;; esac
    return 1
}
# Whether the head of a package carries the note of a full run, or of a
# correction after one, at its tree: 0, 1, or 2 not measured.
head_covers() { note_ok "$1" "abschluss korrektur" 27,18.6 >/dev/null; }

# A commit of a package under a head that covers it (yes or empty): 0 it
# needs nothing more (prints rot for a proven red), 1 it does (prints beweis
# when its red is to be proven), 2 not measured, with the reason. A commit
# that says it is red proves that, under any head. Every other one is covered
# by the head; without one it carries its own note.
in_package() { # <commit> <covered>
    local rc
    says_red "$1"; rc=$?
    [ $rc -ne 2 ] || { unmeasured log; return 2; }
    if [ $rc = 0 ]; then
        red_note_ok "$1"; rc=$?
        [ $rc -ne 1 ] || { only_scripts "$1"; rc=$?; [ $rc -ne 0 ] || { echo hinweis; return 0; }; }
        case $rc in 0) echo rot;; 1) echo beweis;; *) unmeasured "am Vermerk von $(short "$1")";; esac
        return $rc
    fi
    [ -z "$2" ] || return 0
    carries_note "$1"
}

# Whether a commit changes only scripts, nothing the app is built from: its
# red says something of the tools alone.
only_scripts() { # <commit>
    local paths
    paths="$(git diff-tree --no-commit-id --name-only -r --root "$1")" || return 2
    [ -n "$paths" ] && ! echo "$paths" | grep -qvE '^scripts/(lauf(\.sh$|/)|hooks/)'
}

# Every commit of the package has what it needs. Prints those without it,
# oldest first. A red commit of only scripts without its proof is named and
# holds nothing. The second argument takes the head as covered, for the
# question before the run that is to cover it.
package_ok() { # <head> [covered]
    local head="$1" c missing="" proofs="" hints="" covered="${2:-}" list how rc
    git rev-parse -q --verify origin/dev >/dev/null || { echo "origin/dev fehlt hier: das Paket ist nicht gemessen"; return 2; }
    list="$(git rev-list --reverse "$head" --not origin/dev)" || { unmeasured rev-list; return 2; }
    if [ -z "$covered" ]; then
        head_covers "$head"; rc=$?
        [ $rc -ne 2 ] || { unmeasured "am Vermerk von $(short "$head")"; return 2; }
        [ $rc -ne 0 ] || covered=1
    fi
    for c in $list; do
        how="$(in_package "$c" "$covered")"; rc=$?
        [ $rc -ne 2 ] || { echo "$how"; return 2; }
        [ "$how" != hinweis ] || hints="$hints $(short "$c")"
        [ $rc = 0 ] && continue
        if [ "$how" = beweis ]; then proofs="$proofs $(short "$c")"; else missing="$missing $(short "$c")"; fi
    done
    [ -z "$hints" ] || echo "nur ein Hinweis, Skripte ohne Beleg des Rots:$hints"
    [ -z "$missing$proofs" ] && return 0
    [ -z "$missing" ] || echo "ohne Vermerk im Paket:$missing (lauf.sh zwischen faehrt sie nach)"
    [ -z "$proofs" ] || echo "ohne Beleg des Rots im Paket:$proofs (lauf.sh rotbeweis <commit>)"
    return 1
}

# A throwaway worktree at a commit, and a command in it, under the mark of
# zwischen: its return is that of the command. In the background, so the trap
# can end it before it removes the place; exec, so the end reaches the run
# itself and not a shell around it.
in_throwaway() { # <commit> <command...>
    local c="$1" place rc; shift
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
        stop "kein Worktree an $(short "$c")" 2
    fi
    (cd "$place" && exec env LAUF_ZWISCHEN=1 "$@") &
    CHILD=$!
    wait "$CHILD"; rc=$?
    CHILD=""
    remove_throwaway "$place"
    ZWISCHEN_WT=""
    return $rc
}

# The red of the head from what a full run at its tree already said: a red
# case among the suites given proves it, and nothing runs again.
red_from_ground() { # <suite,suite,...>
    local notes tree line hits red
    notes="$(git notes --ref=lauf show HEAD 2>/dev/null)" || return 1
    tree="$(git rev-parse 'HEAD^{tree}')" || return 1
    line="$(echo "$notes" | grep '^lauf art=grundlage ' | grep " baum=$tree " | grep ' gelaufen=27:' | tail -1)"
    hits=""
    for red in $(echo "$line" | sed -n 's/.* rote=//p' | tr ',' ' '); do
        case ",$1," in *",$(echo "${red#*:}" | cut -d/ -f1),"*) hits="${hits:+$hits;}${red#*:}";; esac
    done
    [ -n "$hits" ] || return 1
    note_head "art=rot gebaut=ja gelaufen=$(echo "$line" | sed 's/.* gelaufen=27:\([0-9]*\),.*/\1/') rot=$(echo "$hits" | tr ';' '\n' | sort -u | grep -c .)" "faelle=$hits"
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
# nachlauf goes the way of verteilt, with a selection and a note of its own.
way="$kind"; [ "$kind" != nachlauf ] || way=verteilt
case "$kind" in abschluss|verteilt|nachlauf)
    begin_measuring
    if [ -n "$BEGAN_CLEAN" ]; then
        asked="$kind"
        [ "$kind" = nachlauf ] || one_full_run "$@"
        # What nachlauf takes is a commit, never the words of verteilt.
        [ "$asked" = nachlauf ] || set --
        before_the_push
    fi;;
esac
case "$way" in
auswahl|voll)
    show=""; basis=""
    begin_measuring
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
    if ! packages_first; then
        note_red "$PACKAGE_TESTS"
        stop "Stufe 1 rot (tools/fences, tools/rules): kein Simulator gestartet, kein Vermerk" 1
    fi
    note_kind="$kind"
    echo "$plan" | grep -qx "art: doku" && note_kind=doku
    if [ "$kind" = voll ] || echo "$plan" | grep -qx "voll"; then
        [ "$kind" = auswahl ] && say "eine Bau-Datei ist geaendert: der volle Lauf"
        args=()
    else
        args_of_plan "$plan" "$ROOT"
    fi
    echo "$plan" | grep -v '^datei ' | sed 's/^/lauf: /'
    if echo "$plan" | grep -qx "art: pakete"; then
        # The change stays inside the two packages, which are green: no suite
        # of the app reads them. The note says that no runtime was asked. The
        # commit hooks read two files there, so their testbeds may run.
        # git: without a base both testbeds run.
        benches_after "${basis:-$(git merge-base origin/dev HEAD 2>/dev/null)}"
        note_measured auswahl keine
        exit 0
    fi
    [ "$kind" = voll ] && machine_now
    wait_for_foreign "$SIM_ARBEIT"
    silence "$SIM_ARBEIT"
    # git: without a base both testbeds run.
    if ! measured "${basis:-$(git merge-base origin/dev HEAD 2>/dev/null)}" "$SIM_ARBEIT" "${args[@]+"${args[@]}"}"; then
        note_red "$APP_TESTS"
        stop "rot" 1
    fi
    note_measured "$note_kind" 27
    if echo "$plan" | grep -qx "ui: ja" && [ "$kind" = auswahl ]; then
        say "UI beruehrt: die Journeys laufen"
        # One folder of the run's build state, the same every run: a new
        # temporary one per run stayed behind with its 1.3 GB each.
        MAER_JOURNEY_DD="$BAU_ROOT/journeys" ${LAUF_JOURNEYS:-zsh scripts/journeys.sh} || stop "Journeys rot" 1
    fi
    ;;
texte)
    # The gate of a commit that changes a document, the changelog or a
    # readme (scripts/hooks/pre-commit): the fences that read a document
    # (auswahl.py --texte derives them) run at the staged tree, written to the
    # standing tree. Code in the same commit pulls no suite here; it stays for
    # the selection and the full run. A green run marks the staged tree in the
    # common git directory, where the hook of every worktree finds it. A red
    # run, a run that stops before the tests and a Mac without swift mark
    # nothing: not knowing is no green.
    command -v "$SWIFT" >/dev/null 2>&1 || stop "kein swift ($SWIFT): die Textzaeune laufen hier nicht, kein Vermerk" 4
    space
    staged="$(git write-tree)" || stop "der gestagte Baum ist nicht lesbar" 2
    marks="$(git rev-parse --path-format=absolute --git-common-dir)" || stop "git rev-parse scheiterte: kein Ort fuer den Vermerk" 2
    marks="$marks/lauf/texte"
    standing_tree "$staged"
    began=$SECONDS
    plan="$($AUSWAHL --texte "$STAND")" || stop "die Auswahl des gestagten Baums scheiterte" 2
    args=()
    while IFS= read -r name; do [ -n "$name" ] && args+=(--filter "$name"); done <<< "$(echo "$plan" | sed -n 's/^filter //p')"
    [ ${#args[@]} -gt 0 ] || stop "kein Zaun liest ein Dokument: nicht gemessen, kein Vermerk" 1
    say "die Textzaeune am gestagten Baum ${staged:0:8}"
    later="$(echo "$plan" | sed -n 's/^bleibt //p' | paste -sd ' ' -)"
    [ -z "$later" ] || say "erst in der Auswahl, sie brauchen die App: $later"
    run_package "$STAND" fences "$STAND_ROOT/bau" "$(echo "$plan" | sed -n 's/^faelle //p')" "${args[@]}" || stop "die Textzaeune sind rot: kein Vermerk" 1
    standing_whole || stop "der stehende Baum ist nicht mehr der gestagte: kein Vermerk" 2
    took=$((SECONDS - began))
    [ "$took" -le "$TEXTE_S" ] || say "ZU LANGSAM: die Textzaeune brauchten $took s, erlaubt sind $TEXTE_S s"
    mkdir -p "$(dirname "$marks")"
    line="texte baum=$staged ergebnis=gruen datum=$(date +%Y-%m-%dT%H:%M:%S) faelle=$RAN sekunden=$took"
    echo "$line" >> "$marks" && say "Vermerk: $line"
    ;;
abschluss)
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    lasting_tree
    ran_27=""
    space
    packages_or_stop
    release_keys_witness
    release_symbols
    machine_now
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
            boot_sim "$udid" || boot_again "$udid" "$name"
            reset_app "$udid" "$name"
        else
            say "$name ist neu oder hat eine andere Laufzeit: ganz geloescht"
            $SIMCTL shutdown "$udid" >/dev/null 2>&1
            $SIMCTL erase "$udid" >/dev/null 2>&1 || stop "$name liess sich nicht loeschen" 2
            mkdir -p "${mark%/*}" && echo "$want" > "$mark"
            silence "$udid"
            boot_sim "$udid" || boot_again "$udid" "$name"
        fi
        say "voller Lauf auf $runtime ($name)"
        # The run boots the simulator itself, so it shuts it down again,
        # green or red: the next one would wait for it as foreign.
        SUITE_RUNS=1
        if ! run_tests "$udid"; then
            SUITE_RUNS=""
            still_measured || stop "der Baum hat sich waehrend des Laufs geaendert: kein Vermerk" 1
            # A red that is no case (a secret in a string) blocks nothing.
            if { [ -z "$ran_27" ] || ! note_second_red "$ran_27"; } \
                && { grep -q '✘ Test ' "$KEPT" || ! grep -q 'Test run with' "$KEPT"; }; then block_ground "$KEPT"; fi
            stop "rot auf $runtime: kein gruener Vermerk" 1
        fi
        SUITE_RUNS=""
        ran_27="$RAN"
        $SIMCTL shutdown "$udid" >/dev/null 2>&1
        BOOTED_SIM=""
    done
    benches_marked
    note_measured abschluss 27,18.6
    benches_own_note
    ;;
pruefstand)
    [ $# -eq 0 ] || stop "pruefstand nimmt keine Angaben: $*" 2
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    benches_own_note
    ;;
grundlage)
    # The note of a split run whose script wrote none: from the protocol it
    # printed, what it kept as green and the logs of its red parts, at the
    # commit it measured.
    # The store of the last split run says which tree that was, so it has to
    # be asked before the next one begins.
    # The same for a nachlauf, with the store it wrote and the logs of all its
    # parts: what it had to run is asked again here.
    [ $# -ge 1 ] || stop "grundlage [nachlauf <gemessen>] <protokoll> [Log der roten Teile ...]" 2
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    if [ "$1" = nachlauf ]; then
        [ $# -ge 4 ] || stop "grundlage nachlauf <gemessen> <protokoll> <Log jedes Teils ...>" 2
        AUSWAHL="python3 -I $ROOT_OF_SCRIPT/lauf/auswahl.py"
        after_red
        only="$(mktemp "${TMPDIR:-/tmp}/lauf-suiten.XXXXXX")" || stop "kein Ort fuer die Suiten" 2
        printf '%s\n' "${args[@]#-only-testing:}" > "$only"
        measured_file="$2"; protocol="$3"; shift 3
        note_link_red "$only" "$protocol" "$measured_file" "$@"; rc=$?
        rm -f "$only"
        exit $rc
    fi
    note_split_red "$@" || exit 1
    ;;
nacht)
    # The full run of a night, started by a timer of the user's own session
    # (the simulators need one). It gives way to everything: one line in
    # nacht.log says why it did not run, or how it ended. It sends the notes
    # and nothing else.
    [ $# -eq 0 ] || stop "nacht nimmt keine Angaben: $*" 2
    mkdir -p "$ABLAGE_ROOT"
    night() { echo "$(date +%Y-%m-%dT%H:%M:%S) nacht: $*" | tee -a "$ABLAGE_ROOT/nacht.log"; }
    skip() { night "entfaellt: $*"; exit 0; }
    git fetch -q origin 2>/dev/null || skip "origin nicht erreicht"
    at="$(git rev-parse -q --verify origin/dev)" || skip "origin/dev fehlt hier"
    note_ok "$at" abschluss 27,18.6 >/dev/null; rc=$?
    [ $rc != 0 ] || skip "der Baum von $(short "$at") hat schon einen gruenen vollen Lauf"
    [ $rc != 2 ] || skip "der Vermerk von $(short "$at") ist nicht gemessen"
    # pgrep leaves itself and this run out.
    busy="$(pgrep -lx 'xcodebuild|swift-build|swift-test')"
    [ -n "$busy" ] || busy="$(pgrep -lf '^([^ ]*/)?bash [^ ]*lauf\.sh ')"
    [ -z "$busy" ] || skip "ein anderer Lauf oder Bau geht: $(echo "$busy" | head -1 | cut -c1-120)"
    free="$(free_gb)"
    [ "${free:-0}" -ge "$MIN_GB" ] || skip "frei sind $free GiB, verlangt $MIN_GB"
    place="${LAUF_NACHT_BAUM:-${BAU_ROOT%/*}/nacht}"
    if [ -e "$place" ]; then
        open="$(git -C "$place" status --porcelain 2>/dev/null)" && [ -z "$open" ] \
            && [ "$(git -C "$place" rev-parse --show-toplevel)" = "$(cd "$place" && pwd -P)" ] \
            && git -C "$place" checkout -q --detach "$at" 2>/dev/null || skip "der Arbeitsbaum $place ist nicht sauber oder kein eigener"
    else
        git worktree add -q --detach "$place" "$at" 2>/dev/null || skip "kein Arbeitsbaum an $place"
    fi
    log="$ABLAGE_ROOT/nacht-$(date +%Y%m%d-%H%M%S).log"
    night "beginnt an $(short "$at"), Protokoll $log"
    (cd "$place" && exec bash scripts/lauf.sh verteilt --voll "der Lauf der Nacht") > "$log" 2>&1 &
    CHILD=$!
    wait "$CHILD"; rc=$?
    CHILD=""
    if note_ok "$at" abschluss 27,18.6 >/dev/null; then night "gruen an $(short "$at")"
    elif found="$(full_red "$at")" && [[ "$found" == "$at $at "* ]]; then night "ROT an $(short "$at"): ${found#* * }"
    else night "ohne Vermerk an $(short "$at"), Ende $rc: $(grep '^lauf: ' "$log" | tail -1)"; exit $rc; fi
    exit $rc
    ;;
verteilt)
    # The final run in minutes: one build, then one runtime after the other,
    # each split over simulators of its own (scripts/lauf/verteilt.py). It asks
    # what abschluss asks and writes the same note, only when every part is
    # green and ran the cases it was given.
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    lasting_tree
    note_kind=abschluss; only=""; measured_file="$BAU_ROOT/gemessen.json"
    if [ "$kind" = nachlauf ]; then
        # The selection beside this script, also when it measures another
        # tree. What it measures begins anew each time, in a file of its own:
        # that of the full run stays the proof of its ground.
        AUSWAHL="python3 -I $ROOT_OF_SCRIPT/lauf/auswahl.py"
        after_red "$@"
        note_kind=korrektur; measured_file="$BAU_ROOT/gemessen-nachlauf.json"
        rm -f "$measured_file"
    fi
    silent_there
    space
    packages_or_stop
    release_keys_witness
    release_symbols
    machine_now
    ids_27=""; ids_18=""
    for name in $SIMS_27; do udid="$(sim_id "$name")" || stop "kein Simulator $name" 2; ids_27="$ids_27 $udid"; done
    for name in $SIMS_18; do udid="$(sim_id "$name")" || stop "kein Simulator $name" 2; ids_18="$ids_18 $udid"; done
    wait_for_foreign "$ids_27 $ids_18"
    mkdir -p "$ABLAGE_ROOT" "$BAU_ROOT/verteilt"
    STORE="$(mktemp -d "$ABLAGE_ROOT/lauf.XXXXXX")"
    nice -n 10 env -u MAER_SERVER_ACCESS_FILE -u TEST_RUNNER_MAER_SERVER_ACCESS \
        $XB build-for-testing -scheme MaerTests -destination 'generic/platform=iOS Simulator' ARCHS=arm64 \
        -derivedDataPath "$BAU_ROOT/verteilt" > "$STORE/bau.log" 2>&1 &
    CHILD=$!
    # One after the other, while the build runs: several boots at once drove
    # the load to a thousand and every part waited minutes for its start.
    # One that does not start beside the build waits for its end.
    late=""
    for udid in $ids_27 $ids_18; do
        silence "$udid"
        if boot_sim "$udid"; then reset_app "$udid" "$udid"
        else say "$udid startete neben dem Bau nicht und wartet auf sein Ende"; late="$late $udid"; fi
    done
    wait "$CHILD"; rc=$?; CHILD=""
    [ $rc = 0 ] || { grep 'error:' "$STORE/bau.log" | sort -u | head -10; stop "der Bau ist rot: kein Vermerk" 1; }
    secret_in_string "$STORE/bau.log" "$BAU_ROOT/verteilt" || stop "ein Geheimnis in einer Zeichenkette der App: kein Vermerk" 1
    for udid in $late; do
        boot_again "$udid" "$udid"
        reset_app "$udid" "$udid"
    done
    say "gebaut und $(echo $BOOTED_SIM | wc -w | tr -d ' ') Simulatoren bereit nach $SECONDS s"
    still_measured || stop "der Baum hat sich waehrend des Baus geaendert: kein Vermerk" 1
    if [ "$kind" = nachlauf ]; then only="$STORE/suiten.txt"; printf '%s\n' "${args[@]#-only-testing:}" > "$only"; else SUITE_RUNS=1; fi
    LAUF_SUITEN="$only" python3 -I "$ROOT_OF_SCRIPT/lauf/verteilt.py" "$BAU_ROOT/verteilt/Build/Products" "$STORE" "$BAU_ROOT/dauern.json" \
        "$measured_file" "$MEASURED_TREE" \
        "27=$(echo $ids_27 | tr ' ' ',')" "18.6=$(echo $ids_18 | tr ' ' ',')" > "$STORE/teile.txt" &
    CHILD=$!
    wait "$CHILD"; rc=$?; CHILD=""; SUITE_RUNS=""
    cat "$STORE/teile.txt"
    # Suites read the sources of the tree while they run, so what was kept as
    # green for this tree is worth nothing when it changed under them.
    if ! still_measured; then
        rm -f "$measured_file"
        stop "der Baum hat sich waehrend des Laufs geaendert: kein Vermerk" 1
    fi
    for log in "$STORE"/27-*.log "$STORE"/18.6-*.log; do
        [ -f "$log" ] || continue
        grep -E '✘ (Test|Suite) |Fatal error|unexpected exit|crashed' "$log" | head -20
        [ $rc = 0 ] || cp "$log" "$ABLAGE_ROOT/rot-$(date +%Y%m%d-%H%M%S)-$(basename "$log")"
    done
    if [ "$kind" = nachlauf ]; then
        if [ $rc = 0 ]; then
            missing="$(red_cases_ran "$STORE"/27-*.log "$STORE"/18.6-*.log)" || stop "$missing: kein Vermerk" 1
        elif [ $rc != 1 ] || ! note_link_red "$only" "$STORE/teile.txt" "$measured_file" "$STORE"/27-*.log "$STORE"/18.6-*.log; then
            note_new_red
        fi
    elif [ $rc = 3 ] || { [ $rc != 0 ] && ! note_split_red "$STORE/teile.txt" "$STORE"/27-*.log "$STORE"/18.6-*.log; }; then
        block_ground "$STORE"/27-*.log "$STORE"/18.6-*.log
    fi
    [ $rc = 3 ] && stop "ein Teil oder eine verlangte Suite ist nicht gemessen: kein gruener Vermerk" 3
    if [ $rc != 0 ]; then
        stop "rot: kein gruener Vermerk" 1
    fi
    teile="$(grep -c 'Teil .*: gruen' "$STORE/teile.txt")"
    RED_BEFORE="$(sed -n 's/^verteilt: Laufzeit [0-9.]*: MaerTests\/\(.*\) war an diesem Baum schon rot$/\1/p' "$STORE/teile.txt" | sort -u | paste -sd ',' -)"
    faelle="$(sed -n 's/.*Laufzeit 27: \([0-9]*\) von.*/\1/p' "$STORE/teile.txt")"
    for udid in $BOOTED_SIM; do $SIMCTL shutdown "$udid" >/dev/null 2>&1; done
    BOOTED_SIM=""
    say "alle Teile gruen nach $SECONDS s"
    benches_marked
    note_measured "$note_kind" 27,18.6
    say "$teile Teile, $faelle Faelle je Laufzeit, $SECONDS s"
    benches_own_note
    ;;
nachtrag)
    # After a green run only documents, pictures or the version stamp changed:
    # the run stays valid. The fences and rules are asked at this tree, no
    # simulator starts, and the note is that of a correction which names the
    # run it stands on. Anything else demands nachlauf or the full run.
    [ $# -eq 0 ] || stop "nachtrag nimmt keine Angaben: $*" 2
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    lasting_tree
    found="$(full_red)"; rc=$?
    [ $rc -ne 2 ] || stop "die Vermerke liessen sich nicht lesen: nicht gemessen" 2
    [ $rc = 0 ] || stop "kein voller Lauf als Grundlage, der auf 27 und 18.6 zu Ende lief: voller Lauf verlangt" 1
    SINCE="${found%% *}"; found="${found#* }"
    FULL_RUN="${found%% *}"; found="${found#* }"
    [ -z "$found" ] || stop "der Lauf an $(short "$SINCE") hat rote Faelle oder ist gesperrt ($found): nachlauf oder voller Lauf verlangt" 1
    why="$(note_ok "$SINCE" "abschluss korrektur" 27,18.6)" || stop "der Lauf an $(short "$SINCE") traegt nicht: $why" 1
    code="$(beyond_texts "$SINCE" HEAD)" || stop "$code: nicht gemessen" 2
    [ -z "$code" ] || stop "mehr als Dokumente, Bilder und Stempel geaendert seit $(short "$SINCE"), nachlauf verlangt: $(echo "$code" | head -5 | paste -sd ' ' -)" 1
    RED_CASES=""; CHOSEN=nachtrag
    space
    packages_or_stop
    note_measured korrektur 27,18.6
    ;;
push)
    target="${1:-}"; shift || true
    take_notes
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
            why="$(note_ok "$sha" "abschluss korrektur" "27,18.6")" || stop "push zweig verlangt den Vermerk eines vollen Laufs auf 27 und 18.6 am Kopf: $why"
            why="$(r8_order "$branch" "$sha")" || stop "R8: $why"
            why="$(package_ok "$sha")" || stop "push zweig: $why"
            [ -z "$why" ] || say "$why"
            remote="refs/heads/$branch";;
        dev)
            why="$(note_ok "$sha" "abschluss korrektur" "27,18.6")" || stop "push dev verlangt den Vermerk am Commit: $why"
            git merge-base --is-ancestor origin/dev "$sha" || stop "push dev ist kein Vorspulen von origin/dev"
            why="$(r8_order "$branch" "$sha")" || stop "R8: $why"
            why="$(package_ok "$sha")" || stop "push dev: $why"
            [ -z "$why" ] || say "$why"
            benches_of_push "$sha"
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
    # Runs what a commit of the package still needs, as the push asks it
    # (in_package): the proof of a commit that says it is red, and under a
    # head without the note of a full run the selection of every other one
    # without a note, on the base of its first parent. Each in a throwaway
    # worktree, its note at that commit. Stops at the first red selection and
    # at a red without proof, named. The push only checks; this measures.
    [ $# -eq 0 ] || stop "zwischen nimmt keine Angaben: $*" 2
    clean_tree || stop "der Baum ist nicht sauber"
    fetch_or_say
    git rev-parse -q --verify origin/dev >/dev/null || stop "origin/dev fehlt hier"
    list="$(git rev-list --reverse HEAD --not origin/dev)" || stop "zwischen: $(unmeasured rev-list)" 2
    head_covers HEAD; rc=$?
    [ $rc -ne 2 ] || stop "zwischen: $(unmeasured "am Vermerk des Kopfs")" 2
    covered=""; [ $rc -ne 0 ] || covered=1
    for c in $list; do
        name="$(short "$c")"
        how="$(in_package "$c" "$covered")"; rc=$?
        [ $rc -ne 2 ] || stop "zwischen: $how" 2
        if [ $rc = 0 ]; then
            [ "$how" = rot ] && say "$name traegt sein Rot: bleibt"
            [ "$how" = hinweis ] && say "$name aendert nur Skripte: bleibt ohne Beleg des Rots"
            continue
        fi
        if [ "$how" = beweis ]; then
            say "Beleg des Rots an $name"
            in_throwaway "$c" bash "$ROOT_OF_SCRIPT/lauf.sh" rotbeweis || stop "zwischen: kein Beleg des Rots an $name" 1
            continue
        fi
        say "Auswahl an $name"
        in_throwaway "$c" bash scripts/lauf.sh auswahl --basis "$c^1" || stop "zwischen: rot an $name, kein Vermerk" 1
    done
    say "jeder Commit des Pakets traegt seinen Vermerk"
    end_standing
    ;;
rotbeweis)
    # The proof of a commit of tests that it is red: only the suites whose
    # files it changes itself run, on one simulator of 27 (its fences and
    # rules in their packages, its testbeds as they are), and its red cases are
    # noted as the selection notes them. Nothing runs when a note proves the
    # red already. Without a red in its own suites it ends with 1.
    if [ $# -gt 0 ]; then
        c="$(git rev-parse --verify -q "$1^{commit}")" || stop "kein Commit: $1" 2
        in_throwaway "$c" bash "$ROOT_OF_SCRIPT/lauf.sh" rotbeweis; rc=$?
        end_standing
        exit $rc
    fi
    begin_measuring
    [ -n "$BEGAN_CLEAN" ] || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
    if red_note_ok HEAD; then say "das Rot ist schon belegt"; exit 0; fi
    # The selection beside this script: the commit may hold an older one.
    AUSWAHL="python3 -I $ROOT_OF_SCRIPT/lauf/auswahl.py"
    own="$(git diff-tree --no-commit-id --name-only -r --root --diff-filter=d HEAD -- MaerTests)" || stop "git diff-tree scheiterte: die eigenen Suiten sind nicht gemessen" 2
    plan="$(echo "$own" | sed -n 's|.*/\([^/]*\)\.swift$|datei \1|p')"
    args=()
    if [ -n "$plan" ]; then
        args_of_plan "$plan" "$ROOT"
        if red_from_ground "$(printf '%s\n' "${args[@]}" | sed 's|^-only-testing:MaerTests/||' | paste -sd ',' -)"; then exit 0; fi
    fi
    space
    if [ ${#args[@]} -gt 0 ]; then
        wait_for_foreign "$SIM_ARBEIT"
        silence "$SIM_ARBEIT"
        run_tests "$SIM_ARBEIT" "${args[@]}" || note_red "$APP_TESTS"
    fi
    if ! red_note_ok HEAD && head_touches "$PACKAGE_TESTS" && ! packages_first; then note_red "$PACKAGE_TESTS"; fi
    # benches_after ends the run at a red, so it stands in a shell of its own.
    if only_benches; then (benches_after "HEAD^"); fi
    red_note_ok HEAD || stop "kein Rot in den eigenen Suiten: kein Beleg" 1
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
    # The named suites are asked again, not the tree: the packages run only
    # when they are not marked green for this very content.
    if packages_marked "$(content_now)"; then
        say "Stufe 1 ist fuer diesen Baum schon gruen"
    else
        packages_or_stop
    fi
    machine_now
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
    # note, with its reason. vermerk <commit> <kinds> [runtimes], or
    # vermerk <commit> dokumente for the note of the documents.
    [ -n "${1:-}" ] && [ -n "${2:-}" ] || stop "vermerk <commit> <arten> [laufzeiten]" 2
    commit="$(git rev-parse --verify -q "$1^{commit}")" || answer 1 "kein Commit: $1" vermerk "$@"
    why="$(note_ok "$commit" "$2" "${3:-}")"; answer $? "$why" vermerk "$@"
    ;;
dokumente)
    what="${1:-}"; shift || true
    case "$what" in
    bogen)
        at=HEAD; old=""
        while [ $# -gt 0 ]; do
            case "$1" in
                --nach) old="${2:-}"; [ -f "$old" ] || stop "kein Bogen: $old" 2; shift;;
                *) at="$1";;
            esac
            shift
        done
        commit="$(git rev-parse --verify -q "$at^{commit}")" || stop "kein Commit: $at" 2
        listed="$(documents_at "$commit")" || stop "$listed"
        since="$(documents_since "$commit")" || stop "$since" 2
        echo "# Bogen der Dokumente am Commit $commit"
        echo "# Je Zeile: Urteil (stimmt, berichtigt; offen ist keines), Fassung, Art, Datei."
        echo "# gelesen: der Commit, bis zu dem der Code gelesen ist."
        if [ "$since" = anfang ]; then
            echo "# Seit: anfang, es gibt noch keine geprueften Dokumente. Alles ist zu lesen."
        else
            code="$(code_between "$since" "$commit" "$listed")" || stop "$code" 2
            changed="$(git diff --no-renames --name-only "$since" "$commit")" || stop "$(unmeasured diff)" 2
            changed="$(echo "$changed" | grep -Fxf <(echo "$listed" | cut -d' ' -f3-))"
            # git: the words of the sheet, no call.
            echo "# Seit: $since, der bei der letzten Pruefung gelesene Commit. Zu lesen: git diff $(short "$since") $(short "$commit")"
            echo "# Code seither: $(echo "$code" | grep -c .) Dateien. Dokumente geaendert: $(echo "${changed:-keines}" | paste -sd ' ' -)"
        fi
        read=""; [ -z "$old" ] || read="$(sed -n 's/^gelesen //p' "$old")"
        echo "gelesen ${read:-offen}"
        awk 'FILENAME == ARGV[1] { if ($1 == "stimmt" || $1 == "berichtigt") { line = $0; sub(/^[^ ]+ /, "", line); said[line] = $1 }; next }
            { print ($0 in said ? said[$0] : "offen"), $0 }' "${old:-/dev/null}" <(echo "$listed")
        ;;
    vermerk)
        sheet="${1:-}"; at="${2:-HEAD}"
        [ -f "$sheet" ] || stop "dokumente vermerk <bogen> [commit]" 2
        clean_tree || stop "der Baum ist nicht sauber: $(echo "$OPEN_TREE" | head -5 | tr '\n' ' ')"
        commit="$(git rev-parse --verify -q "$at^{commit}")" || stop "kein Commit: $at" 2
        lines="$(grep -vE '^[[:space:]]*(#|$)' "$sheet")"
        read="$(echo "$lines" | sed -n 's/^gelesen //p')"
        [ "$(echo "$read" | grep -c .)" = 1 ] && [ "$read" != offen ] || stop "der Bogen nennt nicht, bis zu welchem Commit der Code gelesen ist (Zeile gelesen)"
        read="$(git rev-parse --verify -q "$read^{commit}")" || stop "der Bogen nennt keinen Commit, bis zu dem der Code gelesen ist"
        lines="$(echo "$lines" | grep -v '^gelesen ')"
        open="$(echo "$lines" | sed -nE 's/^offen [0-9a-f]+ [a-z]+ //p' | paste -sd ',' - | sed 's/,/, /g')"
        [ -z "$open" ] || stop "ohne Urteil: $open"
        odd="$(echo "$lines" | grep -vE '^(stimmt|berichtigt) [0-9a-f]{40} [a-z]+ .' | head -1)"
        [ -z "$odd" ] || stop "Zeile des Bogens nicht lesbar: $odd"
        since="$(documents_since "$commit")" || stop "$since" 2
        tree="$(git rev-parse "$commit^{tree}")" || stop "git rev-parse scheiterte: kein Vermerk ohne den Baum des Commits" 2
        text="dokumente gelesen=$read seit=$since baum=$tree datum=$(date +%Y-%m-%dT%H:%M:%S)
$(echo "$lines" | sed -E 's/^([a-z]+ [0-9a-f]+) [a-z]+ /\1 /')"
        why="$(documents_judged "$commit" "$text")" || stop "kein Vermerk der Dokumente: $why"
        # A second check of the same commit takes the place of the first,
        # which stays in the history of the notes.
        git notes --ref=dokumente add -f -F - "$commit" <<< "$text" 2>/dev/null || stop "git notes scheiterte: kein Vermerk" 2
        say "Vermerk der Dokumente an $(short "$commit"): $(echo "$lines" | wc -l | tr -d ' ') Dateien, $(echo "$lines" | grep -c '^berichtigt ') berichtigt, Code gelesen bis $(short "$read"), seit $(short "$since")"
        ;;
    senden)
        LAUF_PUSH=1 git push -q origin "$DOC_NOTES:$DOC_NOTES" || stop "der Vermerk der Dokumente ging nicht zum Server"
        say "der Vermerk der Dokumente ist am Server"
        ;;
    *) stop "dokumente bogen [Commit] [--nach Bogen] | vermerk <Bogen> [Commit] | senden" 2;;
    esac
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
        why="$(note_ok "$commit" "abschluss korrektur" 27,18.6)" || stop "release verlangt den Vermerk des vollen Laufs auf 27 und 18.6: $why"
        # git: a server without these notes leaves the ones here to be judged.
        git fetch -q origin "$DOC_NOTES:$DOC_NOTES" 2>/dev/null
        why="$(note_ok "$commit" dokumente)" || stop "release verlangt den Vermerk der Dokumente: $why"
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
    stop "lauf.sh auswahl | voll | abschluss | verteilt | nachlauf [Commit] | pruefstand | nachtrag | grundlage <Protokoll> [Log ...] | nacht | texte | zwischen | rotbeweis [Commit] | push <zweig|dev|nachzug|doku> | wiederhole <Suite> [Anzahl] | release <tag> <build> | dokumente <bogen|vermerk|senden> | aufraeumen [Zweig ...]" 2;;
esac
