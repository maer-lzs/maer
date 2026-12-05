#!/bin/zsh
# Runs the UI journeys on a simulator template of their own, headless and in
# parallel, and writes a summary (green/red per journey with its duration).
#
# The template "Maer-Journeys" is never signed into an Apple ID and is erased
# before every run; the DEBUG build keeps the shared cloud store in memory on
# a simulator anyway (CloudKeyValue). Simulator.app is quit first so the
# clones boot headless.
#
# Usage: scripts/journeys.sh [--only <TestClass[/testName]> ...]
# Environment:
#   MAER_JOURNEY_WORKERS   parallel clones (default 1; see below)
#   MAER_JOURNEY_DEVICE    device type name (default "iPhone 17")
#   MAER_JOURNEY_DD        derived data directory (default a temp dir)
#   MAER_JOURNEY_RUNTIME   simulator runtime identifier (default the newest iOS)
#   MAER_JOURNEY_TARGET    deployment target for this build only, e.g. 18.0
#                          (default the project's own)
#   MAER_BERICHTE_DIR      a checkout of implementer-reports; when set, the summary
#                          is committed and pushed there
#   MAER_JOURNEY_SERVERS   1 runs the journeys against the test instances
#                          (ServerJourneys) instead of the fixed test data;
#                          without it they are left out
#   MAER_SERVER_ACCESS_FILE  for a server run: lines `<name>.url=`, `<name>.user=`,
#                          `<name>.pass=` or `<name>.token=`; copied for the run
#                          into a file only this user reads, removed after it.
#                          Its values never reach an argument or the log.
#   MAER_JOURNEY_ON_REQUEST  1 runs the journeys on request (OnRequestJourneys)
#                          alone, on the erased template; without it they
#                          are left out, the small suite holds at most ten ways
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
STARTED=$(date +%s)
STAMP=$(date +%Y-%m-%d-%H%M)
# ONE clone by default. Measured on 07.09.2026: with two clones 24 of 64
# journeys were red; run serially, 11 of those 24 turned green with no
# change to the app. Two clones on one machine starve each other and the
# waits in the witnesses run out, so the run measures the machine instead
# of the app. The time is the price; a red field that is only red under
# load costs more.
WORKERS=${MAER_JOURNEY_WORKERS:-1}
DEVICE=${MAER_JOURNEY_DEVICE:-"iPhone 17"}
DD=${MAER_JOURNEY_DD:-$(mktemp -d -t maer-journeys)}
LOG="$DD/journeys-$STAMP.log"
mkdir -p "$DD"

only=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --only) shift; only+=("-only-testing:MaerUITests/$1");;
        *) echo "unknown argument: $1" >&2; exit 2;;
    esac
    shift
done
[[ ${#only[@]} -eq 0 ]] && only=("-only-testing:MaerUITests")

# Against the test instances, or on the fixed test data. A server that does
# not answer is its own outcome: the journey skips and names it, the run is
# not red for the code. Reached means any HTTP answer at the address.
skip=(-skip-testing:MaerUITests/ServerJourneys -skip-testing:MaerUITests/OnRequestJourneys)
if [[ "${MAER_JOURNEY_ON_REQUEST:-0}" == 1 ]]; then
    only=("-only-testing:MaerUITests/OnRequestJourneys")
    skip=()
    echo "journeys on request"
fi
REACH=""
if [[ "${MAER_JOURNEY_SERVERS:-0}" == 1 ]]; then
    [[ -r "${MAER_SERVER_ACCESS_FILE:-}" ]] || { echo "server run without a readable MAER_SERVER_ACCESS_FILE" >&2; exit 2; }
    ACCESS="$DD/server-access"
    (umask 077; cp "$MAER_SERVER_ACCESS_FILE" "$ACCESS") || exit 2
    trap 'rm -f "$ACCESS"' EXIT
    reach=()
    while IFS= read -r line; do
        [[ "$line" == *.url=* ]] || continue
        name=${line%%.url=*}
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "${line#*.url=}")
        [[ "$code" != 000 ]] && reach+=("$name=ok") || reach+=("$name=down")
    done < "$ACCESS"
    REACH=${(j:,:)reach}
    export TEST_RUNNER_MAER_SERVER_ACCESS="$ACCESS" TEST_RUNNER_MAER_SERVER_REACH="$REACH"
    [[ "${only[*]}" == "-only-testing:MaerUITests" ]] && only=("-only-testing:MaerUITests/ServerJourneys")
    skip=()
    echo "server run: $REACH"
fi

# 0. The reader of the summary checks itself first: a reader that counts
# nothing makes a whole run measure nothing (it did, from 07.09.2026 on).
python3 scripts/journeys-summary.py --selbstprobe >/dev/null \
    || { echo "summary reader broken, see scripts/journeys-summary.py"; exit 1; }

# 1. Simulator.app closed: CoreSimulator boots the clones headless.
osascript -e 'tell application "Simulator" to quit' >/dev/null 2>&1 || true

# 2. The template: created once, erased every run, never signed in. One
# template PER RUNTIME, named after it: a template shared by two runtimes
# changes its iOS version whenever it is recreated, and a journey then turns
# red on unchanged code (measured 25.09.2026, 26.5 green, 27.0 red).
runtime=${MAER_JOURNEY_RUNTIME:-$(xcrun simctl list runtimes available -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x["platform"]=="iOS"]; print(sorted(r, key=lambda x: [int(p) for p in x["version"].split(".")])[-1]["identifier"])')}
[[ -n "$runtime" ]] || { echo "no iOS simulator runtime found" >&2; exit 2; }
TEMPLATE="Maer-Journeys-${runtime##*.}"
udid=$(xcrun simctl list devices -j | python3 -c "import json,sys; d=json.load(sys.stdin)['devices']; print(next((x['udid'] for l in d.values() for x in l if x['name']=='$TEMPLATE'), ''))")
if [[ -z "$udid" ]]; then
    # A runtime without the device type (iOS 27.1 has no "iPhone 17") answers
    # with an error text, and the run went on with that text as the device.
    udid=$(xcrun simctl create "$TEMPLATE" "$DEVICE" "$runtime") \
        || { echo "no template: $DEVICE does not exist on $runtime, set MAER_JOURNEY_DEVICE or MAER_JOURNEY_RUNTIME" >&2; exit 2; }
    echo "template created: $TEMPLATE ($udid)"
fi
# Sound and microphone of the template on a silent device, so a run does not
# break the Mac's sound: a running simulator disturbs coreaudiod.
# The erase removes the choice, so it is written after every erase, before
# the boot. MAER_JOURNEY_AUDIO_UID names another device; without BlackHole
# installed and without the variable the template keeps the Mac's devices.
audio_uid=${MAER_JOURNEY_AUDIO_UID:-}
[[ -z "$audio_uid" && -d /Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver ]] && audio_uid=BlackHole2ch_UID
fresh_template() {
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl erase "$udid"
    if [[ -n "$audio_uid" ]]; then
        audio_dir="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/var/run"
        audio_plist="$audio_dir/com.apple.coresimulator.audio.plist"
        mkdir -p "$audio_dir" && { [[ -f "$audio_plist" ]] || plutil -create xml1 "$audio_plist"; } \
            && plutil -replace sim_output_device_uid -string "$audio_uid" "$audio_plist" \
            && plutil -replace sim_input_device_uid -string "$audio_uid" "$audio_plist" \
            && plutil -replace useHostDefaultOutputDevice -bool NO "$audio_plist" \
            && plutil -replace useHostDefaultInputDevice -bool NO "$audio_plist" \
            || { echo "audio device of the template not set" >&2; exit 2; }
    fi
}
fresh_template

# 3. Build once, then run. A lower target applies to this build only; the
# project keeps its own.
target=()
build_destination="platform=iOS Simulator,id=$udid"
# With a lower target the build goes against the GENERIC simulator: given
# the device, xcodebuild checks the PROJECT's target (26.5) against the
# device's OS before the override applies and refuses an 18.6 device
# (measured 29.09.2026, "doesn't match Maer.app's iOS Simulator 26.5
# deployment target"). The run below then takes the built products by
# their xctestrun, which carries the lowered target.
if [[ -n "${MAER_JOURNEY_TARGET:-}" ]]; then
    target=("IPHONEOS_DEPLOYMENT_TARGET=$MAER_JOURNEY_TARGET")
    build_destination="generic/platform=iOS Simulator"
fi
xcodebuild build-for-testing -project Maer.xcodeproj -scheme Maer \
    -destination "$build_destination" -derivedDataPath "$DD" "${target[@]}" > "$DD/build-$STAMP.log" 2>&1 \
    || { echo "build failed, see $DD/build-$STAMP.log"; exit 1; }
RESULT="$DD/journeys-$STAMP.xcresult"
# ONE worker means NO clone: enabling parallel testing creates a cloned
# simulator even for a single worker, and cloning one costs more than it
# can save when nothing runs beside it. It does NOT heal the two radio
# journeys that only fail in a sequence; measured 07.09.2026, their run
# times were identical to the tenth of a second with the clone and
# without it (194.4/194.6 and 210.3/210.4 s). That cause is still open.
parallel=(-parallel-testing-enabled YES -parallel-testing-worker-count "$WORKERS")
[[ "$WORKERS" -le 1 ]] && parallel=(-parallel-testing-enabled NO)
built=(-project Maer.xcodeproj -scheme Maer -derivedDataPath "$DD")
if [[ -n "${MAER_JOURNEY_TARGET:-}" ]]; then
    built=(-xctestrun "$(ls "$DD"/Build/Products/Maer_*.xctestrun | head -1)")
fi
# No simulator diagnostics after the run: the option ends the run seconds
# after the closing line; without it xcodebuild collects them after the last
# journey for up to 600 s.
# A server journey signs in, and each needs an app that never did: a server
# run takes them one at a time, each on the freshly erased template, into
# the one log (measured 10.11. and 11.11.2026: the second of two server
# journeys in one run failed at its own precondition, the map of sources).
runs=("${only[@]}")
if [[ "${MAER_JOURNEY_SERVERS:-0}" == 1 && "${only[*]}" == "-only-testing:MaerUITests/ServerJourneys" ]]; then
    runs=()
    for name in $(grep -oE 'func (test[A-Za-z0-9_]+)\(' MaerUITests/ServerJourneys.swift | sed -E 's/func (test[A-Za-z0-9_]+)\(/\1/'); do
        runs+=("-only-testing:MaerUITests/ServerJourneys/$name")
    done
    [[ ${#runs[@]} -gt 0 ]] || { echo "no server journey found in MaerUITests/ServerJourneys.swift" >&2; exit 2; }
fi
: > "$LOG"
# `status` is READ-ONLY in zsh (it mirrors $?), so assigning to it aborted
# the script right here and no summary was ever written.
rc=0
# The result bundles this run wrote, each named in the summary.
bundles=()
if [[ "${runs[*]}" != "${only[*]}" ]]; then
    n=0
    for one in "${runs[@]}"; do
        n=$((n + 1))
        [[ $n -gt 1 ]] && fresh_template
        # The summary reader counts each run by this line.
        echo "=== journeys run $n ===" >> "$LOG"
        bundle="${RESULT%.xcresult}-$n.xcresult"
        xcodebuild test-without-building "${built[@]}" \
            -destination "platform=iOS Simulator,id=$udid" \
            "${parallel[@]}" -collect-test-diagnostics never \
            -resultBundlePath "$bundle" "$one" >> "$LOG" 2>&1 || rc=65
        # Named only once it exists: a run that stopped before writing it
        # leaves no bundle for the summary to point at.
        [[ -e "$bundle" ]] && bundles+=("$bundle")
    done
else
    xcodebuild test-without-building "${built[@]}" \
        -destination "platform=iOS Simulator,id=$udid" \
        "${parallel[@]}" -collect-test-diagnostics never \
        -resultBundlePath "$RESULT" "${only[@]}" "${skip[@]}" > "$LOG" 2>&1
    rc=$?
    [[ -e "$RESULT" ]] && bundles=("$RESULT")
fi
xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
ELAPSED=$(( $(date +%s) - STARTED ))

# 4. Summary: one line per journey, red first. A table that does not
# account for every executed journey turns the run red (exit 3 of the reader).
SUMMARY="$DD/journeys-$STAMP.md"
TABLE=$(python3 scripts/journeys-summary.py "$LOG")
[[ $? -ne 0 && $rc -eq 0 ]] && rc=3
{
    echo "# Journeys $STAMP: $( [[ $rc -eq 0 ]] && echo grün || echo rot ), $ELAPSED s gesamt, $WORKERS Klone, $DEVICE, ${runtime##*.}"
    echo
    [[ -n "$REACH" ]] && { echo "Gegen die Testinstanzen: $REACH"; echo; }
    echo "| Journey | Ergebnis | Dauer |"
    echo "|---|---|---|"
    echo "$TABLE"
    echo
    echo "Log: $LOG · Ergebnis: ${(j: · :)bundles}"
} > "$SUMMARY"
cat "$SUMMARY"

# 5. Into the reports repository, when one is given.
if [[ -n "${MAER_BERICHTE_DIR:-}" && -d "$MAER_BERICHTE_DIR/.git" ]]; then
    cp "$SUMMARY" "$MAER_BERICHTE_DIR/$STAMP-journeys.md"
    (cd "$MAER_BERICHTE_DIR" && git add "$STAMP-journeys.md" && git commit -q -m "Journeys $STAMP" && git push -q) \
        || echo "report not pushed (see $SUMMARY)"
elif [[ -n "${MAER_BERICHTE_DIR:-}" ]]; then
    echo "report not pushed: $MAER_BERICHTE_DIR is no git checkout (see $SUMMARY)"
fi
exit $rc
