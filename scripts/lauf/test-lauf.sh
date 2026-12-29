#!/bin/bash
# test-lauf.sh: the witnesses of the run script (scripts/lauf.sh), its
# selection (scripts/lauf/auswahl.py) and the pre-push hook. Builds a
# throwaway repository with a bare origin and a second remote, replaces
# xcodebuild, swift and simctl by stubs through the environment, and asks the script
# about each case. No simulator runs. One case, the history of this week,
# reads the real repository. Prints one line per case and exits non-zero when
# any case goes the wrong way.
set -u
# The archives, the silent device and the marks of the simulators are
# property lists; without plutil this copy cannot ask those cases. Skipped
# with the reason, not counted as failures.
command -v plutil >/dev/null || { echo "skipped: no plutil in this copy, the witnesses read and write property lists"; exit 0; }
LAUF="${BETT_ORT:-$(cd "$(dirname "$0")" && pwd)}"
# The cases stand in parts, each below a line `#=== Teil <n>`, up to the next
# such line. Without BETT_TEIL every part runs at the same time in a process
# and a throwaway repository of its own, from a copy of this file in which
# the lines of the other parts are empty, so a line keeps its number; the
# head and every function at the left margin stay. The simulators of a part
# have names of their own, since the lowering looks at the processes of the
# whole Mac. `#=== Teil alle` belongs to each. With BETT_TEIL=<n> one runs.
if [ -z "${BETT_KIND:-}" ]; then
    place="$(mktemp -d "${TMPDIR:-/tmp}/lauf-teile.XXXXXX")" || exit 2
    children=""
    # The parts end first, each removes its own repository.
    trap 'for c in $children; do kill -TERM "$c" 2>/dev/null; done; wait; rm -rf "$place"' EXIT
    trap 'exit 130' INT TERM
    numbers="${BETT_TEIL:-$(sed -n 's/^#=== Teil \([0-9 ]*\)$/\1/p' "$0" | tr ' ' '\n' | grep . | sort -un)}"
    for n in $numbers; do
        two="$(printf '%02d' "$n")"
        awk -v part="$n" '
            /^#=== Teil / { keep = ($0 ~ / alle$/); for (i = 3; i <= NF; i++) if ($i == part) keep = 1; seen = 1; print; next }
            !seen || keep { print; next }
            inside { print; if (/^\}/) inside = 0; next }
            /^[a-z_0-9]+\(\) ?\{/ { print; if (!/\}[ \t]*(#.*)?$/) inside = 1; next }
            { print "" }' "$0" \
            | sed "s/AAAA2700/AAAA27$two/g; s/BBBB1860/BBBB18$two/g; s/C1F0240C/C1F024$two/g" > "$place/$n.sh"
        BETT_KIND="$n" BETT_ORT="$LAUF" BETT_ZEIT="$place/$n.s" bash "$place/$n.sh" > "$place/$n.log" 2>&1 &
        children="$children $!"
    done
    for c in $children; do wait "$c"; done
    children=""; failures=0; spent=""
    for n in $numbers; do
        red="$(tail -1 "$place/$n.log" | sed -n 's/^failures: \([0-9][0-9]*\)$/\1/p')"
        [ -n "$red" ] && sed '$d' "$place/$n.log" || { cat "$place/$n.log"; echo "FAIL part $n ended without its last line"; red=1; }
        failures=$((failures + red)); spent="$spent $n:$(cat "$place/$n.s" 2>/dev/null)"
    done
    echo "seconds of each part:$spent"
    echo "failures: $failures"
    [ "$failures" -eq 0 ]
    exit
fi
REAL="$(cd "$LAUF/../.." && pwd)"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lauf-witness.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
DEV="$WORK/dev"; TEMP="$WORK/tmp"; STUB="$WORK/stub"
mkdir -p "$DEV" "$TEMP" "$STUB"
REPO="$DEV/repo"
failures=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/     /' | head -6; failures=$((failures + 1)); }
# A fixture: a run whose result is not itself the case but the state a
# case reads. It wants 0 or red (any other return); a fixture that gets
# something else fails loudly with the cases around it (a fixture stands
# inside the case it serves or before it), its line and the command, so no
# case stands green on a state its comment does not say.
#
# A red counts only when the run reached the tests and was red there; a
# halt before them ends with 1 as well. red: a new red note at the head
# that built and names its red cases, which lauf.sh writes only at a commit
# of tests only. red-run: at a commit with code, where no red note is
# written, a red end of the tests in the log of the xcodebuild stub with the
# build not broken and a case run; such a fixture says why in a reason
# comment.
red_notes() { git notes --ref=lauf show HEAD 2>/dev/null | grep -cE '^lauf art=rot gebaut=ja .*rot=[1-9]'; }
# A log not written yet holds no red end.
red_ends() { cat "$STUB/xcodebuild.log" 2>/dev/null | grep -cE '^end [0-9]+ 65$'; }
fixture() {
    local want="$1"; shift
    local notes_before ends_before reached=1
    notes_before="$(red_notes)"; ends_before="$(red_ends)"
    local said; said="$("$@" 2>&1)"; local rc=$?
    case "$want" in
        red) [ "$(red_notes)" -gt "$notes_before" ] || reached=0 ;;
        red-run) { [ "$(red_ends)" -gt "$ends_before" ] && [ ! -e "$STUB/broken" ] && [ ! -e "$STUB/nothing-ran" ]; } || reached=0 ;;
    esac
    if { [ "$want" = 0 ] && [ $rc -ne 0 ]; } || { [ "$want" != 0 ] && { [ $rc -eq 0 ] || [ $reached = 0 ]; }; }; then
        local at="${BASH_LINENO[0]}" around
        around="$(awk -v n="$at" '/^# [0-9]+[a-z]?\./ { c = $2; sub(/\.$/, "", c); if (NR < n) before = c; else { after = c; exit } }
            END { print "after case " (before ? before : "none") " and before case " (after ? after : "none") }' "$LAUF/test-lauf.sh")"
        fail "fixture $around (line $at) wants $want, got rc=$rc" "$*
$(echo "$said" | grep -v '^$' | tail -4)"
    fi
}

# The stubs. xcodebuild logs its arguments, its nice value, whether an access
# file reached it and its start and end, sleeps if asked, and passes or fails.
cat > "$STUB/xcodebuild" <<'EOF'
#!/bin/bash
log="$LAUF_STUB_DIR/xcodebuild.log"
# The files dia and dia-release list diagnostic files, relative to
# Build/Intermediates.noindex of the build folder, that the test build or the
# release build leaves, as Xcode keeps one per compiled file; each carries the
# message of the deprecated overload of Secret between binary bytes. A build
# that compiles nothing again prints no warning, but the file stays.
write_dia() {
    local list="$1" dd="$2" rel
    [ -f "$list" ] || return 0
    while read -r rel; do
        [ -n "$rel" ] || continue
        mkdir -p "$(dirname "$dd/Build/Intermediates.noindex/$rel")"
        printf 'DIA\001\002warning\000a secret comes out only through reveal() at a door\000\003' > "$dd/Build/Intermediates.noindex/$rel"
    done < "$list"
}
# The release build writes the program, its symbols from the file
# release-symbols (none of a witness by default); it logs a line of its own.
if [ "${1:-}" = build ]; then
    echo "release-build $*" >> "$log"
    prev=""; for arg in "$@"; do
        if [ "$prev" = "-derivedDataPath" ]; then
            app="$arg/Build/Products/Release-iphoneos/Maer.app"
            mkdir -p "$app"
            # With the file keep-program the program is not linked again, as
            # Xcode does when no source changed; the stamp is written always,
            # with the head, or with another commit while stale-stamp exists.
            if [ ! -f "$LAUF_STUB_DIR/keep-program" ] || [ ! -f "$app/Maer" ]; then
                cat "$LAUF_STUB_DIR/release-symbols" 2>/dev/null > "$app/Maer" || echo "0000 T _main" > "$app/Maer"
            fi
            stamp="$(git rev-parse --short HEAD)"; [ -f "$LAUF_STUB_DIR/stale-stamp" ] && stamp=0000000
            plutil -create xml1 "$app/Info.plist"; plutil -insert GitSHA -string "$stamp" "$app/Info.plist"
            write_dia "$LAUF_STUB_DIR/dia-release" "$arg"
        fi
        prev="$arg"
    done
    # The file warnings-release holds compiler lines the release build prints.
    cat "$LAUF_STUB_DIR/warnings-release" 2>/dev/null
    exit 0
fi
# With the file meanwhile someone commits while the tests run, once; with
# the file meanwhile-back someone takes an open change back.
meanwhile() {
    if mv "$LAUF_STUB_DIR/meanwhile-back" "$LAUF_STUB_DIR/meanwhile-back.done" 2>/dev/null; then git checkout -q -- Sources; return 0; fi
    mv "$LAUF_STUB_DIR/meanwhile" "$LAUF_STUB_DIR/meanwhile.done" 2>/dev/null || return 0
    echo "// meanwhile" >> Sources/Models/Lonely.swift
    git commit -q --no-verify -am "A commit during the run"
}
# The file start-fails names a simulator per line; each start of the app on it
# takes one line away and fails as xcodebuild says it, before any case.
no_start() { # <udid>
    grep -qx "$1" "$LAUF_STUB_DIR/start-fails" 2>/dev/null || return 0
    awk -v u="$1" '!gone && $0 == u { gone = 1; next } 1' "$LAUF_STUB_DIR/start-fails" > "$LAUF_STUB_DIR/start-fails.$$"
    mv "$LAUF_STUB_DIR/start-fails.$$" "$LAUF_STUB_DIR/start-fails"
    echo "	Maer encountered an error (Failed to install or launch the test runner. (Underlying Error: Simulator device failed to launch fm.maer.app. No such process.))"
    echo "** TEST FAILED **"
    echo "end 0 65" >> "$log"; exit 65
}
# The split final run: the built suite names its cases (the file suites, a
# suite per line, two cases each), and a part prints the count of the cases it
# was given; with the file part-short it says one less, with part-cut it ends
# without its closing line, with part-red it is red, with part-stands it
# begins a case and never comes back, writing on into its log.
if [ "${1:-}" = test-without-building ]; then
    echo "split $*" >> "$log"
    prev=""; given=0; list=""; udid=""
    for arg in "$@"; do
        [ "$prev" = "-test-enumeration-output-path" ] && list="$arg"
        [ "$prev" = "-destination" ] && udid="${arg#id=}"
        case "$arg" in -only-testing:*) given=$((given + 2)); echo "part $udid ${arg#-only-testing:}" >> "$log";; esac
        prev="$arg"
    done
    if [ -n "$list" ]; then
        python3 -c 'import json, sys
suites = open(sys.argv[1]).read().split()
json.dump({"values": [{"enabledTests": [{"identifier": f"MaerTests/{s}/{c}()"} for s in suites for c in "ab"]}]}, open(sys.argv[2], "w"))' "$LAUF_STUB_DIR/suites" "$list"
        exit 0
    fi
    no_start "$udid"
    cat "$LAUF_STUB_DIR/warnings" 2>/dev/null
    [ "$udid" = "$(cat "$LAUF_STUB_DIR/part-short" 2>/dev/null)" ] && given=$((given - 1))
    [ "$udid" = "$(cat "$LAUF_STUB_DIR/part-cut" 2>/dev/null)" ] && exit 0
    meanwhile
    if [ "$udid" = "$(cat "$LAUF_STUB_DIR/part-stands" 2>/dev/null)" ]; then
        # With the file red-before-stand a case is red before the part stands.
        [ -f "$LAUF_STUB_DIR/red-before-stand" ] && echo "✘ Test \"the row keeps four buttons\" recorded an issue at RowTests.swift:12:5: Expectation failed"
        echo "◇ Test \"the one that waits\" started."
        for _ in $(seq 1 40); do echo "a line of the system"; sleep 1; done
        exit 0
    fi
    if [ "$udid" = "$(cat "$LAUF_STUB_DIR/part-red" 2>/dev/null)" ]; then
        echo "✘ Test \"the row keeps four buttons\" failed after 0.1 seconds with 1 issue."
        echo "✘ Test run with $given tests in 1 suite failed after 0.1 seconds with 1 issue."
        echo "end 0 65" >> "$log"; exit 65
    fi
    # With the file slow the cases say what they took: one the list names,
    # one it does not, one of several arguments and a quick one.
    if [ -f "$LAUF_STUB_DIR/slow" ]; then
        echo "✔ Test \"$(sed -n '/^[^#]/{p;q;}' "$LAUF_STUB_DIR/slow")\" passed after 9.0 seconds."
        echo "✔ Test \"a case that \\\"waits\\\" long\" passed after 4.2 seconds."
        echo "✔ Test \"one of several\" with 3 test cases passed after 5.5 seconds."
        echo "✔ Test \"a quick one\" passed after 2.9 seconds."
    fi
    echo "✔ Test run with $given tests in 1 suite passed after 0.1 seconds."
    exit 0
fi
if [ "${1:-}" = build-for-testing ]; then
    echo "split-build $*" >> "$log"
    prev=""; for arg in "$@"; do
        [ "$prev" = "-derivedDataPath" ] && { mkdir -p "$arg/Build/Products"; echo run > "$arg/Build/Products/a.xctestrun"; }
        prev="$arg"
    done
    exit 0
fi
# The file warnings holds compiler lines the test build prints.
cat "$LAUF_STUB_DIR/warnings" 2>/dev/null
now() { python3 -c 'import time; print(int(time.time()*1000))'; }
echo "start $(now) $*" >> "$log"
# With the file pin the run leaves a file in its working directory that no
# one may delete (chflags uchg): a throwaway worktree of lauf.sh can then not
# be removed, as a file held open or a full disk would keep it.
# The file is excluded, so the tree stays clean and the run notes as it would.
if [ -f "$LAUF_STUB_DIR/pin" ]; then
    echo pinned >> "$(git rev-parse --path-format=absolute --git-common-dir)/info/exclude"
    touch pinned; chflags uchg pinned
fi
echo "xcodebuild start $*" >> "$LAUF_STUB_DIR/order.log"
echo "nice $(ps -o nice= -p $$ | tr -d ' ')" >> "$log"
if [ -n "${MAER_SERVER_ACCESS_FILE:-}" ]; then echo "access set" >> "$log"; else echo "access unset" >> "$log"; fi
prev=""
for arg in "$@"; do
    if [ "$prev" = "-destination" ]; then
        udid="${arg#id=}"
        audio="$LAUF_SIM_DEVICES/$udid/data/var/run/com.apple.coresimulator.audio.plist"
        if [ "$(plutil -extract sim_output_device_uid raw "$audio" 2>/dev/null)" = "$LAUF_STILLES_GERAET" ]; then
            echo "silent yes $udid" >> "$log"; else echo "silent no $udid" >> "$log"; fi
    fi
    if [ "$prev" = "-resultBundlePath" ]; then mkdir -p "$arg"; echo data > "$arg/Info.plist"; fi
    if [ "$prev" = "-derivedDataPath" ]; then mkdir -p "$arg/Build"; write_dia "$LAUF_STUB_DIR/dia" "$arg"; fi
    prev="$arg"
done
# With the file stubborn the stub ignores TERM, as the real xcodebuild did
# while it ended its test session.
[ -f "$LAUF_STUB_DIR/stubborn" ] && trap '' TERM
sleep "${LAUF_STUB_SLEEP:-0}"
no_start "$udid"
meanwhile
# Every suite asked for begins, as Swift Testing writes it, but those the
# file suite-gone names: they run nothing, and the run says no word of it.
if [ ! -f "$LAUF_STUB_DIR/empty" ] && [ ! -f "$LAUF_STUB_DIR/broken" ] && [ ! -f "$LAUF_STUB_DIR/nothing-ran" ]; then
    for arg in "$@"; do
        case "$arg" in -only-testing:MaerTests/*) ;; *) continue;; esac
        arg="${arg#-only-testing:MaerTests/}"
        grep -qx "$arg" "$LAUF_STUB_DIR/suite-gone" 2>/dev/null || echo "◇ Suite ${arg##*/} started."
    done
fi
if [ -f "$LAUF_STUB_DIR/flaky" ]; then
    # A case that fails in four of its repetitions, two issues each, written
    # as the real xcodebuild writes a repeated run: a start line per
    # repetition, issue lines without a line of their own per failed
    # repetition, and a test run line that says passed.
    echo "◇ Test \"the row keeps four buttons\" started."
    for i in $(seq 2 300); do
        echo "◇ Test \"the row keeps four buttons\" started (repetition $i)."
        case $i in 7|50|51|299)
            echo "✘ Test \"the row keeps four buttons\" recorded an issue at RowTests.swift:12:5: Expectation failed: a"
            echo "✘ Test \"the row keeps four buttons\" recorded an issue at RowTests.swift:13:5: Expectation failed: b";;
        esac
    done
    echo "✔ Test run with 1 test in 1 suite passed after 9.0 seconds."
    echo "** TEST FAILED **"
    echo "end $(now) 65" >> "$log"
    exit 65
fi
# With the file empty the run selects nothing, as a name that names no
# suite does: no case starts, Swift Testing writes no line of its own, and
# xcodebuild says succeeded and ends with 0 (measured on 20.12.2026 with an
# -only-testing of a suite that does not exist).
if [ -f "$LAUF_STUB_DIR/empty" ]; then
    echo "Test Suite 'Selected tests' started at 2026-12-20 21:50:20.640."
    echo "	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds"
    echo "** TEST SUCCEEDED **"
    echo "end $(now) 0" >> "$log"
    exit 0
fi
# With the file broken the test build fails: a compiler error, no case runs.
if [ -f "$LAUF_STUB_DIR/broken" ]; then
    echo "/work/Sources/Models/PlaybackSkip.swift:1:1: error: cannot find 'missing' in scope"
    echo "** TEST FAILED **"
    echo "end $(now) 65" >> "$log"
    exit 65
fi
# With the file nothing-ran the run fails before any case starts.
if [ -f "$LAUF_STUB_DIR/nothing-ran" ]; then
    echo "** TEST FAILED **"
    echo "end $(now) 65" >> "$log"
    exit 65
fi
if [ -f "$LAUF_STUB_DIR/red" ]; then
    echo "✘ Test \"the row keeps four buttons\" recorded an issue at RowTests.swift:12:5"
    echo "✘ Test run with 5 tests in 2 suites failed after 0.1 seconds with 1 issue."
    echo "** TEST FAILED **"
    echo "end $(now) 65" >> "$log"
    exit 65
fi
echo "✔ Test run with 5 tests in 2 suites passed after 0.1 seconds."
echo "** TEST SUCCEEDED **"
echo "end $(now) 0" >> "$log"
exit 0
EOF
# simctl answers list with the run's own simulators and, while the file
# booted-foreign exists, one foreign booted device; with the file moved, the
# 18.6 simulator stands under another runtime. listapps names two bundles of
# the app and one of the system, less those uninstalled; with the file sticky
# the first uninstall of a bundle does not take (seen on iOS 18.6 right after
# the boot), with the file stuck none does; listapps fails while its file
# exists, as privacy and keychain do. Every call is logged.
cat > "$STUB/simctl" <<'EOF'
#!/bin/bash
echo "$*" >> "$LAUF_STUB_DIR/simctl.log"
echo "simctl $*" >> "$LAUF_STUB_DIR/order.log"
case "$*" in
    bootstatus\ *)
        # The file boot-fails names a simulator per line; each boot of it
        # takes one line away and fails.
        if grep -qx "$2" "$LAUF_STUB_DIR/boot-fails" 2>/dev/null; then
            awk -v u="$2" '!gone && $0 == u { gone = 1; next } 1' "$LAUF_STUB_DIR/boot-fails" > "$LAUF_STUB_DIR/boot-fails.tmp"
            mv "$LAUF_STUB_DIR/boot-fails.tmp" "$LAUF_STUB_DIR/boot-fails"; exit 1
        fi
        touch "$LAUF_STUB_DIR/booted-once"; echo "$2" >> "$LAUF_STUB_DIR/booted" ;;
    shutdown\ *) [ -f "$LAUF_STUB_DIR/booted" ] && { grep -vx "$2" "$LAUF_STUB_DIR/booted" > "$LAUF_STUB_DIR/booted.tmp"; mv "$LAUF_STUB_DIR/booted.tmp" "$LAUF_STUB_DIR/booted"; } ;;
    erase\ *) rm -rf "$LAUF_SIM_DEVICES/$2/data" ;;
    listapps\ *)
        [ -f "$LAUF_STUB_DIR/listapps-fails" ] && exit 1
        printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
        for id in fm.maer.app fm.maer.app.uitests.xctrunner com.apple.mobilesafari; do
            need=1; [ -f "$LAUF_STUB_DIR/sticky" ] && need=2; [ -f "$LAUF_STUB_DIR/stuck" ] && need=99
            [ "$(grep -cx "$id" "$LAUF_STUB_DIR/uninstalled.$2" 2>/dev/null)" -ge "$need" ] && continue
            printf '<key>%s</key><dict><key>CFBundleIdentifier</key><string>%s</string></dict>' "$id" "$id"
        done
        echo '</dict></plist>' ;;
    uninstall\ *) echo "$3" >> "$LAUF_STUB_DIR/uninstalled.$2" ;;
    privacy\ *) [ -f "$LAUF_STUB_DIR/privacy-fails" ] && exit 1 ;;
    keychain\ *) [ -f "$LAUF_STUB_DIR/keychain-fails" ] && exit 1 ;;
    *"list devices"*)
        r18=iOS-18-6; [ -f "$LAUF_STUB_DIR/moved" ] && r18=iOS-26-0
        state() { grep -qx "$1" "$LAUF_STUB_DIR/booted" 2>/dev/null && echo Booted || echo Shutdown; }
        s27="$(state AAAA2700-0000-0000-0000-000000000000)"; s18="$(state BBBB1860-0000-0000-0000-000000000000)"
        foreign=""
        if [ -f "$LAUF_STUB_DIR/booted-foreign" ]; then
            foreign=',{"name":"Fremder Sim","udid":"FFFF0000-0000-0000-0000-000000000000","state":"Booted"}'
        fi
        echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"Maer-Abschluss-27","udid":"AAAA2700-0000-0000-0000-000000000000","state":"'"$s27"'"},{"name":"Maer-Test-Bau","udid":"C1F0240C-E988-41D2-9081-4CFF0B8EA34B","state":"Shutdown"}'"$foreign"'],"com.apple.CoreSimulator.SimRuntime.'"$r18"'":[{"name":"Maer-Abschluss-18","udid":"BBBB1860-0000-0000-0000-000000000000","state":"'"$s18"'"}]}}'
        ;;
esac
exit 0
EOF
# sysctl answers the load over one minute from the file load (default 0,50,
# quiet) and ten cores, with the decimal comma of the German locale as the
# real one prints it; every call is logged.
cat > "$STUB/sysctl" <<'EOF'
#!/bin/bash
echo "$*" >> "$LAUF_STUB_DIR/sysctl.log"
echo "sysctl $*" >> "$LAUF_STUB_DIR/order.log"
case "$*" in
    *vm.loadavg*) echo "{ $(cat "$LAUF_STUB_DIR/load" 2>/dev/null || echo 0,50) 0,40 0,30 }" ;;
    *hw.ncpu*) echo 10 ;;
esac
EOF
# top answers two samples as the real one prints them: the first since the
# boot (always loud, so a reader of it is seen), the second with the free CPU
# from the file idle (default 80, quiet). Every call is logged.
cat > "$STUB/top" <<'EOF'
#!/bin/bash
echo "$*" >> "$LAUF_STUB_DIR/top.log"
echo "top $*" >> "$LAUF_STUB_DIR/order.log"
idle="$(cat "$LAUF_STUB_DIR/idle" 2>/dev/null || echo 80)"
echo "Load Avg: 30.00, 20.00, 10.00"
echo "CPU usage: 80.00% user, 15.00% sys, 5.00% idle"
echo "Load Avg: 30.00, 20.00, 10.00"
echo "CPU usage: 10.00% user, 10.00% sys, $idle.00% idle"
EOF
# memory_pressure answers the free share from the file mem (default 65).
cat > "$STUB/memory_pressure" <<'EOF'
#!/bin/bash
echo "The system has 17179869184 (1048576 pages with a page size of 16384)."
echo "System-wide memory free percentage: $(cat "$LAUF_STUB_DIR/mem" 2>/dev/null || echo 65)%"
EOF
# swift stands for the two packages of the first stage: it logs the package,
# its nice value, its folder and its filters, and passes with 7 cases. One of
# the files swift-red, swift-empty, swift-broken and swift-halt names the
# package (fences or rules) that is red, runs no case, does not build or ends
# before any case; swift-slow holds seconds, and with swift-litter a fence
# leaves a file in the tree it reads.
cat > "$STUB/swift" <<'EOF'
#!/bin/bash
log="$LAUF_STUB_DIR/swift.log"
what="$1"; shift
package=""; scratch=""; filters=""
while [ $# -gt 0 ]; do
    case "$1" in
        --package-path) package="$2"; shift;;
        --scratch-path) scratch="$2"; shift;;
        --filter) filters="$filters $2"; shift;;
    esac
    shift
done
name="$(basename "$package")"
[ -f "$package/Package.swift" ] || { echo "error: no package at $package"; exit 1; }
mkdir -p "$scratch"
echo "$what $name nice=$(ps -o nice= -p $$ | tr -d ' ') tree=${package%/tools/*} scratch=$scratch filters=$filters" >> "$log"
echo "swift $name" >> "$LAUF_STUB_DIR/order.log"
is() { [ "$(cat "$LAUF_STUB_DIR/$1" 2>/dev/null)" = "$name" ]; }
sleep "$(cat "$LAUF_STUB_DIR/swift-slow" 2>/dev/null || echo 0)"
[ -f "$LAUF_STUB_DIR/swift-litter" ] && echo "left behind" > "${package%/tools/*}/Sources/Left.swift"
if is swift-broken; then
    echo "$package/Tests/A.swift:1:1: error: cannot find 'missing' in scope"
    echo "error: fatalError"; exit 1
fi
is swift-halt && { echo "error: the manifest did not load"; exit 1; }
if is swift-empty; then echo "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds."; exit 0; fi
if is swift-red; then
    echo "✘ Test \"a planted $name offender is found\" recorded an issue at A.swift:12:5: Expectation failed"
    echo "✘ Test run with 7 tests in 2 suites failed after 0.1 seconds with 1 issue."; exit 1
fi
echo "✔ Test run with 7 tests in 2 suites passed after 0.1 seconds."
exit 0
EOF
# nm and the demangler read the program as text: a stub program is its own
# list of symbols.
printf '#!/bin/bash\nfor a in "$@"; do [ -f "$a" ] && grep -E "^[0-9a-f]+ [A-Za-z-] " "$a"; done; exit 0\n' > "$STUB/nm"
# strings reads every line of the program: a stripped program keeps the
# names of its fields as text, not as symbols.
printf '#!/bin/bash\nfor a in "$@"; do [ -f "$a" ] && cat "$a"; done; exit 0\n' > "$STUB/strings"
printf '#!/bin/bash\ncat\n' > "$STUB/demangle"
chmod +x "$STUB/swift" "$STUB/xcodebuild" "$STUB/simctl" "$STUB/sysctl" "$STUB/nm" "$STUB/demangle" "$STUB/strings" "$STUB/top" "$STUB/memory_pressure"
# The stubs of the testbeds of the scripts (test-hooks.sh, test-lauf.sh):
# each logs its call and whether the mark of a run inside a testbed was set,
# and ends green, red with one red case, or without its last line. The
# witnesses run under them, so no run here starts a real testbed.
for bench in hooks lauf; do
    cat > "$STUB/bench-$bench" <<EOF
#!/bin/bash
echo "bench $bench mark=\${LAUF_IM_PRUEFSTAND:-} zwischen=\${LAUF_ZWISCHEN:-} erfunden=\${LAUF_ERFUNDEN_ZEUGE:-}" >> "$STUB/bench.log"
[ -f "$STUB/bench-abort" ] && { echo "ok   one case"; exit 2; }
echo "ok   one case"; echo "ok   another case"
if [ -f "$STUB/bench-red" ]; then echo "FAIL a red case of $bench"; echo "failures: 1"; exit 1; fi
echo "failures: 0"
EOF
    chmod +x "$STUB/bench-$bench"
done
export LAUF_PRUEFSTAND_HOOKS="$STUB/bench-hooks" LAUF_PRUEFSTAND_LAUF="$STUB/bench-lauf"
# A run of this testbed started by lauf.sh carries the mark; its witnesses
# measure without it, the stubs above keep them from recursing.
unset LAUF_IM_PRUEFSTAND
export LAUF_NM="$STUB/nm" LAUF_DEMANGLE="$STUB/demangle" LAUF_STRINGS="$STUB/strings"
export LAUF_TOP="$STUB/top" LAUF_MEMORY_PRESSURE="$STUB/memory_pressure"
export LAUF_SWIFT="$STUB/swift" LAUF_XCODEBUILD="$STUB/xcodebuild" LAUF_SIMCTL="$STUB/simctl" LAUF_SYSCTL="$STUB/sysctl" LAUF_STUB_DIR="$STUB"
export LAUF_ABLAGE="$DEV/ablage" LAUF_BAU="$DEV/bau" LAUF_TEMP_ROOTS="$TEMP/" LAUF_MIN_GB=0
export LAUF_WARTE_S=4 LAUF_TICK_S=1
export LAUF_SIM_DEVICES="$DEV/devices" LAUF_STILLES_GERAET=Witness_Silent_UID LAUF_STILLER_TREIBER="$DEV/silent.driver"
mkdir -p "$LAUF_STILLER_TREIBER"
export LAUF_ARCHIVE="$DEV/archives"
# The copied hooks read the list of names and the shapes of a decision from
# the fences of the real tree; without the second every push of a witness
# was refused.
export MAER_ROLE_FENCE="$REAL/tools/fences/Tests/FenceTests/TextGate/PublicReadmeFenceTests.swift"
export MAER_DECISION_FENCE="$REAL/tools/fences/Tests/FenceTests/Repository/CommentReader.swift"
unset LAUF_PUSH
clear_stub() { rm -f "$STUB/xcodebuild.log" "$STUB/simctl.log" "$STUB/sysctl.log" "$STUB/red" "$STUB/booted-foreign" "$STUB/load" \
    "$STUB/order.log" "$STUB/booted-once" "$STUB/booted" "$STUB/release-symbols" "$STUB/keep-program" "$STUB/stale-stamp" "$STUB/moved" "$STUB/privacy-fails" "$STUB/keychain-fails" "$STUB/sticky" "$STUB/stuck" "$STUB/listapps-fails" "$STUB"/uninstalled.* \
    "$STUB/idle" "$STUB/mem" "$STUB/top.log" "$STUB/warnings" "$STUB/warnings-release" "$STUB/dia" "$STUB/dia-release" "$STUB/empty" \
    "$STUB/broken" "$STUB/nothing-ran" "$STUB/part-short" "$STUB/part-cut" "$STUB/part-red" "$STUB/part-stands" "$STUB/bench.log" "$STUB/bench-red" "$STUB/bench-abort" "$STUB/pin" "$STUB"/swift-* "$STUB/swift.log" "$STUB"/meanwhile* "$STUB/red-before-stand" \
    "$STUB/suite-gone" "$STUB/boot-fails" "$STUB"/start-fails*; }
# A simulator the script has not seen: its mark is gone, the next final run erases it.
forget_marks() { rm -f "$DEV"/bau/*/stand; }

# The throwaway repository: a few sources, their tests, a fence, a document
# suite, a measurement, documents and a project file, and the scripts of this
# tree with lists of its own.
git init -q --bare "$WORK/origin.git"
git init -q --bare "$WORK/codeberg.git"
git init -q -b dev "$REPO"
cd "$REPO" || exit 2
git config user.name lzs
git config user.email 352619651+maer-lzs@users.noreply.github.com
mkdir -p Sources/Models Sources/Views MaerTests docs Maer.xcodeproj scripts
cp -R "$REAL/scripts/." scripts/
printf 'enum PlaybackSkip {}\n' > Sources/Models/PlaybackSkip.swift
printf 'struct Lonely {}\n' > Sources/Models/Lonely.swift
printf 'struct Gone {}\n' > Sources/Models/Gone.swift
printf 'struct RowView {}\n' > Sources/Views/RowView.swift
printf 'struct PlaybackSkipTests {\n    @Test func one() {}\n    let s = PlaybackSkip.self\n}\n' > MaerTests/PlaybackSkipTests.swift
printf 'struct PlayerToolsTests {\n    @Test func one() {}\n    let s = PlaybackSkip.self\n}\n' > MaerTests/PlayerToolsTests.swift
printf 'struct SoundCurveTests {\n    @Test func one() {}\n}\n' > MaerTests/SoundCurveTests.swift
printf 'struct RowViewTests {\n    @Test func one() {}\n    let v = RowView.self\n}\n' > MaerTests/RowViewTests.swift
printf 'struct GoneTests {\n    @Test func one() {}\n    let g = Gone.self\n}\n' > MaerTests/GoneTests.swift
printf 'struct FenceTests {\n    @Test func one() {}\n}\n' > MaerTests/FenceTests.swift
printf 'struct DocsTests {\n    @Test func one() {}\n}\n' > MaerTests/DocsTests.swift
printf 'struct MeasureTests {\n    @Test func one() {}\n}\n' > MaerTests/MeasureTests.swift
# The two packages: a fence over a document, one over the sources, a rule.
mkdir -p tools/fences/Tests/FenceTests/TextGate tools/rules/Tests/RuleTests tools/probe
printf '// fences\n' > tools/fences/Package.swift
printf '// rules\n' > tools/rules/Package.swift
printf 'extension TextGate {\n    @Suite struct PageFenceTests { let page = "docs/a.md" }\n}\n' > tools/fences/Tests/FenceTests/TextGate/PageFenceTests.swift
printf 'extension SourceFences {\n    @Suite struct RowFenceTests { let row = "Sources/Views" }\n}\n' > tools/fences/Tests/FenceTests/RowFenceTests.swift
printf '@Suite struct SkipRuleTests { let s = PlaybackSkip.self }\n' > tools/rules/Tests/RuleTests/SkipRuleTests.swift
printf 'base\n' > tools/probe/data.txt
printf 'struct ProbeDataTests {\n    @Test func one() {}\n    let data = "tools/probe/data.txt"\n}\n' > MaerTests/ProbeDataTests.swift
printf 'base\n' > docs/a.md
printf 'readme\n' > README.md
printf '# the documents of this repository\nnutzer README.md\ntechnik docs/a.md\nhaus docs/documents.txt\n' > docs/documents.txt
printf '// project\n' > Maer.xcodeproj/project.pbxproj
mkdir -p scripts/lauf
printf '# fences, one test file per line\nFenceTests\n' > scripts/lauf/zaeune.txt
printf '# measurements, only in the full run\nMeasureTests\n' > scripts/lauf/nur-voll.txt
printf '# path prefix, test files, reason\ndocs/ DocsTests # the document suite reads the documents\nREADME.md DocsTests # the document suite reads the readme\n' > scripts/lauf/karte.txt
echo "witness repository of the run script" > .wegwerf
git add -A && git commit -q --no-verify -m "Base of the witness repository"
git remote add origin "$WORK/origin.git"
git remote add codeberg "$WORK/codeberg.git"
git push -q origin dev dev:main 2>/dev/null
git config core.hooksPath "$REPO/scripts/hooks"
BASE="$(git rev-parse HEAD)"

plan() { bash scripts/lauf.sh auswahl --basis "$BASE" --nur-zeigen 2>&1; }
change() { printf '%s\n' "$2" >> "$1"; git add -A; git commit -q --no-verify -m "$3"; }
reset_base() { git reset -q --hard "$BASE"; }
# The note of the documents as lauf.sh dokumente vermerk writes it, at a
# commit whose code was read up to itself or to the one named.
doc_text() { # <commit> [read up to]
    echo "dokumente gelesen=$(git rev-parse "${2:-$1}") seit=anfang baum=$(git rev-parse "$1^{tree}") datum=2026-12-22T10:00:00"
    git ls-tree -r "$1" -- README.md docs/a.md docs/documents.txt | awk '{ print "stimmt", $3, $4 }'
}
doc_note() { git notes --ref=dokumente add -f -m "$(doc_text "$@")" "$1" 2>/dev/null; }
has() { echo "$1" | grep -qxF -- "$2"; }

WORK_SIM=C1F0240C-E988-41D2-9081-4CFF0B8EA34B
SIM27=AAAA2700-0000-0000-0000-000000000000
SIM18=BBBB1860-0000-0000-0000-000000000000
FAKES=""
# The run script without a name of its own takes the simulator of this part.
export LAUF_SIM="$WORK_SIM"
LOUD_SAID='CPU frei 3 %, Speicher frei 4 %, Last 180.00'
LOUD_NOTE='cpu_frei=3 speicher_frei=4 last_beginn=180.00 last_ende=180.00'
marks="$(git rev-parse --git-common-dir)/lauf/texte"
marks_p="$(git rev-parse --path-format=absolute --git-common-dir)/lauf/pakete"
DEV_NOW="$(git rev-parse origin/dev)"

#=== Teil 1
# 1. A source file selects every test file naming one of its types, and the fences.
change Sources/Models/PlaybackSkip.swift "extension PlaybackSkip {}" "Change the skip"
out="$(plan)"
if has "$out" "datei PlaybackSkipTests" && has "$out" "datei PlayerToolsTests" && has "$out" "datei FenceTests" \
    && ! has "$out" "datei MeasureTests" && ! has "$out" "datei SoundCurveTests"; then ok "1 a source file selects its tests and the fences"; else fail "1 a source file selects its tests and the fences" "$out"; fi
reset_base

# 2. A test file alone selects itself and the fences, nothing else.
change MaerTests/SoundCurveTests.swift "// one more" "Change a test"
out="$(plan)"
if has "$out" "datei SoundCurveTests" && has "$out" "datei FenceTests" && [ "$(echo "$out" | grep -c '^datei ')" = 2 ]; then
    ok "2 a test file selects itself and the fences"; else fail "2 a test file selects itself and the fences" "$out"; fi
reset_base

# 3. Documents select the document suites and the fences.
change docs/a.md "more" "Change a document"
out="$(plan)"
if has "$out" "datei DocsTests" && has "$out" "datei FenceTests" && [ "$(echo "$out" | grep -c '^datei ')" = 2 ]; then
    ok "3 documents select the document suites"; else fail "3 documents select the document suites" "$out"; fi
reset_base

# 4. A source file no test names selects the fences and says so in a line.
change Sources/Models/Lonely.swift "extension Lonely {}" "Change a lonely type"
out="$(plan)"
if has "$out" "datei FenceTests" && echo "$out" | grep -q "keine eigene Suite getroffen: Sources/Models/Lonely.swift"; then
    ok "4 an untested source says so"; else fail "4 an untested source says so" "$out"; fi
reset_base

# 5. A map line without a reason, or naming a suite that does not exist, stops the selection.
cp scripts/lauf/karte.txt "$WORK/karte.bak"
printf 'docs/ DocsTests\n' >> scripts/lauf/karte.txt
git add -A && git commit -q --no-verify -m "Map line without reason"
out="$(plan)"; rc=$?
reset_base
printf 'docs/ NoSuchTests # a suite that is not there\n' >> scripts/lauf/karte.txt
git add -A && git commit -q --no-verify -m "Map line with an unknown suite"
out2="$(plan)"; rc2=$?
reset_base
if [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && echo "$out2" | grep -q "NoSuchTests"; then
    ok "5 a map line without reason or with an unknown suite stops"; else fail "5 a map line without reason or with an unknown suite stops" "$out / $out2"; fi

# 6. History: for ten commits of this week the selection of the whole commit
# chooses at least the test files the commit itself changed.
# 6b. The source part of each commit alone chooses them as well, except a
# test file whose change is formatting only (equal once every space and line
# break is removed): only the rule for a changed test file reaches that one.
missing=""; missing_source=""
squeeze() { git -C "$REAL" show "$1" 2>/dev/null | tr -d ' \t\n'; }
while read -r commit expected; do
    case "$commit" in ''|'#'*) continue;; esac
    got="$(cd "$REAL" && python3 -I scripts/lauf/auswahl.py --basis "$commit^" --kopf "$commit" 2>&1)"
    from_source="$(cd "$REAL" && python3 -I scripts/lauf/auswahl.py --basis "$commit^" --kopf "$commit" --nur Sources/ 2>&1)"
    for file in $expected; do
        has "$got" "datei $file" || missing="$missing $commit:$file"
        [ "$(squeeze "$commit^:MaerTests/$file.swift")" = "$(squeeze "$commit:MaerTests/$file.swift")" ] && continue
        has "$from_source" "datei $file" || missing_source="$missing_source $commit:$file"
    done
done < "$REAL/scripts/lauf/geschichte.txt"
if [ -z "$missing" ] && [ -s "$REAL/scripts/lauf/geschichte.txt" ]; then ok "6 ten commits of this week select their suites"; else fail "6 ten commits of this week select their suites" "missing:$missing"; fi
if [ -z "$missing_source" ]; then ok "6b their source part alone selects them, formatting aside"; else fail "6b their source part alone selects them, formatting aside" "missing:$missing_source"; fi

# 7. The measurements stay out of the selection and run in the full run.
change Sources/Models/PlaybackSkip.swift "extension PlaybackSkip { }" "Change the skip again"
out="$(plan)"
full="$(bash scripts/lauf.sh voll --nur-zeigen 2>&1)"
if ! has "$out" "datei MeasureTests" && has "$full" "datei MeasureTests"; then ok "7 measurements only in the full run"; else fail "7 measurements only in the full run" "$out / $full"; fi
reset_base

# 8. A view, the catalog, the assets or the widgets plan the journeys.
uiplans=0
for path in Sources/Views/RowView.swift Sources/Localizable.xcstrings Assets.xcassets/Contents.json MaerWidgets/Line.swift; do
    mkdir -p "$(dirname "$path")"; change "$path" "// ui" "Change $path"
    plan | grep -qx "ui: ja" && uiplans=$((uiplans + 1))
    reset_base
done
if [ $uiplans = 4 ]; then ok "8 views, catalog, assets and widgets plan the journeys"; else fail "8 views, catalog, assets and widgets plan the journeys" "$uiplans of 4"; fi

# 9. A model alone plans no journeys and says it in exactly one line.
change Sources/Models/PlaybackSkip.swift "// model" "Change a model"
out="$(plan)"
if [ "$(echo "$out" | grep -c 'keine UI-Tests: kein Pfad der Liste beruehrt')" = 1 ] && ! has "$out" "ui: ja"; then
    ok "9 no journeys without a ui path, in one line"; else fail "9 no journeys without a ui path, in one line" "$out"; fi
reset_base

# 10. Too little space: every kind stops before xcodebuild and names free and needed.
clear_stub
refused=0
for kind in auswahl voll abschluss; do
    out="$(LAUF_MIN_GB=999999 bash scripts/lauf.sh $kind 2>&1)"; rc=$?
    [ $rc -ne 0 ] && echo "$out" | grep -q "frei" && echo "$out" | grep -q "verlangt" && refused=$((refused + 1))
done
if [ $refused = 3 ] && [ ! -s "$STUB/xcodebuild.log" ]; then ok "10 too little space stops every kind before the build"; else fail "10 too little space stops every kind before the build" "$refused of 3"; fi

# 11. After a green run the store of the run is gone, the build state stays.
clear_stub
change Sources/Models/PlaybackSkip.swift "// green" "A green run"
bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1; rc=$?
if [ $rc = 0 ] && [ -z "$(ls -A "$LAUF_ABLAGE" 2>/dev/null)" ] && [ -n "$(ls -A "$LAUF_BAU" 2>/dev/null)" ]; then
    ok "11 green run: the store is gone, the build stays"; else fail "11 green run: the store is gone, the build stays" "rc=$rc store=$(ls -A "$LAUF_ABLAGE" 2>/dev/null) bau=$(ls -A "$LAUF_BAU" 2>/dev/null)"; fi

# 12. After an aborted run the store is gone as well.
clear_stub
# reason: started in the background and ended by the case, which reads what the run left.
LAUF_STUB_SLEEP=20 bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 50); do grep -q '^start' "$STUB/xcodebuild.log" 2>/dev/null && break; sleep 0.2; done
kill -TERM $pid 2>/dev/null; wait $pid 2>/dev/null
sleep 1
if grep -q '^start' "$STUB/xcodebuild.log" 2>/dev/null && [ -z "$(ls -A "$LAUF_ABLAGE" 2>/dev/null)" ]; then
    ok "12 aborted run: the store is gone"; else fail "12 aborted run: the store is gone" "$(ls -A "$LAUF_ABLAGE" 2>/dev/null)"; fi
pkill -f "$STUB/xcodebuild" 2>/dev/null

# 13. After a red run the store of the run is gone, only the kept log of the
# red run stays, and the red cases stand in the output.
clear_stub; touch "$STUB/red"
out="$(bash scripts/lauf.sh auswahl --basis "$BASE" 2>&1)"; rc=$?
left="$(ls -A "$LAUF_ABLAGE" 2>/dev/null | grep -v '^rot-.*\.log$')"
rm -f "$LAUF_ABLAGE"/rot-*.log
if [ $rc -ne 0 ] && echo "$out" | grep -q "the row keeps four buttons" && [ -z "$left" ]; then
    ok "13 red run: the store is gone, the red cases are named"; else fail "13 red run: the store is gone, the red cases are named" "$out"; fi
reset_base

# 14. A dirty tree is refused by the final run, without a run.
clear_stub
echo "open" > open.txt
out="$(bash scripts/lauf.sh abschluss 2>&1)"; rc=$?
rm -f open.txt
if [ $rc -ne 0 ] && [ ! -s "$STUB/xcodebuild.log" ] && echo "$out" | grep -q "open.txt"; then ok "14 final run refuses a dirty tree"; else fail "14 final run refuses a dirty tree" "$out"; fi

# 15. A tree under a temporary path is refused, even with the throwaway mark.
clear_stub
git worktree add -q "$TEMP/wt" -b temp-tree
out="$(cd "$TEMP/wt" && bash scripts/lauf.sh abschluss 2>&1)"; rc=$?
# reason: in the work folder of the testbed, which its trap deletes whole.
git worktree remove --force "$TEMP/wt"; git branch -q -D temp-tree
if [ $rc -ne 0 ] && [ ! -s "$STUB/xcodebuild.log" ] && echo "$out" | grep -q "$TEMP/wt"; then ok "15 final run refuses a temporary tree"; else fail "15 final run refuses a temporary tree" "$out"; fi

# 16. Green writes the note at the head; red writes nothing, pushes nothing, moves nothing.
# The slice begins with its witness, red at the selection (R8).
git checkout -q -b scheibe
change MaerTests/PlaybackSkipTests.swift "// the witness of the slice" "The witness of the slice"
clear_stub; touch "$STUB/red"; fixture red bash scripts/lauf.sh auswahl --basis "$BASE"
change Sources/Models/PlaybackSkip.swift "// slice" "A change of the slice"
clear_stub; forget_marks; touch "$STUB/red"
# The note that blocks an older ground is all a red one leaves.
before="$(git for-each-ref --format='%(refname) %(objectname)' | grep -v '^refs/notes/lauf ' | sort)"
remote_before="$(git ls-remote origin | sort)"
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc=$?
red_note="$(git notes --ref=lauf show HEAD 2>/dev/null | grep -v '^lauf art=sperre ' | grep .)"
after="$(git for-each-ref --format='%(refname) %(objectname)' | grep -v '^refs/notes/lauf ' | sort)"
remote_after="$(git ls-remote origin | sort)"
clear_stub; forget_marks
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc2=$?
green_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
if [ $rc -ne 0 ] && [ -z "$red_note" ] && [ "$before" = "$after" ] && [ "$remote_before" = "$remote_after" ] \
    && [ $rc2 = 0 ] && echo "$green_note" | grep -q "art=abschluss" && echo "$green_note" | grep -q "ergebnis=gruen"; then
    ok "16 green writes the note, red moves nothing"; else fail "16 green writes the note, red moves nothing" "rc=$rc rc2=$rc2 note=$green_note"; fi

# 17. The final run uses its own throwaway simulator, erased first, with nice and without access.
if grep -q "erase AAAA2700" "$STUB/simctl.log" && grep -q "id=AAAA2700" "$STUB/xcodebuild.log" \
    && grep -q "^nice [1-9]" "$STUB/xcodebuild.log" && ! grep -q "access set" "$STUB/xcodebuild.log" \
    && ! grep -q "C1F0240C" "$STUB/xcodebuild.log"; then
    ok "17 own erased simulator, nice, no access"; else fail "17 own erased simulator, nice, no access" "$(cat "$STUB/xcodebuild.log" "$STUB/simctl.log" 2>/dev/null)"; fi
export MAER_SERVER_ACCESS_FILE="$WORK/access"; clear_stub
fixture 0 bash scripts/lauf.sh abschluss
if grep -q "access unset" "$STUB/xcodebuild.log" 2>/dev/null && ! grep -q "access set" "$STUB/xcodebuild.log"; then
    ok "17b an access file in the environment does not reach the final run"; else fail "17b an access file in the environment does not reach the final run"; fi
unset MAER_SERVER_ACCESS_FILE

# 18. A foreign booted simulator makes the run wait; it starts once the foreign one is off,
# and stops with its name when it stays on.
clear_stub; touch "$STUB/booted-foreign"
( sleep 2; rm -f "$STUB/booted-foreign" ) &
bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1; rc=$?
waited=$rc
clear_stub; touch "$STUB/booted-foreign"
out="$(LAUF_WARTE_S=2 bash scripts/lauf.sh auswahl --basis "$BASE" 2>&1)"; rc=$?
rm -f "$STUB/booted-foreign"
if [ $waited = 0 ] && [ $rc -ne 0 ] && echo "$out" | grep -q "Fremder Sim" && [ ! -s "$STUB/xcodebuild.log" ]; then
    ok "18 a foreign simulator: wait, then start or stop with its name"; else fail "18 a foreign simulator: wait, then start or stop with its name" "waited=$waited $out"; fi

# 19. Every run without parallel testing, and the clones deleted afterwards.
clear_stub
fixture 0 bash scripts/lauf.sh auswahl --basis "$BASE"
if grep -q -- "-parallel-testing-enabled NO" "$STUB/xcodebuild.log" && grep -q "XCTestDevices delete all" "$STUB/simctl.log"; then
    ok "19 no parallel testing, clones deleted"; else fail "19 no parallel testing, clones deleted" "$(cat "$STUB/xcodebuild.log" "$STUB/simctl.log")"; fi

# The head of the slice carries a green final note from case 16.
# 20. A bare git push is refused and the message names the command.
out="$(git push origin HEAD:refs/heads/scheibe 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "scripts/lauf.sh push" && [ -z "$(git ls-remote origin refs/heads/scheibe)" ]; then
    ok "20 a bare push is refused"; else fail "20 a bare push is refused" "$out"; fi

# 21. push zweig without the note of a full run is refused, with it it passes.
git checkout -q -b ohne-vermerk
change Sources/Models/PlaybackSkip.swift "// no note" "A change without a run"
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
git checkout -q scheibe
out2="$(bash scripts/lauf.sh push zweig 2>&1)"; rc2=$?
if [ $rc -ne 0 ] && [ -z "$(git ls-remote origin refs/heads/ohne-vermerk)" ] && [ $rc2 = 0 ] \
    && [ "$(git ls-remote origin refs/heads/scheibe | cut -f1)" = "$(git rev-parse HEAD)" ] && git ls-remote origin | grep -q "refs/notes/lauf"; then
    ok "21 push zweig needs the note of a full run"; else fail "21 push zweig needs the note of a full run" "$out / $out2"; fi

# 22. push dev without the note at the commit is refused.
git checkout -q ohne-vermerk
out="$(bash scripts/lauf.sh push dev 2>&1)"; rc=$?
if [ $rc -ne 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$BASE" ] && echo "$out" | grep -q "Vermerk"; then ok "22 push dev needs the note"; else fail "22 push dev needs the note" "$out"; fi

# 23. push dev that is no fast forward is refused.
git checkout -q -b quer "$BASE"
git commit -q --no-verify --allow-empty -m "Elsewhere on dev"
# Setup only: another history on dev, pushed past the hooks.
git -c core.hooksPath=/dev/null push -q origin HEAD:refs/heads/dev 2>/dev/null
git checkout -q scheibe
out="$(bash scripts/lauf.sh push dev 2>&1)"; rc=$?
if [ $rc -ne 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$(git rev-parse quer)" ] && echo "$out" | grep -q "Vorspulen"; then
    ok "23 push dev that is no fast forward is refused"; else fail "23 push dev that is no fast forward is refused" "$out"; fi

# 24. push nachzug needs a note of the selection, push doku the note of the document suites.
git checkout -q -b nachzug-text scheibe
change Sources/Models/PlaybackSkip.swift "// text" "A text after the review"
out="$(bash scripts/lauf.sh push nachzug 2>&1)"; rc=$?
clear_stub; fixture 0 bash scripts/lauf.sh auswahl
out2="$(bash scripts/lauf.sh push nachzug 2>&1)"; rc2=$?
git checkout -q -b doku-text scheibe
change docs/a.md "a line" "A line in the documents"
out3="$(bash scripts/lauf.sh push doku 2>&1)"; rc3=$?
clear_stub; fixture 0 bash scripts/lauf.sh auswahl
out4="$(bash scripts/lauf.sh push doku 2>&1)"; rc4=$?
if [ $rc -ne 0 ] && [ $rc2 = 0 ] && [ $rc3 -ne 0 ] && [ $rc4 = 0 ]; then ok "24 nachzug and doku need their notes"; else fail "24 nachzug and doku need their notes" "$rc $rc2 $rc3 $rc4: $out / $out3"; fi

# 25. A commit of the slice whose message breaks the rules stops the push and is named.
git checkout -q -b regelbruch scheibe
change Sources/Models/PlaybackSkip.swift "// rule" "The $(python3 -I "$REAL/scripts/hooks/rules.py" rolle) session adds a line"
bad="$(git rev-parse --short HEAD)"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "$bad" && [ -z "$(git ls-remote origin refs/heads/regelbruch)" ]; then
    ok "25 a commit against the rules stops the push"; else fail "25 a commit against the rules stops the push" "$out"; fi

# 26. main, a tag and another remote are refused, also through the command.
git checkout -q scheibe
git tag -a v0 -m "A tag" 2>/dev/null
o1="$(LAUF_PUSH=1 git push origin HEAD:refs/heads/main 2>&1)"; r1=$?
o2="$(LAUF_PUSH=1 git push origin v0 2>&1)"; r2=$?
o3="$(LAUF_PUSH=1 git push codeberg HEAD:refs/heads/scheibe 2>&1)"; r3=$?
if [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ] && [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$BASE" ] \
    && [ -z "$(git ls-remote origin refs/tags/v0)" ] && [ -z "$(git ls-remote codeberg)" ]; then
    ok "26 main, tags and other remotes are refused"; else fail "26 main, tags and other remotes are refused" "$o1 / $o2 / $o3"; fi

# 27. A build file selects the full run.
reset_full=0
for path in Maer.xcodeproj/project.pbxproj Package.resolved Config/App.xcconfig Maer-Info.plist Maer.entitlements; do
    git checkout -q -B bau "$BASE"; mkdir -p "$(dirname "$path")"; change "$path" "// build" "Change $path"
    plan | grep -qx "voll" && reset_full=$((reset_full + 1))
done
git checkout -q scheibe
if [ $reset_full = 5 ]; then ok "27 build files select the full run"; else fail "27 build files select the full run" "$reset_full of 5"; fi

# 28. A deleted or renamed source file selects the tests naming its types at the base.
git checkout -q -B weg "$BASE"
git rm -q Sources/Models/Gone.swift && git commit -q --no-verify -m "Drop a type"
out="$(plan)"
git checkout -q -B umbenannt "$BASE"
git mv Sources/Models/Gone.swift Sources/Models/Went.swift && git commit -q --no-verify -m "Rename a file"
out2="$(plan)"
git checkout -q scheibe
if has "$out" "datei GoneTests" && has "$out2" "datei GoneTests"; then ok "28 deleted and renamed files select at the base"; else fail "28 deleted and renamed files select at the base" "$out / $out2"; fi

# 29. The final run runs on 27 and then on 18.6, never at once, and the note names both;
# a note with one runtime does not carry push zweig.
clear_stub
fixture 0 bash scripts/lauf.sh abschluss
starts="$(grep '^start' "$STUB/xcodebuild.log")"
first_end="$(grep '^end' "$STUB/xcodebuild.log" | head -1 | cut -d' ' -f2)"
second_start="$(echo "$starts" | sed -n 2p | cut -d' ' -f2)"
note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
git checkout -q -B eine-laufzeit scheibe
change Sources/Models/PlaybackSkip.swift "// one runtime" "A change with one runtime"
git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse HEAD^{tree})" HEAD
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
git checkout -q scheibe
if [ "$(echo "$starts" | wc -l | tr -d ' ')" = 2 ] && echo "$starts" | head -1 | grep -q "AAAA2700" && echo "$starts" | sed -n 2p | grep -q "BBBB1860" \
    && [ "$second_start" -ge "$first_end" ] && echo "$note" | grep -q "laufzeiten=27,18.6" && [ $rc -ne 0 ]; then
    ok "29 final run on 27 then 18.6, one runtime is not enough"; else fail "29 final run on 27 then 18.6, one runtime is not enough" "$starts / $note / $out"; fi

# 30. The note holds only while the head has not moved on: a later commit, or a note
# copied onto a commit with other content, does not carry the push.
git checkout -q -B weiter scheibe
change Sources/Models/PlaybackSkip.swift "// later" "A commit after the run"
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse scheibe^{tree})" HEAD
out2="$(bash scripts/lauf.sh push zweig 2>&1)"; rc2=$?
git checkout -q scheibe
if [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && [ -z "$(git ls-remote origin refs/heads/weiter)" ] \
    && echo "$out" | grep -q "Vermerk" && echo "$out2" | grep -q "Inhalt"; then
    ok "30 the note is bound to the content of the head"; else fail "30 the note is bound to the content of the head" "$out / $out2"; fi

# 31. No rewriting on any branch: --force, --force-with-lease and a push that is no
# fast forward are refused, also through the command.
git checkout -q -B scheibe-neu "$BASE"
change Sources/Models/PlaybackSkip.swift "// other" "Another history"
o1="$(LAUF_PUSH=1 git push --force origin HEAD:refs/heads/scheibe 2>&1)"; r1=$?
o2="$(LAUF_PUSH=1 git push --force-with-lease origin HEAD:refs/heads/scheibe 2>&1)"; r2=$?
o3="$(bash scripts/lauf.sh push zweig --force 2>&1)"; r3=$?
git checkout -q scheibe
if [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ] && [ "$(git ls-remote origin refs/heads/scheibe | cut -f1)" = "$(git rev-parse scheibe)" ]; then
    ok "31 no rewriting on any branch"; else fail "31 no rewriting on any branch" "$o1 / $o2 / $o3"; fi

# 32. A change only at a brace or at whitespace still selects: a test file
# selects itself, a source file the tests naming its types.
git checkout -q -B klammer "$BASE"
printf 'struct SoundCurveTests\n{\n    @Test func one() {}\n}\n' > MaerTests/SoundCurveTests.swift
printf 'enum PlaybackSkip {\n}\n' > Sources/Models/PlaybackSkip.swift
git add -A && git commit -q --no-verify -m "Move two braces"
out="$(plan)"
git checkout -q scheibe
if has "$out" "datei SoundCurveTests" && has "$out" "datei PlaybackSkipTests"; then
    ok "32 a brace or whitespace alone still selects"; else fail "32 a brace or whitespace alone still selects" "$out"; fi

# 33. Every simulator of a run sends its sound and microphone to the silent
# device, and the final run writes that after the erase, which clears it.
clear_stub; rm -rf "$LAUF_SIM_DEVICES"; forget_marks
fixture 0 bash scripts/lauf.sh abschluss
quiet=0
for udid in AAAA2700-0000-0000-0000-000000000000 BBBB1860-0000-0000-0000-000000000000; do
    f="$LAUF_SIM_DEVICES/$udid/data/var/run/com.apple.coresimulator.audio.plist"
    [ -f "$f" ] && [ "$(plutil -extract sim_output_device_uid raw "$f" 2>/dev/null)" = "$LAUF_STILLES_GERAET" ] \
        && [ "$(plutil -extract sim_input_device_uid raw "$f" 2>/dev/null)" = "$LAUF_STILLES_GERAET" ] \
        && [ "$(plutil -extract useHostDefaultOutputDevice raw "$f" 2>/dev/null)" = false ] && quiet=$((quiet + 1))
done
# The erase of the stub clears the data of the device, as the real one does;
# xcodebuild notes at its start whether the device it runs on is silent.
if [ $quiet = 2 ] && [ "$(grep -c '^silent yes' "$STUB/xcodebuild.log")" = 2 ] && ! grep -q '^silent no' "$STUB/xcodebuild.log"; then
    ok "33 the simulators are silent, written after the erase"; else fail "33 the simulators are silent, written after the erase" "quiet=$quiet $(grep '^silent' "$STUB/xcodebuild.log" 2>/dev/null)"; fi
clear_stub
fixture 0 bash scripts/lauf.sh auswahl --basis "$BASE"
if grep -q '^silent yes' "$STUB/xcodebuild.log"; then ok "33b the selection runs on a silent simulator as well"; else fail "33b the selection runs on a silent simulator as well" "$(grep '^silent' "$STUB/xcodebuild.log")"; fi

# The lowering of the simulator. A stand-in for launchd_sim of one udid is a
# process named like it with two children; nice is read from the processes.
fake_sim() {
    bash -c 'exec -a "launchd_sim /devices/'"$1"'/data/var/run/launchd_bootstrap.plist" bash -c "sleep 120 & sleep 120 & wait"' >/dev/null 2>&1 &
    local pid=$!
    FAKES="$FAKES $pid"
    sleep 0.3
    echo "$pid"
}
tree_of() { echo "$1"; pgrep -P "$1"; }
nice_of() { ps -o ni= -p "$1" 2>/dev/null | tr -d ' '; }
all_at() {
    local want="$1" p; shift
    for p in "$@"; do [ "$(nice_of "$p")" = "$want" ] || return 1; done
}
end_fakes() {
    local p
    for p in $FAKES; do pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; done
    FAKES=""
}
trap 'end_fakes; rm -rf "$WORK"' EXIT

# 34. While a selection runs, launchd_sim of its udid and its children go to nice 10, as xcodebuild.
clear_stub
sim="$(fake_sim "$WORK_SIM")"; FAKES="$FAKES $sim"; procs="$(tree_of "$sim")"
fixture 0 env LAUF_STUB_SLEEP=3 bash scripts/lauf.sh auswahl --basis "$BASE"
if [ "$(echo "$procs" | wc -l | tr -d ' ')" = 3 ] && all_at 10 $procs; then
    ok "34 the simulator of the run is lowered to nice 10"; else fail "34 the simulator of the run is lowered to nice 10" "$(for p in $procs; do echo "$p $(nice_of "$p")"; done)"; fi
end_fakes

# 35. The final run lowers both of its simulators.
clear_stub
a="$(fake_sim "$SIM27")"; b="$(fake_sim "$SIM18")"; FAKES="$FAKES $a $b"
procs="$(tree_of "$a"; tree_of "$b")"
fixture 0 env LAUF_STUB_SLEEP=3 bash scripts/lauf.sh abschluss
if all_at 10 $procs; then ok "35 the final run lowers both simulators"; else fail "35 the final run lowers both simulators" "$(for p in $procs; do echo "$p $(nice_of "$p")"; done)"; fi
end_fakes

# 36. A simulator that boots after the start is lowered at the next tick.
clear_stub; rm -f "$WORK/late"
( sleep 1; fake_sim "$WORK_SIM" > "$WORK/late" ) &
fixture 0 env LAUF_STUB_SLEEP=4 bash scripts/lauf.sh auswahl --basis "$BASE"
late="$(cat "$WORK/late" 2>/dev/null)"; FAKES="$FAKES $late"
if [ -n "$late" ] && all_at 10 $(tree_of "$late"); then
    ok "36 a simulator booting late is lowered"; else fail "36 a simulator booting late is lowered" "late=$late $(nice_of "$late")"; fi
end_fakes

# 37. Only the run's own udid: launchd_sim of another udid keeps its nice.
clear_stub
own="$(fake_sim "$WORK_SIM")"; other="$(fake_sim FFFF0000-0000-0000-0000-000000000000)"; FAKES="$FAKES $own $other"
before="$(nice_of "$other")"
fixture 0 env LAUF_STUB_SLEEP=3 bash scripts/lauf.sh auswahl --basis "$BASE"
if [ "$(nice_of "$own")" = 10 ] && all_at "$before" $(tree_of "$other"); then
    ok "37 a simulator of another udid stays"; else fail "37 a simulator of another udid stays" "own=$(nice_of "$own") other=$(nice_of "$other") before=$before"; fi
end_fakes

#=== Teil 2
# 38. After the run, green, red or ended by TERM, no lowering goes on: a
# simulator booting afterwards keeps its nice.
after_run() {
    local late p before
    late="$(fake_sim "$WORK_SIM")"; FAKES="$FAKES $late"; before="$(nice_of "$late")"
    sleep 3
    for p in $(tree_of "$late"); do [ "$(nice_of "$p")" = "$before" ] || return 1; done
    return 0
}
clear_stub
fixture 0 env LAUF_STUB_SLEEP=1 bash scripts/lauf.sh auswahl --basis "$BASE"
green_ok=0; after_run && green_ok=1; end_fakes
clear_stub; touch "$STUB/red"
# reason: the head of scheibe carries code, where lauf.sh writes no red note;
# the red end in the log of the stub says the run reached the tests.
fixture red-run env LAUF_STUB_SLEEP=1 bash scripts/lauf.sh auswahl --basis "$BASE"
red_ok=0; after_run && red_ok=1; end_fakes
clear_stub
# reason: started in the background and ended by the case, which reads what the run left.
LAUF_STUB_SLEEP=5 bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1 &
run=$!; sleep 2; kill -TERM "$run"; wait "$run" 2>/dev/null
term_ok=0; after_run && term_ok=1; end_fakes
if [ $green_ok = 1 ] && [ $red_ok = 1 ] && [ $term_ok = 1 ]; then
    ok "38 no lowering after the run, green, red or ended"; else fail "38 no lowering after the run, green, red or ended" "green=$green_ok red=$red_ok term=$term_ok"; fi

# 39. The lowering never raises and touches nothing outside the tree of
# launchd_sim of that udid: a child already at 20 stays at 20, the window of
# the simulator and xcodebuild keep theirs.
clear_stub
sim="$(fake_sim "$WORK_SIM")"; FAKES="$FAKES $sim"; kid="$(pgrep -P "$sim" | head -1)"; renice 20 -p "$kid" >/dev/null
bash -c 'exec -a "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator" sleep 120' >/dev/null 2>&1 &
window=$!; disown "$window"; FAKES="$FAKES $window"; sleep 0.3
window_before="$(nice_of "$window")"
fixture 0 env LAUF_STUB_SLEEP=3 bash scripts/lauf.sh auswahl --basis "$BASE"
if [ "$(nice_of "$kid")" = 20 ] && [ "$(nice_of "$sim")" = 10 ] && [ "$(nice_of "$window")" = "$window_before" ] \
    && ! grep -qE "^nice (19|20)$" "$STUB/xcodebuild.log"; then
    ok "39 never raises, nothing outside the tree"; else fail "39 never raises, nothing outside the tree" "kid=$(nice_of "$kid") sim=$(nice_of "$sim") window=$(nice_of "$window")/$window_before $(grep '^nice' "$STUB/xcodebuild.log")"; fi
end_fakes

# 40. No run waits for a quiet machine, before the start or after a boot, and
# none stops for it: with the CPU and the memory taken and the load far over
# the cores the full and the final run begin at once, say what they measured,
# once, and the note carries it (the split run: 193): free CPU, free memory and the load
# at the start and at the end, with a dot.
full_load() { echo 3 > "$STUB/idle"; echo 4 > "$STUB/mem"; echo 180,00 > "$STUB/load"; }
loud=""
for kind in voll abschluss; do
    clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
    full_load
    out="$(LAUF_WARTE_S=0 bash scripts/lauf.sh $kind 2>&1)"; rc=$?
    note="$(git notes --ref=lauf show HEAD 2>/dev/null | tail -1)"
    [ $rc = 0 ] && [ "$(echo "$out" | grep -cF "$LOUD_SAID")" = 1 ] && [ "$(wc -l < "$STUB/top.log" | tr -d ' ')" = 1 ] \
        && ! echo "$out" | grep -q "laut" && echo "$note" | grep -qF "$LOUD_NOTE" || loud="$loud [$kind rc=$rc note=$note $(echo "$out" | tail -3)]"
done
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
if [ -z "$loud" ]; then
    ok "40 a run under full load begins at once and names the load"; else fail "40 a run under full load begins at once and names the load" "$loud"; fi

# The final run resets the app instead of erasing the simulator.
group_dir() { echo "$LAUF_SIM_DEVICES/$1/data/Containers/Shared/AppGroup/$2"; }
make_group() {
    local dir; dir="$(group_dir "$1" "$2")"; mkdir -p "$dir/Library/Preferences"
    plutil -create xml1 "$dir/.com.apple.mobile_container_manager.metadata.plist"
    plutil -replace MCMMetadataIdentifier -string "$3" "$dir/.com.apple.mobile_container_manager.metadata.plist"
    echo data > "$dir/Library/Preferences/$3.plist"; echo data > "$dir/shared.json"
}
in_order() { python3 -c "
import sys
log = open(sys.argv[1]).read().splitlines()
pos = 0
for want in sys.argv[2:]:
    while pos < len(log) and want not in log[pos]: pos += 1
    if pos == len(log): sys.exit(1)
    pos += 1" "$@"
}

# 41. A simulator the script knows: no erase; uninstall, privacy reset and
# keychain reset in that order, then silent, then the tests; on 27 and on 18.6.
clear_stub; forget_marks
fixture 0 bash scripts/lauf.sh abschluss
clear_stub
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc=$?
order=1
for u in $SIM27 $SIM18; do
    in_order "$STUB/simctl.log" "uninstall $u fm.maer.app" "privacy $u reset all fm.maer.app" "keychain $u reset" || order=0
done
if [ $rc = 0 ] && ! grep -q "^erase" "$STUB/simctl.log" && [ $order = 1 ] \
    && [ "$(grep -c '^silent yes' "$STUB/xcodebuild.log")" = 2 ]; then
    ok "41 a known simulator is reset, not erased"; else fail "41 a known simulator is reset, not erased" "rc=$rc order=$order $(cat "$STUB/simctl.log")"; fi

# 42. Erased only when the mark is missing or names another runtime; the mark
# is written after the erase, and the sound is silent after it.
clear_stub; forget_marks
fixture 0 bash scripts/lauf.sh abschluss
new_erased="$(grep -c '^erase' "$STUB/simctl.log")"
marks="$(ls "$DEV"/bau/*/stand 2>/dev/null | wc -l | tr -d ' ')"
clear_stub; touch "$STUB/moved"
fixture 0 bash scripts/lauf.sh abschluss
moved_27="$(grep -c "^erase $SIM27" "$STUB/simctl.log")"; moved_18="$(grep -c "^erase $SIM18" "$STUB/simctl.log")"
silent="$(grep -c '^silent yes' "$STUB/xcodebuild.log")"
if [ "$new_erased" = 2 ] && [ "$marks" = 2 ] && [ "$moved_27" = 0 ] && [ "$moved_18" = 1 ] && [ "$silent" = 2 ]; then
    ok "42 erased only when new or moved to another runtime"; else fail "42 erased only when new or moved to another runtime" "new=$new_erased marks=$marks moved27=$moved_27 moved18=$moved_18 silent=$silent"; fi

# 43. The container of the app group is emptied, its metadata stays, and the
# container of another group stays as it is.
clear_stub
make_group $SIM27 G1 group.fm.maer.app; make_group $SIM27 G2 group.other.app
fixture 0 bash scripts/lauf.sh abschluss
mine="$(group_dir $SIM27 G1)"; other="$(group_dir $SIM27 G2)"
if [ -f "$mine/.com.apple.mobile_container_manager.metadata.plist" ] \
    && [ -z "$(find "$mine" -mindepth 1 ! -name .com.apple.mobile_container_manager.metadata.plist | head -1)" ] \
    && [ -f "$other/shared.json" ] && [ -f "$other/Library/Preferences/group.other.app.plist" ]; then
    ok "43 the app group is emptied, another group stays"; else fail "43 the app group is emptied, another group stays" "$(find "$mine" "$other" -type f)"; fi

# 44. A failing reset stops the run: no tests, no note.
fails=0
for f in privacy-fails keychain-fails; do
    clear_stub; touch "$STUB/$f"; git notes --ref=lauf remove HEAD >/dev/null 2>&1
    bash scripts/lauf.sh abschluss >/dev/null 2>&1 && fails=$((fails + 1))
    grep -q '^start' "$STUB/xcodebuild.log" 2>/dev/null && fails=$((fails + 1))
    git notes --ref=lauf show HEAD >/dev/null 2>&1 && fails=$((fails + 1))
done
if [ $fails = 0 ]; then ok "44 a failing reset stops the run"; else fail "44 a failing reset stops the run" "fails=$fails"; fi

# 45. The selection and the full run neither uninstall nor erase nor reset.
clear_stub
fixture 0 bash scripts/lauf.sh auswahl --basis "$BASE"
fixture 0 bash scripts/lauf.sh voll
if ! grep -qE "^(uninstall|erase|keychain|privacy)" "$STUB/simctl.log"; then
    ok "45 selection and full run reset nothing"; else fail "45 selection and full run reset nothing" "$(cat "$STUB/simctl.log")"; fi

# 46. Every bundle of the app goes, the runner of the UI tests as well; a
# bundle of the system stays.
clear_stub
fixture 0 bash scripts/lauf.sh abschluss
gone=1
for u in $SIM27 $SIM18; do
    grep -qx "uninstall $u fm.maer.app" "$STUB/simctl.log" || gone=0
    grep -qx "uninstall $u fm.maer.app.uitests.xctrunner" "$STUB/simctl.log" || gone=0
done
if [ $gone = 1 ] && ! grep -q "uninstall .* com.apple" "$STUB/simctl.log"; then
    ok "46 every bundle of the app goes, none of the system"; else fail "46 every bundle of the app goes, none of the system" "$(grep uninstall "$STUB/simctl.log")"; fi

# 47. An uninstall that answers 0 but leaves the bundle is not believed: the
# reset asks listapps again and uninstalls once more; a bundle that stays
# stops the run without tests or note.
clear_stub; touch "$STUB/sticky"
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc_sticky=$?
twice="$(grep -cx "uninstall $SIM18 fm.maer.app" "$STUB/simctl.log")"
ran="$(grep -c '^start' "$STUB/xcodebuild.log" 2>/dev/null)"
clear_stub; touch "$STUB/stuck"; git notes --ref=lauf remove HEAD >/dev/null 2>&1
out="$(bash scripts/lauf.sh abschluss 2>&1)"; rc_stuck=$?
if [ $rc_sticky = 0 ] && [ "$twice" = 2 ] && [ "$ran" = 2 ] && [ $rc_stuck -ne 0 ] && ! grep -q '^start' "$STUB/xcodebuild.log" 2>/dev/null \
    && ! git notes --ref=lauf show HEAD >/dev/null 2>&1 && echo "$out" | grep -q "fm.maer.app"; then
    ok "47 a bundle left after uninstall is caught"; else fail "47 a bundle left after uninstall is caught" "sticky rc=$rc_sticky twice=$twice ran=$ran / stuck rc=$rc_stuck $out"; fi

# 48. A list of apps that cannot be read is not an empty list: the run stops
# without tests or note.
clear_stub; touch "$STUB/listapps-fails"; git notes --ref=lauf remove HEAD >/dev/null 2>&1
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc=$?
if [ $rc -ne 0 ] && ! grep -q '^start' "$STUB/xcodebuild.log" 2>/dev/null && ! git notes --ref=lauf show HEAD >/dev/null 2>&1; then
    ok "48 an unreadable list of apps stops the run"; else fail "48 an unreadable list of apps stops the run" "rc=$rc"; fi

#=== Teil 3
# The release: a tag, and main with it, only through lauf.sh release. An
# archive of the organizer is a folder with the version and build of the app
# and the GitSHA in the plist of the app.
make_archive() {
    local dir="$LAUF_ARCHIVE/2026-11-16/Maer $1 ($2).xcarchive"
    mkdir -p "$dir/Products/Applications/Maer.app"
    plutil -create xml1 "$dir/Info.plist"
    plutil -insert ApplicationProperties -dictionary "$dir/Info.plist"
    plutil -insert ApplicationProperties.CFBundleShortVersionString -string "$1" "$dir/Info.plist"
    plutil -insert ApplicationProperties.CFBundleVersion -string "$2" "$dir/Info.plist"
    plutil -create xml1 "$dir/Products/Applications/Maer.app/Info.plist"
    plutil -insert GitSHA -string "$3" "$dir/Products/Applications/Maer.app/Info.plist"
    printf '%s\n' "${4:-0000 T _main}" > "$dir/Products/Applications/Maer.app/Maer"
}
remote_ref() { git ls-remote origin "$1" | cut -f1; }
#=== Teil 3 4
# The branch of the first cases, with its red witness and its final run.
git checkout -q -b scheibe
change MaerTests/PlaybackSkipTests.swift "// the witness of the slice" "The witness of the slice"
clear_stub; touch "$STUB/red"; fixture red bash scripts/lauf.sh auswahl --basis "$BASE"
change Sources/Models/PlaybackSkip.swift "// slice" "A change of the slice"
clear_stub; forget_marks; fixture 0 bash scripts/lauf.sh abschluss
#=== Teil 3 4 6
# A commit on dev with the note of the final run, pushed; and one without a note.
clear_stub; forget_marks; rm -rf "$LAUF_ARCHIVE"
git checkout -q -B dev origin/dev
# The change goes out in the order of R8: a red test commit, noted, before it.
change MaerTests/PlaybackSkipTests.swift "// the witness of the release" "A witness of the release"
touch "$STUB/red"; fixture red bash scripts/lauf.sh auswahl --basis "$(git rev-parse origin/dev)"
clear_stub
change Sources/Models/PlaybackSkip.swift "// release" "A change that goes out"
fixture 0 bash scripts/lauf.sh abschluss
fixture_out="$(bash scripts/lauf.sh push dev 2>&1)"; fixture_rc=$?
REL="$(git rev-parse HEAD)"; REL8="${REL:0:8}"
doc_note "$REL"
fixture_dev="$(remote_ref refs/heads/dev)"

#=== Teil 3
# 102. The fixture of the release pushes its noted commit through lauf.sh
# push dev itself, not through the raw push after it.
if [ $fixture_rc = 0 ] && [ "$fixture_dev" = "$REL" ]; then
    ok "102 the fixture of the release goes through push dev"; else fail "102 the fixture of the release goes through push dev" "rc=$fixture_rc dev=${fixture_dev:0:8} rel=$REL8 $fixture_out"; fi
#=== Teil 3 4 6
change Sources/Models/PlaybackSkip.swift "// unnoted" "A change without a final run"
git push -q --no-verify origin HEAD:refs/heads/dev >/dev/null 2>&1
BARE="$(git rev-parse HEAD)"; DEV_NOW="$BARE"
#=== Teil 3 4
git checkout -q scheibe
main_before="$(remote_ref refs/heads/main)"
on_dev=0; [ "$(remote_ref refs/heads/dev)" = "$BARE" ] && git notes --ref=lauf show "$REL" >/dev/null 2>&1 && on_dev=1

#=== Teil 3
# 49. Without an archive and without --sha the release stops.
out="$(bash scripts/lauf.sh release v9.1 91 2>&1)"; rc=$?
if [ $on_dev = 1 ] && [ $rc -ne 0 ] && echo "$out" | grep -q "Archiv" && [ -z "$(remote_ref refs/tags/v9.1)" ] && ! git rev-parse -q --verify refs/tags/v9.1 >/dev/null; then
    ok "49 no archive and no sha: no release"; else fail "49 no archive and no sha: no release" "on_dev=$on_dev rc=$rc $out"; fi

# 50. A sha that differs from the archive's GitSHA stops the release.
make_archive 9.1 91 "$REL8"
out="$(bash scripts/lauf.sh release v9.1 91 --sha "${BARE:0:8}" 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "GitSHA" && [ -z "$(remote_ref refs/tags/v9.1)" ]; then
    ok "50 a sha other than the archive's stops"; else fail "50 a sha other than the archive's stops" "rc=$rc $out"; fi

# 51. Without the note of the final run at the commit the release stops.
make_archive 9.2 92 "${BARE:0:8}"
out="$(bash scripts/lauf.sh release v9.2 92 2>&1)"; rc=$?
if [ $rc -ne 0 ] && [ -z "$(remote_ref refs/tags/v9.2)" ] && echo "$out" | grep -q "Vermerk"; then
    ok "51 no note of the final run: no release"; else fail "51 no note of the final run: no release" "rc=$rc $out"; fi

# 53. --main where main cannot move forward to the commit stops; nothing moves.
git push -q --no-verify origin "$BARE:refs/heads/main" >/dev/null 2>&1
out="$(bash scripts/lauf.sh release v9.1 91 --main 2>&1)"; rc=$?
ff_main="$(remote_ref refs/heads/main)"
git push -q --no-verify --force origin "$main_before:refs/heads/main" >/dev/null 2>&1
if [ $rc -ne 0 ] && echo "$out" | grep -q "Vorspulen" && [ "$ff_main" = "$BARE" ] && [ -z "$(remote_ref refs/tags/v9.1)" ]; then
    ok "53 main only forward"; else fail "53 main only forward" "rc=$rc main=$ff_main $out"; fi

# 54. Green: the tag, annotated, at the commit on origin; main with it; codeberg untouched.
out="$(bash scripts/lauf.sh release v9.1 91 --main 2>&1)"; rc=$?
tag_commit="$(git rev-parse -q --verify "refs/tags/v9.1^{commit}" 2>/dev/null)"
if [ $rc = 0 ] && [ "$tag_commit" = "$REL" ] && [ "$(git cat-file -t refs/tags/v9.1 2>/dev/null)" = tag ] \
    && [ "$(git ls-remote origin 'refs/tags/v9.1^{}' | cut -f1)" = "$REL" ] && [ "$(remote_ref refs/heads/main)" = "$REL" ] \
    && [ -z "$(git ls-remote codeberg)" ]; then
    ok "54 the release sets the tag and main, on origin only"; else fail "54 the release sets the tag and main, on origin only" "rc=$rc tag=$tag_commit main=$(remote_ref refs/heads/main) $out"; fi

# 52. A tag that is there already, locally or on origin, stops.
out="$(bash scripts/lauf.sh release v9.1 91 2>&1)"; rc=$?
git tag -a v9.3 "$REL" -m "Local only" 2>/dev/null; make_archive 9.3 93 "$REL8"
out2="$(bash scripts/lauf.sh release v9.3 93 2>&1)"; rc2=$?
git tag -d v9.3 >/dev/null 2>&1
if [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && echo "$out" | grep -q "Tag" && echo "$out2" | grep -q "Tag" && [ -z "$(remote_ref refs/tags/v9.3)" ]; then
    ok "52 a tag that is there already stops"; else fail "52 a tag that is there already stops" "rc=$rc rc2=$rc2 $out / $out2"; fi

# 55. The hook: a tag or main with LAUF_PUSH=1 but without LAUF_RELEASE, with the
# LAUF_RELEASE of another tag, or main to another commit than the tag's: refused.
git tag -a v9.4 "$REL" -m "Witness" 2>/dev/null
o1="$(LAUF_PUSH=1 git push origin refs/tags/v9.4 2>&1)"; r1=$?
o2="$(LAUF_PUSH=1 LAUF_RELEASE=v9.1 git push origin refs/tags/v9.4 2>&1)"; r2=$?
o3="$(LAUF_PUSH=1 LAUF_RELEASE=v9.4 git push origin "$BARE:refs/heads/main" 2>&1)"; r3=$?
o4="$(LAUF_PUSH=1 git push origin "$BARE:refs/heads/main" 2>&1)"; r4=$?
git tag -d v9.4 >/dev/null 2>&1
if [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ] && [ $r4 -ne 0 ] && [ -z "$(remote_ref refs/tags/v9.4)" ] \
    && [ "$(remote_ref refs/heads/main)" = "$REL" ]; then
    ok "55 the hook lets a tag and main through only for the release"; else fail "55 the hook lets a tag and main through only for the release" "$r1 $r2 $r3 $r4"; fi

# 56. A commit that is not on origin/dev stops.
change Sources/Models/PlaybackSkip.swift "// local" "A local commit"
fixture 0 bash scripts/lauf.sh abschluss
LOCAL="$(git rev-parse HEAD)"; make_archive 9.5 95 "${LOCAL:0:8}"
out="$(bash scripts/lauf.sh release v9.5 95 2>&1)"; rc=$?
git reset -q --hard HEAD~1
if [ $rc -ne 0 ] && [ -z "$(remote_ref refs/tags/v9.5)" ] && echo "$out" | grep -q "origin/dev"; then
    ok "56 a commit not on origin/dev: no release"; else fail "56 a commit not on origin/dev: no release" "rc=$rc $out"; fi

#=== Teil 3 6
# 57. A commit from before the script (it does not hold scripts/lauf.sh, and
# it lies before the commit of dev the script grew from) needs no note; the
# GitSHA of its archive is still the rule. A separate throwaway repository:
# the old commit, then the script added on dev.
OLDREPO="$DEV/old-repo"
git init -q --bare "$WORK/old-origin.git"
git init -q -b dev "$OLDREPO"
(
    cd "$OLDREPO" || exit 2
    git config user.name lzs; git config user.email 352619651+maer-lzs@users.noreply.github.com
    printf 'struct Old {}\n' > Old.swift
    git add -A && git commit -q --no-verify -m "A commit from before the script"
    git remote add origin "$WORK/old-origin.git"
    git push -q --no-verify origin dev dev:main 2>/dev/null
    mkdir -p scripts && cp -R "$REAL/scripts/." scripts/
    git add -A && git commit -q --no-verify -m "The script arrives"
    git push -q --no-verify origin dev 2>/dev/null
    git config core.hooksPath "$OLDREPO/scripts/hooks"
)
OLD="$(git -C "$OLDREPO" rev-parse dev~1)"
#=== Teil 3
make_archive 9.6 96 "${OLD:0:8}"
out="$(cd "$OLDREPO" && bash scripts/lauf.sh release v9.6 96 --main 2>&1)"; rc=$?
make_archive 9.7 97 "$(git -C "$OLDREPO" rev-parse --short=8 dev)"
out2="$(cd "$OLDREPO" && bash scripts/lauf.sh release v9.7 97 2>&1)"; rc2=$?
if [ $rc = 0 ] && [ "$(git -C "$OLDREPO" ls-remote origin 'refs/tags/v9.6^{}' | cut -f1)" = "$OLD" ] \
    && [ $rc2 -ne 0 ] && echo "$out2" | grep -q "Vermerk" && [ -z "$(git -C "$OLDREPO" ls-remote origin refs/tags/v9.7)" ]; then
    ok "57 a commit from before the script needs no note, the next one does"; else fail "57 a commit from before the script needs no note, the next one does" "rc=$rc $out / rc2=$rc2 $out2"; fi

# R8: before the first commit that changes Sources/ stands a commit that
# changes only tests, red at the selection, with a note naming its red cases.
r8_branch() { git checkout -q -B "$1" origin/dev; }
r8_test() { change MaerTests/PlaybackSkipTests.swift "// $1" "A witness: $1"; }
r8_code() { change Sources/Models/PlaybackSkip.swift "// $1" "A change: $1"; }
r8_green() { clear_stub; fixture 0 bash scripts/lauf.sh abschluss; }

# 58. Code before any test commit: push zweig and the hook refuse, and say so.
r8_branch r8-code; r8_code "first"; r8_test "after"; r8_green
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
out2="$(LAUF_PUSH=1 git push origin HEAD:refs/heads/r8-code 2>&1)"; rc2=$?
if [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && echo "$out" | grep -q "kein Test-Commit vor dem Code" && [ -z "$(remote_ref refs/heads/r8-code)" ]; then
    ok "58 code before a test commit is refused"; else fail "58 code before a test commit is refused" "rc=$rc rc2=$rc2 $out / $out2"; fi

# 59. A test commit without the note of a red selection: refused, and said so.
r8_branch r8-ohne; r8_test "unproven"; r8_code "then"; r8_green
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "kein roter Vermerk" && [ -z "$(remote_ref refs/heads/r8-ohne)" ]; then
    ok "59 a test commit without a red note is refused"; else fail "59 a test commit without a red note is refused" "rc=$rc $out"; fi

# 60. The right order: the selection at the test commit is red and notes the
# red cases; the code follows; the head is green; the push goes through.
r8_branch r8-recht; r8_test "proven"
clear_stub; touch "$STUB/red"; bash scripts/lauf.sh auswahl --basis "$(git rev-parse origin/dev)" >/dev/null 2>&1; red_rc=$?
red_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
r8_code "builds"; r8_green
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
if [ $red_rc -ne 0 ] && echo "$red_note" | grep -q "art=rot" && echo "$red_note" | grep -q "the row keeps four buttons" \
    && [ $rc = 0 ] && [ -n "$(remote_ref refs/heads/r8-recht)" ]; then
    ok "60 a red test commit before the code lets the push through"; else fail "60 a red test commit before the code lets the push through" "red_rc=$red_rc note=$red_note rc=$rc $out"; fi

# 61. A branch of form (form-) needs no test commit before its code.
r8_branch form-farbe; r8_code "a colour"; r8_green
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
if [ $rc = 0 ] && [ -n "$(remote_ref refs/heads/form-farbe)" ]; then
    ok "61 a branch of form passes without a test commit"; else fail "61 a branch of form passes without a test commit" "rc=$rc $out"; fi
git checkout -q scheibe

# B8: "does it flake?" asks one case many times in one run, and a few cold
# runs besides, because some failures show only at a start.
# 62. wiederhole runs the case N times in one run, then three cold runs.
clear_stub
out="$(bash scripts/lauf.sh wiederhole PlannedQueueTests 300 2>&1)"; rc=$?
runs="$(grep -c '^start' "$STUB/xcodebuild.log" 2>/dev/null)"
first="$(grep '^start' "$STUB/xcodebuild.log" 2>/dev/null | head -1)"
if [ $rc = 0 ] && [ "$runs" = 4 ] && echo "$first" | grep -q -- "-test-iterations 300" \
    && echo "$first" | grep -q -- "-only-testing:MaerTests/PlannedQueueTests" && grep -q "^silent yes" "$STUB/xcodebuild.log"; then
    ok "62 a case repeated in one run, then three cold runs"; else fail "62 a case repeated in one run, then three cold runs" "rc=$rc runs=$runs $first $out"; fi

# 63. A flaking case is counted, not just called red: four of three hundred.
clear_stub; touch "$STUB/flaky"
out="$(bash scripts/lauf.sh wiederhole PlannedQueueTests 300 2>&1)"; rc=$?
rm -f "$STUB/flaky"
if [ $rc -ne 0 ] && echo "$out" | grep -q "rot 4 von 300"; then
    ok "63 a flaking case is counted"; else fail "63 a flaking case is counted" "rc=$rc $out"; fi

# 64. Without a case, or with a count of none, nothing runs.
clear_stub
bash scripts/lauf.sh wiederhole >/dev/null 2>&1; r1=$?
bash scripts/lauf.sh wiederhole PlannedQueueTests 0 >/dev/null 2>&1; r2=$?
if [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ ! -s "$STUB/xcodebuild.log" ]; then
    ok "64 no case, no count: nothing runs"; else fail "64 no case, no count: nothing runs" "$r1 $r2"; fi

# 65. R8 as agreed: a red commit may carry shells under Sources/ for a new
# function; the note of its red selection proves it, and the code follows.
r8_branch r8-huelle
printf 'struct Shell { func work() -> Int { 0 } }\n' > Sources/Models/Shell.swift
printf 'struct ShellTests {\n    @Test func one() {}\n    let s = Shell.self\n}\n' > MaerTests/ShellTests.swift
git add -A && git commit -q --no-verify -m "A witness with an empty shell of the new function"
clear_stub; touch "$STUB/red"; fixture red bash scripts/lauf.sh auswahl --basis "$(git rev-parse origin/dev)"
shell_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
printf 'struct Shell { func work() -> Int { 1 } }\n' > Sources/Models/Shell.swift
git add -A && git commit -q --no-verify -m "The function works"
r8_green
out="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
git checkout -q scheibe
if echo "$shell_note" | grep -q "art=rot" && [ $rc = 0 ] && [ -n "$(remote_ref refs/heads/r8-huelle)" ]; then
    ok "65 a red commit with shells under Sources proves the order"; else fail "65 a red commit with shells under Sources proves the order" "note=$shell_note rc=$rc $out"; fi

# 66. The release reads the symbols of the uploaded program: a name of a test
# hook stops it.
make_archive 9.8 98 "$REL8" '0000 T $s4Maer15PlayerViewModelC17_testPlansSettledyyYaF'
out="$(bash scripts/lauf.sh release v9.8 98 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "_test" && [ -z "$(remote_ref refs/tags/v9.8)" ] && ! git rev-parse -q --verify refs/tags/v9.8 >/dev/null; then
    ok "66 a test hook in the uploaded program stops the release"; else fail "66 a test hook in the uploaded program stops the release" "rc=$rc $out"; fi

# 67. The final run builds the release program and reads its symbols: a name
# of a test hook writes no note; a clean program lets the note be written.
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
echo '0000 T $s4Maer13StreamPlannerC12_testSettledyyYaF' > "$STUB/release-symbols"
out="$(bash scripts/lauf.sh abschluss 2>&1)"; rc=$?
hooked_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
built="$(grep -c '^release-build' "$STUB/xcodebuild.log")"
clear_stub
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc2=$?
if [ $rc -ne 0 ] && [ -z "$hooked_note" ] && echo "$out" | grep -q "_test" && [ "$built" = 1 ] && [ $rc2 = 0 ] \
    && git notes --ref=lauf show HEAD 2>/dev/null | grep -q "art=abschluss"; then
    ok "67 the final run reads the symbols of the release program"; else fail "67 the final run reads the symbols of the release program" "rc=$rc built=$built rc2=$rc2 $out"; fi

# 68. Without origin/dev the order of R8 is not measured: red, and said so.
git checkout -q r8-recht
kept_dev="$(git rev-parse origin/dev)"
git update-ref -d refs/remotes/origin/dev
out="$(bash scripts/lauf.sh r8 r8-recht HEAD 2>&1)"; rc=$?
git update-ref refs/remotes/origin/dev "$kept_dev"
git checkout -q scheibe
if [ $rc -ne 0 ] && echo "$out" | grep -q "nicht gemessen"; then
    ok "68 without origin/dev the order is not measured"; else fail "68 without origin/dev the order is not measured" "rc=$rc $out"; fi

# 69. The hook refuses a push whose ref moved after git measured it: the
# commit it checked is not the one that would land.
git checkout -q -B gewandert scheibe
measured="$(git rev-parse HEAD)"
change Sources/Models/PlaybackSkip.swift "// moved on" "A commit during the push"
out="$(printf 'refs/heads/gewandert %s refs/heads/gewandert %s\n' "$measured" 0000000000000000000000000000000000000000 \
    | LAUF_PUSH=1 bash scripts/hooks/pre-push origin "$WORK/origin.git" 2>&1)"; rc=$?
git checkout -q scheibe
if [ $rc -ne 0 ] && echo "$out" | grep -q "gewandert"; then
    ok "69 a ref that moved after the measure is refused"; else fail "69 a ref that moved after the measure is refused" "rc=$rc $out"; fi

# 70. lauf.sh push pushes the commit it checked by its sha, not by a name
# that can move: the hook sees the sha as the local ref.
clear_stub
git checkout -q r8-recht
change MaerTests/PlaybackSkipTests.swift "// fixed" "A witness line for the fixed push"
r8_green
LAUF_HOOK_LOG="$WORK/hook.log" bash scripts/lauf.sh push zweig >/dev/null 2>&1; rc=$?
line="$(grep "refs/heads/r8-recht" "$WORK/hook.log" 2>/dev/null | tail -1)"
git checkout -q scheibe
if [ $rc = 0 ] && [ "$(echo "$line" | cut -d' ' -f1)" = "$(echo "$line" | cut -d' ' -f2)" ] && [ -n "$line" ]; then
    ok "70 the push names the checked commit by its sha"; else fail "70 the push names the checked commit by its sha" "rc=$rc line=$line"; fi

# 71. A run ended by TERM ends its xcodebuild as well, also one that does not
# end on TERM.
clear_stub; touch "$STUB/stubborn"
# reason: started in the background and ended by the case, which reads what the run left.
LAUF_STUB_SLEEP=30 bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1 &
run=$!
sleep 3
kill -TERM "$run"; wait "$run" 2>/dev/null
sleep 1
left="$(pgrep -f "$STUB/xcodebuild" | head -3)"
[ -n "$left" ] && kill -KILL $left 2>/dev/null
rm -f "$STUB/stubborn"
if [ -z "$left" ]; then ok "71 TERM ends the xcodebuild of the run"; else fail "71 TERM ends the xcodebuild of the run" "left: $left"; fi

#=== Teil 4
# 72. A stripped program keeps the names of its fields as text: the release
# reads the text as well as the symbols.
make_archive 9.9 99 "$REL8" $'0000 T _main\n_testFeedFetcher'
out="$(bash scripts/lauf.sh release v9.9 99 2>&1)"; rc=$?
if [ $rc -ne 0 ] && echo "$out" | grep -q "_testFeedFetcher" && [ -z "$(remote_ref refs/tags/v9.9)" ]; then
    ok "72 a test hook only in the text of the program stops the release"; else fail "72 a test hook only in the text of the program stops the release" "rc=$rc $out"; fi

# 73. A seam named testXxx, without the underscore, is a test hook as well:
# release and the final run stop on it.
make_archive 9.10 910 "$REL8" '0000 T $s4Maer14FileDownloaderC12testSetClockyyF'
out="$(bash scripts/lauf.sh release v9.10 910 2>&1)"; rc=$?
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
echo '0000 T $s4Maer14FileDownloaderC10testPassesSivg' > "$STUB/release-symbols"
out2="$(bash scripts/lauf.sh abschluss 2>&1)"; rc2=$?
noted="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub
if [ $rc -ne 0 ] && echo "$out" | grep -q "testSetClock" && [ -z "$(remote_ref refs/tags/v9.10)" ] \
    && [ $rc2 -ne 0 ] && echo "$out2" | grep -q "testPasses" && [ -z "$noted" ]; then
    ok "73 a seam without the underscore stops release and final run"; else fail "73 a seam without the underscore stops release and final run" "rc=$rc rc2=$rc2 $out / $out2"; fi

# 74. A name of the product that begins with test is on the list with its
# reason and does not stop; an entry of the list without a reason does.
make_archive 9.11 911 "$REL8" '0000 T Maer.APIClient.testConnection() async throws'
out="$(bash scripts/lauf.sh release v9.11 911 2>&1)"; rc=$?
list="scripts/lauf/release-namen.txt"
kept="$(cat "$list" 2>/dev/null)"
printf 'testConnection\n' > "$list"
make_archive 9.12 912 "$REL8" '0000 T Maer.APIClient.testConnection() async throws'
out2="$(bash scripts/lauf.sh release v9.12 912 2>&1)"; rc2=$?
printf '%s\n' "$kept" > "$list"
if [ $rc = 0 ] && [ -n "$(remote_ref refs/tags/v9.11)" ] && [ $rc2 -ne 0 ] && echo "$out2" | grep -q "ohne Grund"; then
    ok "74 a product name on the list passes, an entry without a reason stops"; else fail "74 a product name on the list passes, an entry without a reason stops" "rc=$rc rc2=$rc2 $out / $out2"; fi

# 75. A red run keeps its log in the store as the evidence, and names the red
# cases, not lines that only carry the word error; a green run keeps none.
clear_stub; rm -f "$LAUF_ABLAGE"/rot-*.log; touch "$STUB/red"
out="$(bash scripts/lauf.sh auswahl --basis "$BASE" 2>&1)"
kept="$(ls "$LAUF_ABLAGE"/rot-*.log 2>/dev/null | head -1)"
clear_stub
fixture 0 bash scripts/lauf.sh auswahl --basis "$BASE"
after_green="$(ls "$LAUF_ABLAGE"/rot-*.log 2>/dev/null | wc -l | tr -d ' ')"
if [ -n "$kept" ] && grep -q "the row keeps four buttons" "$kept" && echo "$out" | grep -q "the row keeps four buttons" \
    && echo "$out" | grep -q "rot-" && [ "$after_green" = 1 ]; then
    ok "75 a red run keeps its log and names its red cases"; else fail "75 a red run keeps its log and names its red cases" "kept=$kept after_green=$after_green $out"; fi
rm -f "$LAUF_ABLAGE"/rot-*.log

# 76. A release program that Xcode did not link again, because no source
# changed, is current when the stamp beside it names the head; a stamp of
# another commit is not.
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
fixture 0 bash scripts/lauf.sh abschluss
git notes --ref=lauf remove HEAD >/dev/null 2>&1
sleep 1; touch "$STUB/keep-program"
out="$(bash scripts/lauf.sh abschluss 2>&1)"; rc=$?
kept_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
git notes --ref=lauf remove HEAD >/dev/null 2>&1
touch "$STUB/stale-stamp"
out2="$(bash scripts/lauf.sh abschluss 2>&1)"; rc2=$?
stale_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub
if [ $rc = 0 ] && echo "$kept_note" | grep -q "art=abschluss" && [ $rc2 -ne 0 ] && [ -z "$stale_note" ]; then
    ok "76 an unlinked program is current by the stamp of the head"; else fail "76 an unlinked program is current by the stamp of the head" "rc=$rc rc2=$rc2 $out / $out2"; fi

# 78. The final run shuts each simulator down after its run: the next
# simulator does not wait for it as a foreign one, and none stays booted.
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
out="$(LAUF_WARTE_S=2 bash scripts/lauf.sh abschluss 2>&1)"; rc=$?
left="$(cat "$STUB/booted" 2>/dev/null | grep -c .)"
clear_stub
if [ $rc = 0 ] && [ "$left" = 0 ] && ! echo "$out" | grep -q "fremder Simulator"; then
    ok "78 each simulator is shut down after its run"; else fail "78 each simulator is shut down after its run" "rc=$rc left=$left $out"; fi

# 79. No way out of the final run leaves its simulator booted: a reset that
# fails after the boot, and TERM or INT during the run. The next run would wait for it as a foreign one.
booted_after() { cat "$STUB/booted" 2>/dev/null | grep -c . ; }
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1; touch "$STUB/privacy-fails"
bash scripts/lauf.sh abschluss >/dev/null 2>&1; reset=$?; reset_left="$(booted_after)"
clear_stub
# reason: started in the background and ended by the case, which reads what the run left.
LAUF_STUB_SLEEP=20 bash scripts/lauf.sh abschluss >/dev/null 2>&1 &
run=$!; sleep 3; kill -TERM "$run"; wait "$run" 2>/dev/null; term_left="$(booted_after)"
clear_stub
# reason: started in the background and ended by the case, which reads what the run left.
LAUF_STUB_SLEEP=20 bash scripts/lauf.sh abschluss >/dev/null 2>&1 &
run=$!; sleep 3; kill -INT "$run"; wait "$run" 2>/dev/null; int_left="$(booted_after)"
pkill -f "$STUB/xcodebuild" 2>/dev/null
clear_stub
if [ $reset -ne 0 ] && [ "$reset_left" = 0 ] && [ "$term_left" = 0 ] && [ "$int_left" = 0 ]; then
    ok "79 no way out of the final run leaves a simulator booted"; else fail "79 no way out of the final run leaves a simulator booted" "reset=$reset/$reset_left term=$term_left int=$int_left"; fi

# 80. An entry of the list of product names in the underscore form names a
# test hook, not a product name: the read stops.
list="scripts/lauf/release-namen.txt"; kept="$(cat "$list")"
printf '%s\n_testFeedFetcher # a seam of the podcast subscriptions\n' "$kept" > "$list"
make_archive 9.13 913 "$REL8" '0000 T Maer.APIClient.testConnection() async throws'
out="$(bash scripts/lauf.sh release v9.13 913 2>&1)"; rc=$?
printf '%s\n' "$kept" > "$list"
if [ $rc -ne 0 ] && echo "$out" | grep -q "Unterstrich" && [ -z "$(remote_ref refs/tags/v9.13)" ]; then
    ok "80 an entry in the underscore form stops the read"; else fail "80 an entry in the underscore form stops the read" "rc=$rc $out"; fi

# 81. The journeys of a selection build into one folder of the run's build
# state, the same for every run, never a new temporary one: each of those
# stayed behind with its 1.3 GB.
clear_stub
printf 'printf %%s "$MAER_JOURNEY_DD" > "%s/journeys-dd"\n' "$WORK" > "$WORK/journeys-stub"
change Sources/Views/RowView.swift "// journeys" "A view for the journeys"
LAUF_JOURNEYS="sh $WORK/journeys-stub" bash scripts/lauf.sh auswahl --basis "$BASE" >/dev/null 2>&1; rc=$?
got="$(cat "$WORK/journeys-dd" 2>/dev/null)"
reset_base
if [ $rc = 0 ] && [ "$got" = "$LAUF_BAU/journeys" ]; then
    ok "81 the journeys build into one folder of the run's build state"; else fail "81 the journeys build into one folder of the run's build state" "rc=$rc folder=$got"; fi

# 82. lauf.sh aufraeumen deletes a branch on the server only when the whole
# branch lies in dev and no worktree holds it; without a name it shows which
# would go. dev, main, a branch with commits dev does not hold and a branch a
# worktree holds stay, also when the hook is asked past the script; a bare
# deletion stays refused.
clear_stub
back="$(git branch --show-current)"
git fetch -q origin
devsha="$(git rev-parse origin/dev)"
# Setup only: the branches on the server, pushed past the hooks.
git -c core.hooksPath=/dev/null push -q origin "$devsha:refs/heads/fertig" "$devsha:refs/heads/belegt" 2>/dev/null
git checkout -q -B offen "$devsha"
change Sources/Models/Lonely.swift "// open" "A change dev does not hold"
git -c core.hooksPath=/dev/null push -q origin HEAD:refs/heads/offen 2>/dev/null
git checkout -q "$back"
git branch -q -f belegt "$devsha"
git worktree add -q "$WORK/wt-belegt" belegt
on() { [ -n "$(git ls-remote origin "refs/heads/$1")" ]; }
o0="$(LAUF_PUSH=1 git push origin :refs/heads/fertig 2>&1)"; r0=$?
list="$(bash scripts/lauf.sh aufraeumen 2>&1)"
o1="$(bash scripts/lauf.sh aufraeumen offen 2>&1)"; r1=$?
o2="$(bash scripts/lauf.sh aufraeumen dev 2>&1)"; r2=$?
o3="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/heads/offen 2>&1)"; r3=$?
o4="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/heads/dev 2>&1)"; r4=$?
o5="$(bash scripts/lauf.sh aufraeumen belegt 2>&1)"; r5=$?
o6="$(bash scripts/lauf.sh aufraeumen fertig 2>&1)"; r6=$?
# reason: in the work folder of the testbed, which its trap deletes whole.
git worktree remove --force "$WORK/wt-belegt"
if [ $r0 -ne 0 ] && echo "$list" | grep -qx "lauf: geht: fertig (ohne eigenen Commit, steht auf dev)" && ! echo "$list" | grep -q "geht: offen" \
    && ! echo "$list" | grep -q "geht: belegt" && ! echo "$list" | grep -qE "geht: (dev|main)$" \
    && [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ] && [ $r4 -ne 0 ] && [ $r5 -ne 0 ] && [ $r6 -eq 0 ] \
    && on offen && on dev && on main && on belegt && ! on fertig; then
    ok "82 aufraeumen deletes only a branch that lies in dev"; else fail "82 aufraeumen deletes only a branch that lies in dev" "r=$r0$r1$r2$r3$r4$r5$r6 list=$list / $o1 / $o2 / $o3 / $o4 / $o5 / $o6"; fi

# 83. The list of aufraeumen tells a branch dev has gone past from one that
# stands on dev without a commit of its own, which may be a branch begun a
# moment ago: the first plain, the second marked. Both go only by name.
clear_stub
git fetch -q origin
devsha="$(git rev-parse origin/dev)"
git -c core.hooksPath=/dev/null push -q origin "$devsha~1:refs/heads/vorbei" "$devsha:refs/heads/frisch" 2>/dev/null
git fetch -q origin
list="$(bash scripts/lauf.sh aufraeumen 2>&1)"
git -c core.hooksPath=/dev/null push -q origin :refs/heads/vorbei :refs/heads/frisch 2>/dev/null
if echo "$list" | grep -qx "lauf: geht: vorbei" \
    && echo "$list" | grep -qx "lauf: geht: frisch (ohne eigenen Commit, steht auf dev)"; then
    ok "83 aufraeumen marks a branch without a commit of its own"; else fail "83 aufraeumen marks a branch without a commit of its own" "$list"; fi

# 84. With the switch of aufraeumen the hook still refuses to delete a tag,
# the notes and main, and a branch the server does not have is named as
# such, not as one holding commits dev does not hold.
clear_stub
git fetch -q origin
devsha="$(git rev-parse origin/dev)"
git -c core.hooksPath=/dev/null push -q origin "$devsha:refs/tags/haken-probe" "$devsha:refs/notes/haken-probe" 2>/dev/null
o1="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/tags/haken-probe 2>&1)"; r1=$?
o2="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/notes/haken-probe 2>&1)"; r2=$?
o3="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/heads/main 2>&1)"; r3=$?
o4="$(LAUF_PUSH=1 LAUF_AUFRAEUMEN=1 git push origin :refs/heads/nirgends 2>&1)"; r4=$?
tag_on="$(git ls-remote origin refs/tags/haken-probe)"
notes_on="$(git ls-remote origin refs/notes/haken-probe)"
git -c core.hooksPath=/dev/null push -q origin :refs/tags/haken-probe :refs/notes/haken-probe 2>/dev/null
if [ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ] && [ $r4 -ne 0 ] \
    && echo "$o1" | grep -q "kein Loeschen: refs/tags/haken-probe" && echo "$o2" | grep -q "kein Loeschen: refs/notes/haken-probe" \
    && echo "$o3" | grep -q "kein Loeschen: refs/heads/main" && echo "$o4" | grep -q "nirgends steht nicht am Server" \
    && [ -n "$tag_on" ] && [ -n "$notes_on" ] && on main; then
    ok "84 the switch of aufraeumen deletes no tag, no notes, no main"; else fail "84 the switch of aufraeumen deletes no tag, no notes, no main" "r=$r1$r2$r3$r4 / $o1 / $o2 / $o3 / $o4"; fi

# 85. top is asked for two samples, the second counts (the stub's first is
# loud), and they lie a second apart: the measurement holds no run up.
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
bash scripts/lauf.sh voll >/dev/null 2>&1; rc=$?
window="$(head -1 "$STUB/top.log" 2>/dev/null)"
note="$(git notes --ref=lauf show HEAD 2>/dev/null | tail -1)"
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
if [ $rc = 0 ] && echo " $window " | grep -qF " -l 2 " && echo " $window " | grep -qF " -s 1 " && echo "$note" | grep -qF "cpu_frei=80 speicher_frei=65"; then
    ok "85 the machine is measured in a second"; else fail "85 the machine is measured in a second" "rc=$rc window=$window note=$note"; fi

# 86. A secret interpolated into a string in the app is red: the deprecated
# overload of Secret warns with its own message, and the run stops on that
# message at a place under Sources/, in the test build and in the release
# build. The same message in a test file stays a warning (tests set a secret
# into a string on purpose), and so does a foreign deprecation.
msg="'appendInterpolation' is deprecated: a secret comes out only through reveal() at a door [#DeprecatedDeclaration]"
app_line="/w/Sources/Networking/Probe.swift:12:20: warning: $msg"
test_line="/w/MaerTests/ProbeTests.swift:8:15: warning: $msg"
foreign_line="/w/Sources/Views/Probe.swift:3:9: warning: 'foregroundColor' is deprecated: renamed to 'foregroundStyle(_:)' [#DeprecatedDeclaration]"
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1; echo "$app_line" > "$STUB/warnings"
out_app="$(bash scripts/lauf.sh voll 2>&1)"; rc_app=$?
note_app="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1; printf '%s\n%s\n' "$test_line" "$foreign_line" > "$STUB/warnings"
bash scripts/lauf.sh voll >/dev/null 2>&1; rc_quiet=$?
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1; echo "$app_line" > "$STUB/warnings-release"
out_rel="$(bash scripts/lauf.sh abschluss 2>&1)"; rc_rel=$?
note_rel="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
if [ $rc_app -ne 0 ] && [ -z "$note_app" ] && echo "$out_app" | grep -qF "Probe.swift:12:20" && echo "$out_app" | grep -q "Geheimnis" \
    && [ $rc_quiet = 0 ] \
    && [ $rc_rel -ne 0 ] && [ -z "$note_rel" ] && echo "$out_rel" | grep -qF "Probe.swift:12:20"; then
    ok "86 a secret interpolated in the app stops the run, in a test or a foreign deprecation it does not"
else
    fail "86 a secret interpolated in the app stops the run, in a test or a foreign deprecation it does not" "app rc=$rc_app note=$note_app $out_app / quiet rc=$rc_quiet / rel rc=$rc_rel note=$note_rel $out_rel"
fi

# 87. The second build: a file the build does not compile again prints no
# warning again, but Xcode keeps its diagnostic file. A diagnostic file of the
# app target with the message of Secret, for a file that stands under
# Sources/, stops the run as the warning did, in the test build and in the
# release build. One for a file that is gone (deleted or renamed) and one of
# the test target do not.
dia_app="Maer.build/Debug-iphonesimulator/Maer.build/Objects-normal/arm64/PlaybackSkip.dia"
dia_gone="Maer.build/Debug-iphonesimulator/Maer.build/Objects-normal/arm64/RemovedProbe.dia"
dia_test="MaerTests.build/Debug-iphonesimulator/MaerTests.build/Objects-normal/arm64/PlaybackSkipTests.dia"
dia_rel="Maer.build/Release-iphoneos/Maer.build/Objects-normal/arm64/PlaybackSkip.dia"
drop_dia() { find "$DEV/bau" -name '*.dia' -delete 2>/dev/null; }
clear_stub; drop_dia; git notes --ref=lauf remove HEAD >/dev/null 2>&1; echo "$dia_app" > "$STUB/dia"
out_second="$(bash scripts/lauf.sh voll 2>&1)"; rc_second=$?
note_second="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub; drop_dia; git notes --ref=lauf remove HEAD >/dev/null 2>&1; printf '%s\n%s\n' "$dia_gone" "$dia_test" > "$STUB/dia"
bash scripts/lauf.sh voll >/dev/null 2>&1; rc_left=$?
clear_stub; drop_dia; git notes --ref=lauf remove HEAD >/dev/null 2>&1; echo "$dia_rel" > "$STUB/dia-release"
out_rel2="$(bash scripts/lauf.sh abschluss 2>&1)"; rc_rel2=$?
note_rel2="$(git notes --ref=lauf show HEAD 2>/dev/null)"
clear_stub; drop_dia; git notes --ref=lauf remove HEAD >/dev/null 2>&1
if [ $rc_second -ne 0 ] && [ -z "$note_second" ] && echo "$out_second" | grep -qF "Sources/Models/PlaybackSkip.swift" \
    && [ $rc_left = 0 ] \
    && [ $rc_rel2 -ne 0 ] && [ -z "$note_rel2" ] && echo "$out_rel2" | grep -qF "Sources/Models/PlaybackSkip.swift"; then
    ok "87 the second build: the kept diagnostic of an app file stops the run, of a gone file or a test it does not"
else
    fail "87 the second build: the kept diagnostic of an app file stops the run, of a gone file or a test it does not" "second rc=$rc_second note=$note_second $out_second / left rc=$rc_left / rel rc=$rc_rel2 note=$note_rel2 $out_rel2"
fi

# 88. The final run asks the witness of the release keys before its Release
# build: a script that prints a key's value stops the run with the
# witness's output, without a note and without a Release build. The
# witness runs the script as Xcode does (scripts/test-release-keys.sh).
clear_stub; git notes --ref=lauf remove HEAD >/dev/null 2>&1
cp scripts/release-keys.sh "$TEMP/release-keys.kept"
printf '#!/bin/sh\necho "error: $MAER_PODCASTINDEX_KEY"\nexit 1\n' > scripts/release-keys.sh
git add -A && git commit -q --no-verify -m "A release keys script that prints a value"
out_keys="$(bash scripts/lauf.sh abschluss 2>&1)"; rc_keys=$?
note_keys="$(git notes --ref=lauf show HEAD 2>/dev/null)"
built_keys=0; grep -q "^release-build" "$STUB/xcodebuild.log" 2>/dev/null && built_keys=1
git reset -q --hard HEAD~1; git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub
if [ $rc_keys -ne 0 ] && [ -z "$note_keys" ] && [ $built_keys = 0 ] \
    && echo "$out_keys" | grep -q "Zeuge der Release-Schluessel ist rot" && echo "$out_keys" | grep -q "^FAIL "; then
    ok "88 the final run stops when the witness of the release keys is red, before the Release build"
else
    fail "88 the final run stops when the witness of the release keys is red, before the Release build" "rc=$rc_keys note=$note_keys built=$built_keys $out_keys"
fi

# 89. A selected test file hands every suite of it to xcodebuild, the
# attribute in the line of the type or in the line above, with arguments or
# without, a final class too; a private helper type is no suite. A suite
# whose attribute stood in its own line was dropped without a word, and a
# fence among them never ran in a selection.
clear_stub
printf '@Suite struct AttrSameLineTests {\n    @Test func one() {}\n}\n@Suite(.serialized) final class AttrArgsTests {\n    @Test func one() {}\n}\n@MainActor @Suite struct AttrTwoTests {\n    @Test func one() {}\n}\n@MainActor\nstruct AttrAboveTests {\n    @Test func one() {}\n}\nprivate struct AttrHelper {}\n' > MaerTests/AttrTests.swift
git add -A && git commit -q --no-verify -m "Suites with their attribute in the line of the type"
bash scripts/lauf.sh auswahl --basis HEAD~1 >/dev/null 2>&1; rc_attr=$?
start_attr="$(grep '^start' "$STUB/xcodebuild.log" 2>/dev/null | head -1)"
git reset -q --hard HEAD~1; git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub
missing_attr=""
for suite in AttrSameLineTests AttrArgsTests AttrTwoTests AttrAboveTests; do
    echo "$start_attr" | grep -qE -- "-only-testing:MaerTests/$suite( |$)" || missing_attr="$missing_attr $suite"
done
if [ $rc_attr = 0 ] && [ -z "$missing_attr" ] && ! echo "$start_attr" | grep -q "MaerTests/AttrHelper"; then
    ok "89 every suite of a selected file runs, its attribute in the line of the type or above"
else
    fail "89 every suite of a selected file runs, its attribute in the line of the type or above" "rc=$rc_attr missing:$missing_attr $start_attr"
fi
reset_base

# 90. A run in which no case ran is red and writes no note, also when
# xcodebuild says passed and ends with 0: a name that names no suite
# selects nothing, silently.
clear_stub; touch "$STUB/empty"
change Sources/Models/PlaybackSkip.swift "// nothing ran" "A run that selects nothing"
out_empty="$(bash scripts/lauf.sh auswahl --basis "$BASE" 2>&1)"; rc_empty=$?
note_empty="$(git notes --ref=lauf show HEAD 2>/dev/null)"
if [ $rc_empty -ne 0 ] && ! echo "$note_empty" | grep -q "ergebnis=gruen"; then
    ok "90 a run in which no case ran is red and writes no note"
else
    fail "90 a run in which no case ran is red and writes no note" "rc=$rc_empty note=$note_empty $(echo "$out_empty" | tail -3)"
fi
reset_base

# The halt before a push: a red commit builds, every other commit of the
# package is green. The cases start from what dev holds now; a push a case
# lets through at the red script is taken back, so the next case finds dev
# where it was.
git fetch -q origin
DEV_NOW="$(git rev-parse origin/dev)"
fresh_branch() { git checkout -q -B "$1" "$DEV_NOW"; }
# Setup only: dev back where the cases began, past the hooks.
restore_dev() { git -c core.hooksPath=/dev/null push -q -f origin "$DEV_NOW:refs/heads/dev" 2>/dev/null; }

#=== Teil 5
# 91. A red run of a commit of only tests notes that it built, how many cases
# ran and how many were red.
fresh_branch halt-rot
change MaerTests/PlaybackSkipTests.swift "// a red witness" "Red: a witness"
clear_stub; touch "$STUB/red"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_red=$?
note_red="$(git notes --ref=lauf show HEAD 2>/dev/null)"
if [ $rc_red -ne 0 ] && echo "$note_red" | grep -q "art=rot" && echo "$note_red" | grep -q "gebaut=ja" \
    && echo "$note_red" | grep -q "gelaufen=5" && echo "$note_red" | grep -q "rot=1"; then
    ok "91 a red run notes that it built, how many ran and how many were red"
else
    fail "91 a red run notes that it built, how many ran and how many were red" "rc=$rc_red note=$note_red"
fi

# 92. A red run whose build fails is no red: no note, and it says so.
fresh_branch halt-bau
change MaerTests/PlaybackSkipTests.swift "// does not build" "Red: a witness that does not build"
clear_stub; touch "$STUB/broken"
out_broken="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_broken=$?
if [ $rc_broken -ne 0 ] && ! git notes --ref=lauf show HEAD >/dev/null 2>&1 && echo "$out_broken" | grep -q "Bau gescheitert: kein Rot"; then
    ok "92 a red run whose build fails writes no note and says so"
else
    fail "92 a red run whose build fails writes no note and says so" "rc=$rc_broken $(echo "$out_broken" | tail -3)"
fi

# 93. A red run in which no case ran is no red either.
fresh_branch halt-leer
change MaerTests/PlaybackSkipTests.swift "// runs nothing" "Red: a witness that never starts"
clear_stub; touch "$STUB/nothing-ran"
out_none="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_none=$?
if [ $rc_none -ne 0 ] && ! git notes --ref=lauf show HEAD >/dev/null 2>&1 && echo "$out_none" | grep -q "kein Fall gelaufen: kein Rot"; then
    ok "93 a red run in which no case ran writes no note and says so"
else
    fail "93 a red run in which no case ran writes no note and says so" "rc=$rc_none $(echo "$out_none" | tail -3)"
fi

# A package of two commits without a note and a head with the note of the
# final run, on a branch the order of tests does not ask (nachzug-).
two_unnoted() {
    fresh_branch "$1"
    change Sources/Models/PlaybackSkip.swift "// first of $1" "A first change"
    change Sources/Models/PlaybackSkip.swift "// second of $1" "A second change"
    change Sources/Models/PlaybackSkip.swift "// head of $1" "The head of the package"
    clear_stub; fixture 0 bash scripts/lauf.sh abschluss
}

# 94. The head with the note of a full run covers the green commits between:
# push dev takes them without a note of their own. Without the note of the
# head it takes nothing.
two_unnoted nachzug-halt-dev
kept_line="$(git notes --ref=lauf show HEAD)"; git notes --ref=lauf remove HEAD >/dev/null 2>&1
out_bare="$(bash scripts/lauf.sh push dev 2>&1)"; rc_bare=$?
git notes --ref=lauf add -m "$kept_line" HEAD >/dev/null 2>&1
out_mid="$(bash scripts/lauf.sh push dev 2>&1)"; rc_mid=$?
if [ $rc_bare -ne 0 ] && echo "$out_bare" | grep -q "verlangt den Vermerk" && [ $rc_mid = 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$(git rev-parse HEAD)" ]; then
    ok "94 the head covers the green commits between, a head without its note does not go"
else
    fail "94 the head covers the green commits between, a head without its note does not go" "bare=$rc_bare rc=$rc_mid $(echo "$out_mid" | tail -3)"
fi
restore_dev

# 95. push dev keeps the order of tests before code, as push zweig does.
fresh_branch halt-ordnung
change Sources/Models/PlaybackSkip.swift "// code first" "Code without a test before it"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
out_order="$(bash scripts/lauf.sh push dev 2>&1)"; rc_order=$?
if [ $rc_order -ne 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$DEV_NOW" ] && echo "$out_order" | grep -q "R8"; then
    ok "95 push dev keeps the order of tests before code"
else
    fail "95 push dev keeps the order of tests before code" "rc=$rc_order $(echo "$out_order" | tail -3)"
fi
restore_dev

# 96. A commit that says it is red proves it with the suites it changes: with
# none red there it has no proof, and push zweig names it; with one it runs
# only those, notes the red, and the push goes through.
fresh_branch halt-beweis
change MaerTests/SoundCurveTests.swift "// a red to prove" "Red: a curve that is not there"
said_red="$(git rev-parse HEAD)"
change Sources/Models/PlaybackSkip.swift "// the curve" "The curve"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
clear_stub; out_none="$(bash scripts/lauf.sh rotbeweis "$said_red" 2>&1)"; rc_none=$?
out_branch="$(bash scripts/lauf.sh push zweig 2>&1)"; rc_branch=$?
clear_stub; touch "$STUB/red"; out_proof="$(bash scripts/lauf.sh zwischen 2>&1)"; rc_proof=$?
proof_ran="$(grep '^start ' "$STUB/xcodebuild.log" | grep -oE -- '-only-testing:[^ ]*' | tr '\n' ' ')"
clear_stub; out_proven="$(bash scripts/lauf.sh push zweig 2>&1)"; rc_proven=$?
if [ $rc_none != 0 ] && echo "$out_none" | grep -q "kein Rot in den eigenen Suiten" && [ $rc_branch != 0 ] \
    && [ $rc_proof = 0 ] && [ "$proof_ran" = "-only-testing:MaerTests/SoundCurveTests " ] \
    && git notes --ref=lauf show "$said_red" 2>/dev/null | grep -q "^lauf art=rot gebaut=ja " && [ $rc_proven = 0 ]; then
    ok "96 a commit that says it is red proves it with its own suites alone"
else
    fail "96 a commit that says it is red proves it with its own suites alone" "none=$rc_none push=$rc_branch proof=$rc_proof ran=$proof_ran proven=$rc_proven $(echo "$out_none" | tail -2) / $(echo "$out_branch" | tail -2) / $(echo "$out_proof" | tail -3) / $(echo "$out_proven" | tail -2)"
fi

# 97. A red note of the old form, without gebaut=ja, is no red.
fresh_branch halt-alt
change MaerTests/PlaybackSkipTests.swift "// old red" "Red: a witness noted the old way"
old="$(git rev-parse --short HEAD)"
git notes --ref=lauf add -f -m "lauf art=rot baum=$(git rev-parse 'HEAD^{tree}') datum=2026-12-01T10:00:00 faelle=a case" HEAD
change Sources/Models/PlaybackSkip.swift "// green of old" "The code of the old red"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
out_old="$(bash scripts/lauf.sh push dev 2>&1)"; rc_old=$?
if [ $rc_old -ne 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$DEV_NOW" ] && echo "$out_old" | grep -q "$old"; then
    ok "97 a red note of the old form is no red"
else
    fail "97 a red note of the old form is no red" "rc=$rc_old $(echo "$out_old" | tail -3)"
fi
restore_dev

# 98. lauf.sh zwischen runs the selection of each commit without a note, on
# the base of its parent, writes its note there and leaves red commits, as
# long as the head has no note of a full run; under one that has it, nothing
# runs.
two_unnoted nachzug-halt-fill
first="$(git rev-parse HEAD~2)"; second="$(git rev-parse HEAD~1)"
clear_stub; bash scripts/lauf.sh zwischen >/dev/null 2>&1; rc_before=$?
[ ! -e "$STUB/xcodebuild.log" ] || rc_before=ran
kept_line="$(git notes --ref=lauf show HEAD)"; git notes --ref=lauf remove HEAD >/dev/null 2>&1
clear_stub
out_fill="$(bash scripts/lauf.sh zwischen 2>&1)"; rc_fill=$?
n1="$(git notes --ref=lauf show "$first" 2>/dev/null)"; n2="$(git notes --ref=lauf show "$second" 2>/dev/null)"
git notes --ref=lauf append -m "$kept_line" HEAD >/dev/null 2>&1
out_after="$(bash scripts/lauf.sh push dev 2>&1)"; rc_after=$?
if [ $rc_before = 0 ] && [ $rc_fill = 0 ] && echo "$n1" | grep -q "art=auswahl.*ergebnis=gruen.*baum=$(git rev-parse "$first^{tree}")" \
    && echo "$n2" | grep -q "art=auswahl.*ergebnis=gruen.*baum=$(git rev-parse "$second^{tree}")" \
    && [ $rc_after = 0 ] && [ "$(git ls-remote origin refs/heads/dev | cut -f1)" = "$(git rev-parse HEAD)" ]; then
    ok "98 zwischen notes each commit without a note, and the push goes through after it"
else
    fail "98 zwischen notes each commit without a note, and the push goes through after it" "before=$rc_before fill=$rc_fill after=$rc_after $(echo "$out_fill" | tail -2) / $(echo "$out_after" | tail -2)"
fi
restore_dev

# 99. A commit that turns red under zwischen stops it, named, with no green note.
two_unnoted nachzug-halt-red; git notes --ref=lauf remove HEAD >/dev/null 2>&1
second="$(git rev-parse HEAD~1)"
clear_stub; touch "$STUB/red"
out_redfill="$(bash scripts/lauf.sh zwischen 2>&1)"; rc_redfill=$?
first_red="$(git rev-parse --short HEAD~2)"
if [ $rc_redfill -ne 0 ] && echo "$out_redfill" | grep -q "$first_red" \
    && ! git notes --ref=lauf show "$(git rev-parse HEAD~2)" 2>/dev/null | grep -q "ergebnis=gruen"; then
    ok "99 a commit red under zwischen stops it, named, without a green note"
else
    fail "99 a commit red under zwischen stops it, named, without a green note" "rc=$rc_redfill $(echo "$out_redfill" | tail -3)"
fi
clear_stub

# 100. A merge in the package is covered by the head like every commit; under
# a head without its note zwischen runs it on the base of its first parent.
fresh_branch halt-seite
change Sources/Models/Lonely.swift "// side" "A change beside"
side="$(git rev-parse HEAD)"
clear_stub; fixture 0 bash scripts/lauf.sh auswahl --basis "$DEV_NOW"
fresh_branch nachzug-halt-merge
change Sources/Models/PlaybackSkip.swift "// main line" "A change on the line"
clear_stub; fixture 0 bash scripts/lauf.sh auswahl --basis "$DEV_NOW"
git merge -q --no-ff --no-verify -m "Merge the change beside" "$side"
merge="$(git rev-parse HEAD)"
change Sources/Models/PlaybackSkip.swift "// after the merge" "The head after the merge"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
out_merge="$(bash scripts/lauf.sh push dev 2>&1)"; rc_merge=$?
restore_dev; git notes --ref=lauf remove HEAD >/dev/null 2>&1
clear_stub; bash scripts/lauf.sh zwischen >/dev/null 2>&1; rc_mfill=$?
nm="$(git notes --ref=lauf show "$merge" 2>/dev/null)"
if [ $rc_merge = 0 ] && [ $rc_mfill = 0 ] \
    && echo "$nm" | grep -q "art=auswahl.*ergebnis=gruen.*baum=$(git rev-parse "$merge^{tree}")"; then
    ok "100 a merge is covered by the head, and zwischen runs it without one"
else
    fail "100 a merge is covered by the head, and zwischen runs it without one" "push=$rc_merge fill=$rc_mfill note=$nm $(echo "$out_merge" | tail -2)"
fi
restore_dev

# 101. zwischen leaves a commit with a red note of the new form as it is.
fresh_branch nachzug-halt-keep
change MaerTests/PlaybackSkipTests.swift "// kept red" "Red: a witness kept red"
clear_stub; touch "$STUB/red"; fixture red bash scripts/lauf.sh auswahl --basis "$DEV_NOW"
kept_red="$(git rev-parse HEAD)"
clear_stub
change Sources/Models/PlaybackSkip.swift "// green of kept" "The code of the kept red"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
before_keep="$(git notes --ref=lauf show "$kept_red" 2>/dev/null)"
bash scripts/lauf.sh zwischen >/dev/null 2>&1; rc_keep=$?
after_keep="$(git notes --ref=lauf show "$kept_red" 2>/dev/null)"
if [ $rc_keep = 0 ] && echo "$before_keep" | grep -q "gebaut=ja" && [ "$before_keep" = "$after_keep" ]; then
    ok "101 zwischen leaves a red commit as it is"
else
    fail "101 zwischen leaves a red commit as it is" "rc=$rc_keep before=$before_keep after=$after_keep"
fi
restore_dev
clear_stub

# The text gate: lauf.sh texte runs the fences that read a document at the
# staged tree, without a simulator, and marks that tree when it is green; the commit hook asks for the mark (scripts/hooks/test-hooks.sh).
fresh_branch texte
printf '%s\n' "a line of the documents" >> docs/a.md
git add docs/a.md
staged="$(git write-tree)"
marks="$(git rev-parse --git-common-dir)/lauf/texte"
marked() { grep -q "^texte baum=$staged ergebnis=gruen" "$marks" 2>/dev/null; }

# 105. A green run of the text fences marks exactly the staged tree.
rm -f "$marks"; clear_stub
out_texte="$(bash scripts/lauf.sh texte 2>&1)"; rc_texte=$?
if [ $rc_texte = 0 ] && marked && grep -q "faelle=7 sekunden=[0-9]" "$marks"; then
    ok "105 a green run of the text fences marks the staged tree"
else
    fail "105 a green run of the text fences marks the staged tree" "rc=$rc_texte $(cat "$marks" 2>/dev/null) $out_texte"
fi

# 106. A red run marks nothing and names its red cases.
rm -f "$marks"; clear_stub; echo fences > "$STUB/swift-red"
out_red="$(bash scripts/lauf.sh texte 2>&1)"; rc_red=$?
if [ $rc_red -ne 0 ] && ! marked && echo "$out_red" | grep -q "a planted fences offender is found"; then
    ok "106 a red run of the text fences marks nothing and names its cases"
else
    fail "106 a red run of the text fences marks nothing and names its cases" "rc=$rc_red $(cat "$marks" 2>/dev/null) $out_red"
fi

# 107. A run that stops before the tests marks nothing and says why.
rm -f "$marks"; clear_stub
out_halt="$(LAUF_MIN_GB=999999 bash scripts/lauf.sh texte 2>&1)"; rc_halt=$?
if [ $rc_halt -ne 0 ] && ! marked && echo "$out_halt" | grep -q "zu wenig Platz"; then
    ok "107 a run of the text fences that stops before the tests marks nothing"
else
    fail "107 a run of the text fences that stops before the tests marks nothing" "rc=$rc_halt $(cat "$marks" 2>/dev/null) $out_halt"
fi

# 108. A copy that cannot run the fences, without swift, marks nothing and
# says so.
rm -f "$marks"; clear_stub
out_none="$(LAUF_SWIFT="$WORK/no-swift" bash scripts/lauf.sh texte 2>&1)"; rc_none=$?
if [ $rc_none -ne 0 ] && ! marked && echo "$out_none" | grep -q "kein swift"; then
    ok "108 without swift the text fences mark nothing"
else
    fail "108 without swift the text fences mark nothing" "rc=$rc_none $(cat "$marks" 2>/dev/null) $out_none"
fi
git reset -q --hard HEAD
rm -f "$marks"; clear_stub

# 198. The text gate starts no simulator and no build of the app, runs the
# fences over the documents alone, at the staged tree and not at the open
# one, and names the suites of the app it leaves for the selection.
printf '%s\n' "a line of the documents" >> docs/a.md; git add docs/a.md
printf '%s\n' "an open line" >> docs/a.md
printf 'struct AskPageTests {\n    @Test func one() {}\n    let page = "docs/a.md"\n}\n' > MaerTests/AskPageTests.swift; git add MaerTests/AskPageTests.swift
staged="$(git write-tree)"
out_gate="$(bash scripts/lauf.sh texte 2>&1)"; rc_gate=$?
stand="$LAUF_BAU/stand/baum"
if [ $rc_gate = 0 ] && marked && [ ! -e "$STUB/xcodebuild.log" ] && [ ! -e "$STUB/simctl.log" ] \
    && [ "$(cat "$STUB/swift.log" | wc -l | tr -d ' ')" = 1 ] && grep -q "^test fences .*tree=$stand .*filters= TextGate\$" "$STUB/swift.log" \
    && [ "$(tail -1 "$stand/docs/a.md")" = "a line of the documents" ] && echo "$out_gate" | grep -q "sie brauchen die App: .*AskPageTests"; then
    ok "198 the text gate runs the document fences alone, at the staged tree, without a simulator"
else
    fail "198 the text gate runs the document fences alone, at the staged tree, without a simulator" "rc=$rc_gate $(cat "$STUB/swift.log" 2>/dev/null) $out_gate"
fi
git reset -q --hard HEAD; rm -f "$marks"; clear_stub

# 199. A staged change of code beside the document pulls no suite and no
# testbed into the gate; they stay for the selection.
printf '%s\n' "a line of the documents" >> docs/a.md
printf '%s\n' "extension PlaybackSkip {}" >> Sources/Models/PlaybackSkip.swift
printf '%s\n' "a line" >> scripts/lauf/bench-witness.txt
git add docs/a.md Sources/Models/PlaybackSkip.swift scripts/lauf/bench-witness.txt; staged="$(git write-tree)"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_code=$?
if [ $rc_code = 0 ] && marked && [ ! -e "$STUB/xcodebuild.log" ] && [ ! -e "$STUB/bench.log" ] && grep -q "filters= TextGate\$" "$STUB/swift.log"; then
    ok "199 code beside a document pulls nothing into the text gate"
else
    fail "199 code beside a document pulls nothing into the text gate" "rc=$rc_code $(cat "$STUB/swift.log" "$STUB/xcodebuild.log" "$STUB/bench.log" 2>/dev/null)"
fi
git reset -q --hard HEAD; rm -f "$marks"; clear_stub

# 200. A new fence that reads a document runs in the gate without an entry,
# wherever its file lies and whether it names a page or the folder; one over
# the sources in the same file does not. A reader without a suite the gate
# can name stops it. The readers that need the app are named whole, past a
# helper in a folder below the tests.
printf 'extension SourceFences {\n    @Suite struct NewPageFenceTests {\n        @Test("the page") func page() { read("docs/new.md") }\n    }\n}\n\nextension SourceFences {\n    @Suite struct NewRowFenceTests { let row = "Sources" }\n}\n\nextension SourceFences {\n    @Suite struct NewFolderFenceTests {\n        @Test("the folder") func folder() { read(in: ["docs"]) }\n    }\n}\n' > tools/fences/Tests/FenceTests/NewFenceTests.swift
printf '%s\n' "a line of the documents" >> docs/a.md
mkdir -p MaerTests/StandIns
printf 'func pageReader() { read("docs/a.md") }\n' > MaerTests/StandIns/FakePage.swift
printf 'struct InnerPageTests {\n    @Test func one() { read("docs/a.md") }\n}\n' > MaerTests/StandIns/InnerPageTests.swift
printf 'struct ZetaPageTests {\n    @Test func one() { read("docs/a.md") }\n}\n' > MaerTests/ZetaPageTests.swift
git add docs/a.md MaerTests tools/fences/Tests/FenceTests/NewFenceTests.swift; staged="$(git write-tree)"
said_new="$(bash scripts/lauf.sh texte 2>&1)"; rc_new=$?
later="$(echo "$said_new" | grep "erst in der Auswahl")"
printf 'extension SourceFences {\n    @Test("no suite") func bare() { read("docs/new.md") }\n}\n' > tools/fences/Tests/FenceTests/BareFenceTests.swift
git add tools/fences/Tests/FenceTests/BareFenceTests.swift; staged_bare="$(git write-tree)"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_bare=$?
if [ $rc_new = 0 ] && has "$(echo "$later" | tr ' ' '\n')" InnerPageTests && has "$(echo "$later" | tr ' ' '\n')" ZetaPageTests && marked && grep -qF "filters= TextGate [./]NewFolderFenceTests/ [./]NewPageFenceTests/" "$STUB/swift.log" && ! grep -q "NewRowFenceTests" "$STUB/swift.log" \
    && [ $rc_bare -ne 0 ] && ! grep -q "^texte baum=$staged_bare" "$marks"; then
    ok "200 a new fence over a document runs in the text gate without an entry"
else
    fail "200 a new fence over a document runs in the text gate without an entry" "rc=$rc_new bare=$rc_bare later=$later $(cat "$STUB/swift.log" 2>/dev/null)"
fi
git reset -q --hard HEAD; rm -f "$marks"; clear_stub

# 201. The gate has a limit of two minutes; a run over it says so with both
# numbers.
printf '%s\n' "a line of the documents" >> docs/a.md; git add docs/a.md; staged="$(git write-tree)"
limit="$(sed -n 's/^TEXTE_S="${LAUF_TEXTE_S:-\([0-9]*\)}"$/\1/p' "$REAL/scripts/lauf.sh")"
quick="$(bash scripts/lauf.sh texte 2>&1)"; rc_quick=$?
echo 2 > "$STUB/swift-slow"
slow="$(LAUF_TEXTE_S=1 bash scripts/lauf.sh texte 2>&1)"; rc_slow=$?
if [ "${limit:-999}" -le 120 ] && [ $rc_quick = 0 ] && ! echo "$quick" | grep -q "ZU LANGSAM" && [ $rc_slow = 0 ] \
    && echo "$slow" | grep -qE "ZU LANGSAM: die Textzaeune brauchten [2-9] s, erlaubt sind 1 s"; then
    ok "201 the text gate has a limit of two minutes and says when it is over it"
else
    fail "201 the text gate has a limit of two minutes and says when it is over it" "limit=$limit quick=$rc_quick slow=$rc_slow $slow"
fi
rm -f "$marks"; clear_stub

# 202. No green out of nothing: a run without a case, one that does not
# build, a package that is not there and a tree a fence wrote into mark
# nothing. The run after the last begins with a tree of its own again.
wrong=""
for way in empty broken halt; do
    clear_stub; echo fences > "$STUB/swift-$way"
    bash scripts/lauf.sh texte >/dev/null 2>&1; rc_way=$?
    { [ $rc_way -ne 0 ] && ! marked; } || wrong="$wrong $way(rc=$rc_way)"
done
clear_stub; touch "$STUB/swift-litter"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_way=$?
{ [ $rc_way -ne 0 ] && ! marked; } || wrong="$wrong litter(rc=$rc_way)"
clear_stub; bash scripts/lauf.sh texte >/dev/null 2>&1; rc_way=$?
{ [ $rc_way = 0 ] && marked; } || wrong="$wrong after-litter(rc=$rc_way)"
rm -f "$marks"; clear_stub
git rm -q -r tools/fences; staged="$(git write-tree)"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_way=$?
{ [ $rc_way -ne 0 ] && ! marked; } || wrong="$wrong no-package(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "202 a text gate that measured nothing marks nothing"; else fail "202 a text gate that measured nothing marks nothing" "$wrong"; fi
git reset -q --hard HEAD; rm -f "$marks"; clear_stub; rm -f "$LAUF_ABLAGE"/rot-*.log

# 203. The standing tree holds one run at a time: a lock of a run that is
# gone is taken over, one of a run that lives is waited for and then named.
printf '%s\n' "a line of the documents" >> docs/a.md; git add docs/a.md; staged="$(git write-tree)"
lock="$LAUF_BAU/stand/schloss"; mkdir -p "$lock"
sleep 0 & gone=$!; wait "$gone"; echo "$gone" > "$lock/pid"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_gone=$?
marked && was_marked=1 || was_marked=""
rm -f "$marks"; mkdir -p "$lock"; echo $$ > "$lock/pid"
held="$(LAUF_WARTE_S=1 bash scripts/lauf.sh texte 2>&1)"; rc_held=$?
if [ $rc_gone = 0 ] && [ -n "$was_marked" ] && [ $rc_held -ne 0 ] && ! marked && echo "$held" | grep -q "belegt ($$," && [ -d "$lock" ]; then
    ok "203 the standing tree is held by one run at a time"
else
    fail "203 the standing tree is held by one run at a time" "gone=$rc_gone held=$rc_held $held"
fi
rm -rf "$lock"; git reset -q --hard HEAD; rm -f "$marks"; clear_stub

# The first stage: tools/fences and tools/rules before every simulator.

marks_p="$(git rev-parse --path-format=absolute --git-common-dir)/lauf/pakete"
# 204. Every kind of run begins with both packages, at low priority, before
# any call of simctl or xcodebuild; the note names the cases of both.
fresh_branch stufe-eins; wrong=""
change Sources/Models/PlaybackSkip.swift "// first" "A change for the first stage"
bench_count() { cat "$STUB/bench.log" 2>/dev/null | grep -c "^bench $1 "; }
first_two() { head -2 "$STUB/order.log" 2>/dev/null | paste -sd ',' -; }
for way in "auswahl --basis $DEV_NOW" voll abschluss "wiederhole PlannedQueueTests 2" zwischen; do
    git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub; rm -f "$marks_p"
    bash scripts/lauf.sh $way >/dev/null 2>&1; rc_way=$?
    [ $rc_way = 0 ] && [ "$(first_two)" = "swift fences,swift rules" ] && ! grep -v "nice=[1-9]" "$STUB/swift.log" | grep -q . \
        || wrong="$wrong ${way%% *}(rc=$rc_way $(first_two))"
    case "$way" in wiederhole*) continue;; esac
    git notes --ref=lauf show HEAD 2>/dev/null | grep -q "ergebnis=gruen .*zaeune=7 regeln=7" || wrong="$wrong ${way%% *}-note"
done
if [ -z "$wrong" ]; then ok "204 every kind of run begins with the fences and the rules"; else fail "204 every kind of run begins with the fences and the rules" "$wrong"; fi

# 205. A red, a package without a case, one that does not build and one that
# is not there stop every kind before a simulator and leave no green note.
wrong=""
no_app() { [ ! -e "$STUB/xcodebuild.log" ] && [ ! -e "$STUB/simctl.log" ] && ! git notes --ref=lauf show HEAD 2>/dev/null | grep -q "ergebnis=gruen"; }
for way in "auswahl --basis $DEV_NOW" voll abschluss verteilt "wiederhole PlannedQueueTests 2" zwischen; do
    git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub; rm -f "$marks_p"; echo fences > "$STUB/swift-red"
    said="$(bash scripts/lauf.sh $way 2>&1)"; rc_way=$?
    [ $rc_way -ne 0 ] && no_app && echo "$said" | grep -q "a planted fences offender is found" || wrong="$wrong ${way%% *}(rc=$rc_way)"
done
for state in "red rules" "empty fences" "empty rules" "broken rules" "halt fences"; do
    git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub; echo "${state#* }" > "$STUB/swift-${state% *}"
    bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
    [ $rc_way -ne 0 ] && no_app || wrong="$wrong $state(rc=$rc_way)"
done
clear_stub; git rm -q -r tools/rules; git commit -q --no-verify -m "The rules go"
said="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_way=$?
[ $rc_way -ne 0 ] && no_app && echo "$said" | grep -q "kein Paket tools/rules" || wrong="$wrong no-package(rc=$rc_way)"
clear_stub
LAUF_SWIFT="$WORK/no-swift" bash scripts/lauf.sh voll >/dev/null 2>&1; rc_way=$?
[ $rc_way -ne 0 ] && no_app || wrong="$wrong no-swift(rc=$rc_way)"
rm -f "$LAUF_ABLAGE"/rot-*.log
if [ -z "$wrong" ]; then ok "205 a first stage that is not green stops every kind before a simulator"; else fail "205 a first stage that is not green stops every kind before a simulator" "$wrong"; fi

# 206. A red fence at a commit of the fences is a red of R8, with its cases;
# one that does not build is none, and a red fence at a commit of only the
# tests of the app is none either: its witnesses never ran.
wrong=""
fresh_branch stufe-rot; clear_stub; echo fences > "$STUB/swift-red"
change tools/fences/Tests/FenceTests/RowFenceTests.swift "// a red fence" "Red: a fence"
fixture red bash scripts/lauf.sh auswahl --basis "$DEV_NOW"
git notes --ref=lauf show HEAD 2>/dev/null | grep -q "art=rot gebaut=ja gelaufen=14 rot=1 .*faelle=a planted fences offender is found" || wrong="$wrong note"
clear_stub; change Sources/Models/PlaybackSkip.swift "// after the fence" "The code after the fence"
bash scripts/lauf.sh r8 stufe-rot >/dev/null 2>&1; rc_way=$?
[ $rc_way = 0 ] || wrong="$wrong r8(rc=$rc_way)"
fresh_branch stufe-rot-bau; clear_stub; echo fences > "$STUB/swift-broken"
change tools/fences/Tests/FenceTests/RowFenceTests.swift "// no build" "Red: a fence that does not build"
said="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_way=$?
{ [ $rc_way -ne 0 ] && [ "$(red_notes)" = 0 ] && echo "$said" | grep -q "Bau gescheitert: kein Rot"; } || wrong="$wrong broken(rc=$rc_way)"
fresh_branch stufe-rot-app; clear_stub; echo fences > "$STUB/swift-red"
change MaerTests/PlaybackSkipTests.swift "// a witness" "Red: a witness beside a red fence"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
{ [ $rc_way -ne 0 ] && [ "$(red_notes)" = 0 ]; } || wrong="$wrong app(rc=$rc_way)"
rm -f "$LAUF_ABLAGE"/rot-*.log; clear_stub
if [ -z "$wrong" ]; then ok "206 a red fence is a red of R8 only at a commit of the fences"; else fail "206 a red fence is a red of R8 only at a commit of the fences" "$wrong"; fi

# 207. A change of only the packages runs the packages alone, starts no
# simulator, and its note says that no runtime was asked; the push of a
# package takes it, a final run it is not.
fresh_branch nachzug-pakete; clear_stub
change tools/fences/Tests/FenceTests/RowFenceTests.swift "enum PlaybackSkip {}" "A fence alone"
change tools/rules/Tests/RuleTests/SkipRuleTests.swift "// a rule" "A rule alone"
said="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" --nur-zeigen 2>&1)"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
only_note="$(git notes --ref=lauf show HEAD 2>/dev/null)"
bash scripts/lauf.sh vermerk "$(git rev-parse HEAD)" auswahl >/dev/null 2>&1; rc_note=$?
bash scripts/lauf.sh vermerk "$(git rev-parse HEAD)" abschluss 27,18.6 >/dev/null 2>&1; rc_final=$?
if has "$said" "art: pakete" && ! echo "$said" | grep -q "^datei " && [ $rc_way = 0 ] && [ ! -e "$STUB/xcodebuild.log" ] && [ ! -e "$STUB/simctl.log" ] \
    && echo "$only_note" | grep -q "art=auswahl laufzeiten=keine ergebnis=gruen .*zaeune=7 regeln=7" && [ $rc_note = 0 ] && [ $rc_final = 1 ]; then
    ok "207 a change of only the packages runs the packages alone"
else
    fail "207 a change of only the packages runs the packages alone" "rc=$rc_way note=$only_note $rc_note/$rc_final $said"
fi

# 208. A change of a package beside a source selects as the source alone
# does; another folder under tools/ selects the suites that name it.
fresh_branch nachzug-pakete-mit; clear_stub
change tools/fences/Tests/FenceTests/RowFenceTests.swift "struct RowView {}" "A fence that names a type of the app"
change Sources/Models/Lonely.swift "extension Lonely {}" "A lonely source"
mixed="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" --nur-zeigen 2>&1)"
change tools/probe/data.txt "a line" "Data of a tool"
probe_said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)"
if ! has "$mixed" "art: pakete" && has "$mixed" "datei FenceTests" && ! has "$mixed" "datei RowViewTests" \
    && has "$probe_said" "datei ProbeDataTests" && ! has "$probe_said" "art: pakete"; then
    ok "208 a package selects by itself nothing, another tool the suites that name it"
else
    fail "208 a package selects by itself nothing, another tool the suites that name it" "$mixed / $probe_said"
fi

# 209. The packages build outside the tree, one place per tree, and the place
# of a tree that is gone is removed.
fresh_branch stufe-ort; clear_stub; wrong=""
change tools/rules/Tests/RuleTests/SkipRuleTests.swift "// a place" "A rule for the place"
mkdir -p "$LAUF_BAU/pakete/0815"; echo "$WORK/no-such-tree" > "$LAUF_BAU/pakete/0815/baum"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
grep -q "scratch=$LAUF_BAU/pakete/[0-9]*/fences " "$STUB/swift.log" 2>/dev/null || wrong="$wrong place"
grep -q "tree=$REPO scratch=" "$STUB/swift.log" 2>/dev/null || wrong="$wrong tree"
[ $rc_way = 0 ] && [ ! -e "$LAUF_BAU/pakete/0815" ] || wrong="$wrong gone(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "209 the packages build outside the tree and leave no place of a tree that is gone"; else fail "209 the packages build outside the tree and leave no place of a tree that is gone" "$wrong $(cat "$STUB/swift.log" 2>/dev/null)"; fi
fresh_branch texte; clear_stub

# 212. Every suite of a selection reaches xcodebuild: a helper in a folder
# below the tests cuts the list neither before nor after it, a suite in that
# folder and one behind a modifier run, and an extension with tests names the
# suite it extends. The same for a change of a document alone.
fresh_branch auswahl-ganz; clear_stub; wrong=""
mkdir -p MaerTests/StandIns
printf 'struct FakeLonely { let l = Lonely.self }\nfunc sourceFiles() {}\n' > MaerTests/StandIns/FakeLonely.swift
printf 'func pageReader() { read("docs/a.md") }\n' > MaerTests/StandIns/FakePage.swift
printf 'extension OuterSuites {\n    // Lonely\n    @Test func a() {}\n}\n' > MaerTests/PartTests.swift
printf '@Suite nonisolated struct InnerTests {\n    @Test func one() { read("docs/a.md") }\n    let l = Lonely.self\n}\n' > MaerTests/StandIns/InnerTests.swift
printf 'struct ZetaTests {\n    @Test func one() { read("docs/a.md") }\n    let l = Lonely.self\n}\n' > MaerTests/ZetaTests.swift
git add -A; git commit -q --no-verify -m "A helper in a folder of its own"
change Sources/Models/Lonely.swift "extension Lonely {}" "A source a helper names"
bash scripts/lauf.sh auswahl --basis HEAD~1 >/dev/null 2>&1; rc_way=$?
start_all="$(grep '^start' "$STUB/xcodebuild.log" 2>/dev/null | head -1)"
for suite in FenceTests InnerTests ZetaTests OuterSuites; do echo "$start_all" | grep -qE -- "-only-testing:MaerTests/$suite( |$)" || wrong="$wrong $suite"; done
echo "$start_all" | grep -q "MaerTests/FakeLonely" && wrong="$wrong helper"
[ $rc_way = 0 ] || wrong="$wrong rc=$rc_way"
clear_stub; change docs/a.md "a line" "A document alone"
bash scripts/lauf.sh auswahl --basis HEAD~1 >/dev/null 2>&1; rc_way=$?
start_page="$(grep '^start' "$STUB/xcodebuild.log" 2>/dev/null | head -1)"
for suite in InnerTests ZetaTests; do echo "$start_page" | grep -qE -- "-only-testing:MaerTests/$suite( |$)" || wrong="$wrong page:$suite"; done
[ $rc_way = 0 ] || wrong="$wrong page:rc=$rc_way"
if [ -z "$wrong" ]; then ok "212 every suite of a selection reaches the run"; else fail "212 every suite of a selection reaches the run" "$wrong $start_all"; fi

# 213. A commit made while a run measures gets no note, and neither does a
# run that began on open files.
wrong=""
for way in "auswahl --basis $DEV_NOW" voll abschluss; do
    fresh_branch waehrend; clear_stub
    change Sources/Models/PlaybackSkip.swift "// measured" "A change that is measured"
    touch "$STUB/meanwhile"
    said="$(bash scripts/lauf.sh $way 2>&1)"; rc_way=$?
    [ "$(git log -1 --format=%s)" = "A commit during the run" ] || wrong="$wrong ${way%% *}-no-commit"
    { [ $rc_way -ne 0 ] && [ -z "$(git notes --ref=lauf show HEAD 2>/dev/null)" ] && echo "$said" | grep -q "waehrend des Laufs geaendert"; } || wrong="$wrong ${way%% *}(rc=$rc_way)"
done
fresh_branch waehrend-offen; clear_stub
echo "// open" >> Sources/Models/PlaybackSkip.swift; touch "$STUB/meanwhile"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
[ -z "$(git status --porcelain)" ] || wrong="$wrong open-stays"
[ -z "$(git notes --ref=lauf show HEAD 2>/dev/null)" ] || wrong="$wrong open(rc=$rc_way)"
# The same content at the end does not heal an open beginning.
fresh_branch waehrend-zurueck; clear_stub
echo "// open" >> Sources/Models/PlaybackSkip.swift; touch "$STUB/meanwhile-back"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
{ [ -z "$(git status --porcelain)" ] && [ -e "$STUB/meanwhile-back.done" ]; } || wrong="$wrong back-stays-open"
[ -z "$(git notes --ref=lauf show HEAD 2>/dev/null)" ] || wrong="$wrong back(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "213 a note goes only to the tree a run began at"; else fail "213 a note goes only to the tree a run began at" "$wrong"; fi

#=== Teil 6
# 216. A note without the cases of the packages, as a run script without the
# first stage writes it, is taken at no commit that holds the fences; at one
# from before them it is.
fresh_branch nachzug-altes-skript; clear_stub; wrong=""
change docs/a.md "an old script" "A commit an old script measured"
old_note() { git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen baum=$(git rev-parse 'HEAD^{tree}') $1" HEAD 2>/dev/null; }
judged() { said="$(bash scripts/lauf.sh vermerk "$(git rev-parse HEAD)" abschluss 27,18.6 2>&1)"; rc_way=$?; }
old_note "datum=2026-12-22T10:00:00"; judged
{ [ $rc_way = 1 ] && echo "$said" | grep -q "nennt keine Zaeune und Regeln"; } || wrong="$wrong without($rc_way)"
old_note "zaeune=0 regeln=2"; judged; [ $rc_way = 1 ] || wrong="$wrong none-ran($rc_way)"
old_note "zaeune=7 regeln=7"; judged; [ $rc_way = 0 ] || wrong="$wrong with($rc_way)"
git rm -q -r tools/fences; git commit -q --no-verify -m "A tree from before the fences"
old_note "datum=2026-12-22T10:00:00"; judged; [ $rc_way = 0 ] || wrong="$wrong before($rc_way)"
if [ -z "$wrong" ]; then ok "216 a note that names no fences is no note at a tree that holds them"; else fail "216 a note that names no fences is no note at a tree that holds them" "$wrong $said"; fi

# 221. A package that ran fewer cases than stand written is red; a mark in a
# string is no case.
fresh_branch stufe-anzahl; clear_stub; wrong=""
{ for i in 1 2 3 4 5 6 7; do printf '    @Test("%s") func case%s() {}\n' $i $i; done; printf '    let sample = "@Test(a)"\n'; } > tools/rules/Tests/RuleTests/ManyTests.swift
git add -A; git commit -q --no-verify -m "Seven cases"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
[ $rc_way = 0 ] || wrong="$wrong seven(rc=$rc_way)"
change tools/rules/Tests/RuleTests/ManyTests.swift '    @MainActor @Test("8") func case8() {}' "Eight cases"
said="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_way=$?
{ [ $rc_way -ne 0 ] && echo "$said" | grep -q "tools/rules: nur 7 von 8 Faellen gelaufen"; } || wrong="$wrong eight(rc=$rc_way)"
rm -f "$LAUF_ABLAGE"/rot-*.log
if [ -z "$wrong" ]; then ok "221 a package that ran fewer cases than written is red"; else fail "221 a package that ran fewer cases than written is red" "$wrong $said"; fi

# 218. A change of the two fences the commit hooks read runs both testbeds,
# although only a package changed, and a red one leaves no green note.
wrong=""
for file in TextGate/PublicReadmeFenceTests Repository/CommentReader; do
    fresh_branch nachzug-haken-quelle; clear_stub
    mkdir -p "$(dirname "tools/fences/Tests/FenceTests/$file")"
    change "tools/fences/Tests/FenceTests/$file.swift" "// a name" "A name the hooks read"
    bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
    { [ $rc_way = 0 ] && [ "$(bench_count hooks)" = 1 ] && [ "$(bench_count lauf)" = 1 ] && [ ! -e "$STUB/simctl.log" ] \
        && git notes --ref=lauf show HEAD 2>/dev/null | grep -q "laufzeiten=keine .*pruefstaende=hooks,lauf"; } || wrong="$wrong $file(rc=$rc_way)"
done
git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub; touch "$STUB/bench-red"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
{ [ $rc_way -ne 0 ] && ! git notes --ref=lauf show HEAD 2>/dev/null | grep -q "ergebnis=gruen"; } || wrong="$wrong red(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "218 the fences the hooks read run the testbeds of the hooks"; else fail "218 the fences the hooks read run the testbeds of the hooks" "$wrong"; fi

# 219. A changed helper selects the suites that use it, through another
# helper too, also one whose comment shows a case and one that stands in a
# suite; a changed string catalog selects the suites that name it.
fresh_branch nachzug-helfer; clear_stub; wrong=""
mkdir -p MaerTests/StandIns
printf 'struct FakeHost {}\n' > MaerTests/StandIns/FakeHost.swift
printf 'struct FakeServer { let host = FakeHost() }\nextension String {\n    static let fakeName = "a"\n}\n' > MaerTests/StandIns/FakeServer.swift
printf 'struct HostTests {\n    @Test func one() {}\n    let s = FakeServer()\n}\n' > MaerTests/HostTests.swift
printf 'struct NameTests {\n    @Test func one() {}\n    let n: String = .fakeName\n}\n' > MaerTests/NameTests.swift
printf 'struct WordTests {\n    @Test func one() {}\n    let file = "Sources/Localizable.xcstrings"\n}\n' > MaerTests/WordTests.swift
printf '/// Used so:\n///\n///     @Test("a case", .ownStores)\nstruct OwnStoresTrait {}\nextension Trait {\n    static var ownStores: Self { Self() }\n}\n' > MaerTests/StandIns/OwnStoresTrait.swift
printf 'struct StoreTests {\n    @Test("a", .ownStores) func one() {}\n}\n' > MaerTests/StoreTests.swift
printf 'struct BothTests {\n    @Test func one() {}\n    static func reader() {}\n}\n' > MaerTests/BothTests.swift
printf 'struct LeanTests {\n    @Test func one() { BothTests.reader() }\n}\n' > MaerTests/LeanTests.swift
echo '{}' > Sources/Localizable.xcstrings
git add -A; git commit -q --no-verify -m "Helpers and a catalog"
change MaerTests/StandIns/FakeHost.swift "// a line" "The inner helper"
said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)"
has "$said" "datei HostTests" || wrong="$wrong through-a-helper"
{ has "$said" "datei FakeHost" || has "$said" "datei FakeServer" || has "$said" "datei SoundCurveTests"; } && wrong="$wrong too-much"
change MaerTests/StandIns/FakeServer.swift "// a line" "The outer helper"
has "$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)" "datei NameTests" || wrong="$wrong member"
change MaerTests/StandIns/OwnStoresTrait.swift "// a line" "A helper that shows a case in its comment"
said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)"
{ has "$said" "datei StoreTests" && ! has "$said" "datei OwnStoresTrait"; } || wrong="$wrong sample-in-a-comment"
change MaerTests/BothTests.swift "// a line" "A suite that holds a helper"
said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)"
{ has "$said" "datei BothTests" && has "$said" "datei LeanTests"; } || wrong="$wrong helper-in-a-suite"
change Sources/Localizable.xcstrings "" "The catalog"
has "$(bash scripts/lauf.sh auswahl --basis HEAD~1 --nur-zeigen 2>&1)" "datei WordTests" || wrong="$wrong catalog"
if [ -z "$wrong" ]; then ok "219 a helper and a catalog select the suites that use them"; else fail "219 a helper and a catalog select the suites that use them" "$wrong $said"; fi

# 220. A run ended during the first stage leaves no program, no store, no
# lock and no note.
fresh_branch stufe-abbruch; clear_stub; wrong=""
change Sources/Models/PlaybackSkip.swift "// ended early" "A change whose first stage is ended"
echo 20 > "$STUB/swift-slow"
for way in auswahl zwischen; do
    rm -f "$STUB/swift.log"
    # reason: started in the background and ended by the case, which reads what the run left.
    bash scripts/lauf.sh $way >/dev/null 2>&1 &
    run=$!; for i in $(seq 1 100); do [ -s "$STUB/swift.log" ] && break; sleep 0.2; done
    kill -TERM "$run" 2>/dev/null; wait "$run" 2>/dev/null
    for i in $(seq 1 60); do pgrep -f "$STUB/swift" >/dev/null || break; sleep 0.2; done
    pgrep -f "$STUB/swift" >/dev/null && wrong="$wrong $way-program"
    [ -s "$STUB/swift.log" ] || wrong="$wrong $way-never-began"
    [ ! -e "$LAUF_BAU/stand/schloss" ] || wrong="$wrong $way-lock"
    [ -z "$(ls -A "$LAUF_ABLAGE" 2>/dev/null | grep -v '^rot-')" ] || wrong="$wrong $way-store"
    [ -z "$(git notes --ref=lauf show HEAD 2>/dev/null)" ] || wrong="$wrong $way-note"
done
if [ -z "$wrong" ]; then ok "220 a run ended in its first stage leaves nothing behind"; else fail "220 a run ended in its first stage leaves nothing behind" "$wrong"; fi
fresh_branch texte; clear_stub

# 211. wiederhole runs the packages only when no green mark of them stands
# for the same content: after a green selection they rest, after an open
# change or a new file they run, and a red stage leaves no mark. The staged
# change stays as it was.
fresh_branch nachzug-marke; clear_stub; rm -f "$marks_p"; wrong=""
change Sources/Models/PlaybackSkip.swift "// marked" "A change for the mark"
again() { rm -f "$STUB/swift.log"; bash scripts/lauf.sh wiederhole PlannedQueueTests 2 >/dev/null 2>&1; rc_way=$?; ran_p="$(cat "$STUB/swift.log" 2>/dev/null | wc -l | tr -d ' ')"; }
echo rules > "$STUB/swift-red"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
{ [ $rc_way -ne 0 ] && [ ! -e "$marks_p" ]; } || wrong="$wrong red-marked"
clear_stub; bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_way=$?
{ [ $rc_way = 0 ] && grep -q "^pakete baum=$(git rev-parse 'HEAD^{tree}') ergebnis=gruen .*zaeune=7 regeln=7" "$marks_p" 2>/dev/null; } || wrong="$wrong unmarked"
again; { [ $rc_way = 0 ] && [ "$ran_p" = 0 ] && grep -q '^start' "$STUB/xcodebuild.log"; } || wrong="$wrong marked($rc_way/$ran_p)"
echo "// open" >> Sources/Models/Lonely.swift
again; { [ $rc_way = 0 ] && [ "$ran_p" = 2 ]; } || wrong="$wrong open($rc_way/$ran_p)"
again; [ "$ran_p" = 0 ] || wrong="$wrong open-again($ran_p)"
echo "struct Fresh {}" > Sources/Models/Fresh.swift
again; [ "$ran_p" = 2 ] || wrong="$wrong new-file($ran_p)"
[ -z "$(git diff --cached --name-only)" ] || wrong="$wrong staged"
rm -f Sources/Models/Fresh.swift; git checkout -q -- .
again; [ "$ran_p" = 0 ] || wrong="$wrong back($ran_p)"
rm -f "$LAUF_ABLAGE"/rot-*.log
if [ -z "$wrong" ]; then ok "211 wiederhole runs the packages only without a green mark for the same content"; else fail "211 wiederhole runs the packages only without a green mark for the same content" "$wrong"; fi
fresh_branch texte; clear_stub

# 210. The lists of this tree name test files that are there, and the hooks
# read their names and shapes from files that are there.
wrong=""
for name in $(sed 's/#.*//' "$REAL/scripts/lauf/zaeune.txt" "$REAL/scripts/lauf/nur-voll.txt") $(sed 's/#.*//' "$REAL/scripts/lauf/karte.txt" | awk '{ for (i = 2; i <= NF; i++) print $i }'); do
    [ -n "$(find "$REAL/MaerTests" -name "$name.swift" | head -1)" ] || wrong="$wrong $name"
done
(unset MAER_ROLE_FENCE MAER_DECISION_FENCE; echo "A plain message" > "$WORK/plain.txt"; python3 -I -B "$REAL/scripts/hooks/rules.py" msg "$WORK/plain.txt") >/dev/null 2>&1; rc_way=$?
[ $rc_way = 0 ] || wrong="$wrong rules.py(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "210 the lists and the hooks name files that are there"; else fail "210 the lists and the hooks name files that are there" "$wrong"; fi

# 109. The selection of a change of a document, the changelog or a readme
# runs every suite that reads them: in a copy of the real tree, each path
# changed in turn; a reader names a path of the documents or asks for them.
# A new reader is chosen as well.
real_copy="$WORK/real-copy"
git clone -q --no-hardlinks "$REAL" "$real_copy" 2>/dev/null
cp -R "$REAL/scripts/." "$real_copy/scripts/"
printf 'struct ZZReaderProbeTests {\n    @Test func one() {}\n    let path = "docs/components.md"\n}\n' > "$real_copy/MaerTests/ZZReaderProbeTests.swift"
unchosen=""
for path in docs/components.md CHANGELOG.md README.md; do
    readers="$(cd "$real_copy" && grep -l -E 'needsTheDocs|"docs/|"CHANGELOG\.md"|"README' MaerTests/*.swift | xargs -n1 basename | sed 's/\.swift$//' | sort)"
    printf '%s\n' "a line" >> "$real_copy/$path"
    chosen="$(cd "$real_copy" && python3 -I scripts/lauf/auswahl.py --basis HEAD 2>&1 | sed -n 's/^datei //p' | sort)"
    (cd "$real_copy" && git checkout -q -- "$path")
    missing="$(comm -23 <(echo "$readers") <(echo "$chosen") | paste -sd ' ' -)"
    [ -n "$missing" ] && unchosen="$unchosen $path: $missing;"
done
rm -rf "$real_copy"
if [ -z "$unchosen" ]; then
    ok "109 a change of the documents runs every suite that reads them"
else
    fail "109 a change of the documents runs every suite that reads them" "$(echo "$unchosen" | cut -c1-600)"
fi

# The testbeds of the scripts in the note: a change of the hooks runs
# test-hooks.sh, a change of the run script or its selection test-lauf.sh,
# and the note says which ran; a run with the mark of a testbed runs none
# and says so, and no push takes that note.
# A log not written yet holds no call.
bench_calls() { cat "$STUB/bench.log" 2>/dev/null | grep -c "^bench $1 "; }
head_note() { git notes --ref=lauf show HEAD 2>/dev/null; }

# 110. A change beside the hooks runs both testbeds, and the note names
# them: the cases of pre-push are in test-lauf.sh.
fresh_branch bench-hooks; clear_stub
change scripts/hooks/bench-witness.txt "a line" "A line beside the hooks"
out_b1="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_b1=$?
if [ $rc_b1 = 0 ] && [ "$(bench_calls hooks)" = 1 ] && [ "$(bench_calls lauf)" = 1 ] && head_note | grep -q "pruefstaende=hooks,lauf"; then
    ok "110 a change of the hooks runs both testbeds and the note names them"
else
    fail "110 a change of the hooks runs both testbeds and the note names them" "rc=$rc_b1 hooks=$(bench_calls hooks) lauf=$(bench_calls lauf) note=$(head_note) $out_b1"
fi

# 111. A red testbed is a red of the selection: no green note, its red case named.
fresh_branch bench-lauf; clear_stub; touch "$STUB/bench-red"
change scripts/lauf/bench-witness.txt "a line" "A line beside the run script"
out_b2="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_b2=$?
if [ $rc_b2 -ne 0 ] && [ "$(bench_calls lauf)" = 1 ] && ! head_note | grep -q "ergebnis=gruen" && echo "$out_b2" | grep -q "a red case of lauf"; then
    ok "111 a red testbed of the scripts leaves no green note and names its case"
else
    fail "111 a red testbed of the scripts leaves no green note and names its case" "rc=$rc_b2 lauf=$(bench_calls lauf) note=$(head_note) $out_b2"
fi

# 112. A change without scripts runs no testbed of the scripts.
fresh_branch bench-none; clear_stub
change Sources/Models/PlaybackSkip.swift "// no scripts" "A change without scripts"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_b3=$?
if [ $rc_b3 = 0 ] && [ ! -s "$STUB/bench.log" ]; then
    ok "112 a change without scripts runs no testbed of the scripts"
else
    fail "112 a change without scripts runs no testbed of the scripts" "rc=$rc_b3 $(cat "$STUB/bench.log" 2>/dev/null)"
fi

# 113. Both touched: both run, the note names both.
fresh_branch bench-both; clear_stub
change scripts/hooks/bench-witness.txt "a line" "A line beside the hooks"
change scripts/lauf/bench-witness.txt "a line" "A line beside the run script"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_b4=$?
if [ $rc_b4 = 0 ] && [ "$(bench_calls hooks)" = 1 ] && [ "$(bench_calls lauf)" = 1 ] && head_note | grep -q "pruefstaende=hooks,lauf"; then
    ok "113 a change of both runs both testbeds"
else
    fail "113 a change of both runs both testbeds" "rc=$rc_b4 hooks=$(bench_calls hooks) lauf=$(bench_calls lauf) note=$(head_note)"
fi

# 114. With the mark of a run inside a testbed no testbed starts, and the
# note says the mark was set.
fresh_branch bench-mark; clear_stub
change scripts/lauf/bench-witness.txt "a line" "A line beside the run script"
LAUF_IM_PRUEFSTAND=1 bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_b5=$?
if [ ! -s "$STUB/bench.log" ] && head_note | grep -q "pruefstaende=marke"; then
    ok "114 under the mark of a testbed no testbed starts and the note says so"
else
    fail "114 under the mark of a testbed no testbed starts and the note says so" "rc=$rc_b5 $(cat "$STUB/bench.log" 2>/dev/null) note=$(head_note)"
fi

# 115. No push takes a note made under the mark: the final run under the
# mark, then push zweig is refused and says why.
clear_stub
LAUF_IM_PRUEFSTAND=1 bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc_b6=$?
out_b6="$(bash scripts/lauf.sh push zweig 2>&1)"; rc_b6p=$?
dev_before="$(remote_ref refs/heads/dev)"
out_b6d="$(bash scripts/lauf.sh push dev 2>&1)"; rc_b6d=$?
if head_note | grep -q "art=abschluss.*pruefstaende=marke" && [ $rc_b6p -ne 0 ] && echo "$out_b6" | grep -q "marke" && [ -z "$(remote_ref refs/heads/bench-mark)" ] \
    && [ $rc_b6d -ne 0 ] && echo "$out_b6d" | grep -q "marke" && [ "$(remote_ref refs/heads/dev)" = "$dev_before" ]; then
    ok "115 no push takes a note made under the mark of a testbed"
else
    fail "115 no push takes a note made under the mark of a testbed" "rc=$rc_b6 zweig=$rc_b6p dev=$rc_b6d note=$(head_note) $out_b6 / $out_b6d"
fi

# 116. zwischen runs the testbeds as the selection does.
fresh_branch bench-zwischen; clear_stub
change scripts/hooks/bench-witness.txt "a line" "A line beside the hooks"
change Sources/Models/PlaybackSkip.swift "// head" "The head after it"
# An invented setting of the run script, set around the run: it must not
# reach the testbed, as no setting of the run around it does.
LAUF_ERFUNDEN_ZEUGE=ja bash scripts/lauf.sh zwischen >/dev/null 2>&1; rc_b7=$?
# The testbed runs under the mark and without the settings of the run
# around it: under zwischen a testbed of the run script would note no red
# of its own witnesses (measured 22.12.2026, every R8 case of the real
# testbed red).
if [ "$(bench_calls hooks)" -ge 1 ] && git notes --ref=lauf show HEAD~1 2>/dev/null | grep -q "pruefstaende=hooks" \
    && ! grep "^bench hooks " "$STUB/bench.log" | grep -vqx "bench hooks mark=1 zwischen= erfunden="; then
    ok "116 zwischen runs the testbeds of the scripts"
else
    fail "116 zwischen runs the testbeds of the scripts" "rc=$rc_b7 hooks=$(bench_calls hooks) $(cat "$STUB/bench.log" 2>/dev/null) $(git notes --ref=lauf show HEAD~1 2>/dev/null)"
fi

# 117. A red commit of only a testbed of the scripts notes its red in the
# form of a red of the suite, and the push reads it as a proven red.
fresh_branch bench-r8; clear_stub; touch "$STUB/bench-red"
change scripts/lauf/test-lauf.sh "# a red witness of the run script" "Red: a witness of the run script"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_b8=$?
red_bench="$(head_note)"
clear_stub
change scripts/lauf.sh "# the code of the witness" "The code of the witness"
bash scripts/lauf.sh abschluss >/dev/null 2>&1; rc_b8a=$?
out_b8="$(bash scripts/lauf.sh push zweig 2>&1)"; rc_b8p=$?
if [ $rc_b8 -ne 0 ] && echo "$red_bench" | grep -qE "art=rot gebaut=ja gelaufen=3 rot=1 .*pruefstand=lauf" && [ $rc_b8p = 0 ]; then
    ok "117 a red commit of a testbed notes a proven red the push takes"
else
    fail "117 a red commit of a testbed notes a proven red the push takes" "rc=$rc_b8 note=$red_bench abschluss=$rc_b8a push=$rc_b8p $out_b8"
fi

# 118. A testbed that ends without its last line is neither green nor a red.
fresh_branch bench-abort; clear_stub; touch "$STUB/bench-abort"
change scripts/lauf/test-lauf.sh "# an aborted witness" "Red: an aborted witness"
out_b9="$(bash scripts/lauf.sh auswahl --basis "$DEV_NOW" 2>&1)"; rc_b9=$?
if [ $rc_b9 -ne 0 ] && [ -z "$(head_note)" ] && echo "$out_b9" | grep -q "failures"; then
    ok "118 a testbed without its last line notes neither green nor red"
else
    fail "118 a testbed without its last line notes neither green nor red" "rc=$rc_b9 note=$(head_note) $out_b9"
fi
# 119. lauf.sh texte leaves the testbeds to the selection, which runs them
# for the same commit and notes nothing green when one is red.
fresh_branch bench-texte; clear_stub
printf '%s\n' "a line beside the hooks" >> scripts/hooks/bench-witness.txt
printf '%s\n' "a line of the documents" >> docs/a.md
git add scripts/hooks/bench-witness.txt docs/a.md
marks_b="$(git rev-parse --path-format=absolute --git-common-dir)/lauf/texte"
rm -f "$marks_b"; touch "$STUB/bench-red"
bash scripts/lauf.sh texte >/dev/null 2>&1; rc_b10=$?
texte_b10="$(bench_calls hooks)"
git commit -q --no-verify -m "A line beside the hooks and one of the documents"
bash scripts/lauf.sh auswahl --basis "$DEV_NOW" >/dev/null 2>&1; rc_b10s=$?
if [ $rc_b10 = 0 ] && [ "$texte_b10" = 0 ] && [ $rc_b10s -ne 0 ] && [ "$(bench_calls hooks)" = 1 ] && ! head_note | grep -q "ergebnis=gruen"; then
    ok "119 the text gate leaves the testbeds to the selection"
else
    fail "119 the text gate leaves the testbeds to the selection" "texte=$rc_b10/$texte_b10 auswahl=$rc_b10s hooks=$(bench_calls hooks) note=$(head_note)"
fi
rm -f "$marks_b"
restore_dev; clear_stub

# 120. auswahl and voll run the suite through the one entry `measured`, whose
# testbeds hold the note. Beside it stand wiederhole, which notes nothing,
# rotbeweis, which notes a red and never a green, and the final runs: they
# say the mark of a testbed before their note and ask the testbeds after it.
direct_runs() {
    awk '/^[a-z_]+\(\) *\{/ { fn = $1 } /^[a-z|]+\)$/ { fn = $1 }
         /(^|[^_a-z])run_tests / && !/run_tests\(\)/ && !/^[ \t]*#/ && fn != "measured()" && fn != "wiederhole)" && fn != "rotbeweis)" && fn != "abschluss)" { print NR }' "$1"
}
direct="$(direct_runs "$REAL/scripts/lauf.sh")"
way_of() { sed -n "/^$1)\$/,/^    ;;\$/p" "$REAL/scripts/lauf.sh"; }
green_there="$(way_of rotbeweis | grep -cE 'note_measured|write_note|ergebnis=gruen')"
probe_runs="$WORK/direct-probe.sh"
printf '%s\n' 'measured() {' '    run_tests "$@"' '}' 'auswahl)' '    run_tests "$SIM"' '    ;;' > "$probe_runs"
final_order=""
for way in abschluss verteilt; do
    final_order="$final_order$(way_of $way | grep -oE '^    (benches_marked|note_measured|benches_own_note)' | tr -d '\n ') "
done
if [ -z "$direct" ] && [ -n "$(way_of rotbeweis)" ] && [ "$green_there" = 0 ] && [ "$(direct_runs "$probe_runs" | paste -sd ',' -)" = "5" ] \
    && [ "$final_order" = "benches_markednote_measuredbenches_own_note benches_markednote_measuredbenches_own_note " ]; then
    ok "120 every way to a note asks the testbeds: before it, or a final run after it"
else
    fail "120 every way to a note asks the testbeds: before it, or a final run after it" "direct at $(echo $direct | tr ' ' ','); green in rotbeweis: $green_there; probe: $(direct_runs "$probe_runs" | paste -sd ',' -); final: $final_order"
fi

# The throwaway worktrees of lauf.sh: one that cannot be removed is said
# with its path, the trap at the end tries again, and the run ends with 6
# while its result stands; an aborted zwischen leaves none, and a failed add
# leaves no place behind.
# The runs of these cases put their throwaway worktrees into a place of
# their own; a worktree whose removal failed is no longer listed by git, only
# its folder stays, so both are read.
wt_places="$WORK/wt-places"; mkdir -p "$wt_places"
throwaways() {
    { git worktree list --porcelain | sed -n 's/^worktree //p' | grep -F "$wt_places/"
      find "$wt_places" -mindepth 1 -maxdepth 1 -name 'lauf-*' 2>/dev/null; } | sort -u
}
unpin() {
    local place
    for place in $(throwaways); do chflags -R nouchg "$place" 2>/dev/null; rm -rf "$place"; done
    git worktree prune
}

# 121. texte adds no worktree: its standing tree is none, so nothing of it
# can stay behind in the list of git.
fresh_branch wt-texte; clear_stub; unpin
printf '%s\n' "a line of the documents" >> docs/a.md; git add docs/a.md
marks_w="$(git rev-parse --path-format=absolute --git-common-dir)/lauf/texte"; rm -f "$marks_w"
trees_before="$(git worktree list --porcelain)"
TMPDIR="$wt_places" bash scripts/lauf.sh texte >/dev/null 2>&1; rc_w1=$?
if [ $rc_w1 = 0 ] && [ "$(git worktree list --porcelain)" = "$trees_before" ] && [ -z "$(throwaways)" ] \
    && [ ! -e "$LAUF_BAU/stand/schloss" ] && [ -z "$(git status --porcelain | grep -v '^M  docs/a.md$')" ]; then
    ok "121 texte adds no worktree and leaves the tree and its lock as they were"
else
    fail "121 texte adds no worktree and leaves the tree and its lock as they were" "rc=$rc_w1 $(git worktree list) $(git status --porcelain)"
fi
git reset -q --hard HEAD; rm -f "$marks_w"

# 122. zwischen: the same, with the path, its note written, the run ends with 6.
fresh_branch wt-zwischen; clear_stub; unpin
change Sources/Models/PlaybackSkip.swift "// pinned" "A change in a pinned worktree"
touch "$STUB/pin"
out_w2="$(TMPDIR="$wt_places" bash scripts/lauf.sh zwischen 2>&1)"; rc_w2=$?
left_w2="$(throwaways | head -1)"
if [ $rc_w2 = 6 ] && [ -n "$left_w2" ] && echo "$out_w2" | grep -q "Wegwerf-Worktree blieb stehen: $left_w2" && [ -n "$(head_note)" ]; then
    ok "122 zwischen says a worktree it cannot remove and ends with 6"
else
    fail "122 zwischen says a worktree it cannot remove and ends with 6" "rc=$rc_w2 left=$left_w2 note=$(head_note) $(echo "$out_w2" | tail -3)"
fi
unpin

# 123. zwischen ended by TERM during a selection leaves no worktree.
fresh_branch wt-term; clear_stub; unpin
change Sources/Models/PlaybackSkip.swift "// ended" "A change whose selection is ended"
# reason: started in the background and ended by the case, which reads what the run left.
TMPDIR="$wt_places" LAUF_STUB_SLEEP=20 bash scripts/lauf.sh zwischen >/dev/null 2>&1 &
run=$!; for i in $(seq 1 50); do [ -n "$(throwaways)" ] && break; sleep 0.2; done
sleep 1; kill -TERM "$run"; wait "$run" 2>/dev/null
for i in $(seq 1 25); do pgrep -f "LAUF_STUB_SLEEP|stub/xcodebuild" >/dev/null || break; sleep 0.2; done
left_w3="$(throwaways)"
if [ -z "$left_w3" ]; then
    ok "123 an ended zwischen leaves no worktree"
else
    fail "123 an ended zwischen leaves no worktree" "left: $left_w3"
fi
unpin

# 124. Guard: a normal texte and zwischen leave no worktree.
fresh_branch wt-normal; clear_stub; unpin
change Sources/Models/PlaybackSkip.swift "// normal" "A normal change"
TMPDIR="$wt_places" bash scripts/lauf.sh zwischen >/dev/null 2>&1; rc_w4=$?
printf '%s\n' "another line of the documents" >> docs/a.md; git add docs/a.md
TMPDIR="$wt_places" bash scripts/lauf.sh texte >/dev/null 2>&1; rc_w4t=$?
left_w4="$(throwaways)"
if [ $rc_w4 = 0 ] && [ $rc_w4t = 0 ] && [ -z "$left_w4" ]; then
    ok "124 a normal texte and zwischen leave no worktree"
else
    fail "124 a normal texte and zwischen leave no worktree" "zwischen=$rc_w4 texte=$rc_w4t left: $left_w4"
fi
git reset -q --hard HEAD; unpin

# 125. Every removal of a worktree in lauf.sh has a consequence when it
# fails: an || on its line that does more than swallow (|| true, || : do
# not count). In the testbeds a removal may instead carry a reason comment
# on the line above (their worktrees lie in their own work folder, which
# their trap deletes whole); the case names each such place by file and
# line. In lauf.sh no reason counts.
# removals <file> <may-reason>: prints "line bare" or "line reason" for
# every git worktree remove without a consequence.
removals() {
    python3 -I - "$1" "$2" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
for i, line in enumerate(lines):
    # A call inside single quotes is text (a probe, a pattern), not a call.
    code = re.sub(r"'[^']*'", "''", line)
    if code.strip().startswith("#") or not re.search(r"(^|&&|;|\bthen\b|\()\s*(\S+=\S+\s+)*git(\s+-C\s+\S+)?\s+worktree\s+remove\b", code):
        continue
    after = code.split("||", 1)[1].strip() if "||" in code else ""
    if after and not re.match(r"(true|:)(\s|;|$)", after):
        continue
    if sys.argv[2] == "1" and i > 0 and lines[i - 1].strip().startswith("# reason:"):
        print(f"{i + 1} reason")
    else:
        print(f"{i + 1} bare")
PY
}
probe_rm="$WORK/remove-probe.sh"
printf '%s\n' 'git worktree remove --force "$a" >/dev/null 2>&1' 'git worktree remove --force "$b" || say "stays: $b"' \
    'git worktree remove --force "$c" || true' '# reason: in the work folder' 'git worktree remove --force "$d"' \
    '[ -n "$e" ] && git -C "$f" worktree remove --force "$e" >/dev/null 2>&1' > "$probe_rm"
bare_w5=""; reasons_w5=""
for f in scripts/lauf.sh:0 scripts/hooks/test-hooks.sh:1 scripts/lauf/test-lauf.sh:1; do
    file="${f%:*}"; may="${f##*:}"
    while read -r n kind; do
        [ -n "$n" ] || continue
        if [ "$kind" = bare ]; then bare_w5="$bare_w5 $file:$n"; else reasons_w5="$reasons_w5 $file:$n"; fi
    done < <(removals "$REAL/$file" "$may")
done
probe_got="$(removals "$probe_rm" 1 | paste -sd ',' -)"
if [ -z "$bare_w5" ] && [ "$probe_got" = "1 bare,3 bare,5 reason,6 bare" ]; then
    ok "125 every removal of a worktree says when it fails; with a reason in the testbeds:$reasons_w5"
else
    fail "125 every removal of a worktree says when it fails" "without a consequence:$bare_w5; with a reason:$reasons_w5; probe: $probe_got"
fi

# 126. A failed add in zwischen leaves no place and no worktree behind (the
# hook after the checkout fails, set for this call only).
fresh_branch wt-add; clear_stub; unpin
change Sources/Models/PlaybackSkip.swift "// no add" "A change whose worktree cannot be added"
failing_hooks="$WORK/failing-hooks"; mkdir -p "$failing_hooks"
printf '#!/bin/sh\nexit 1\n' > "$failing_hooks/post-checkout"; chmod +x "$failing_hooks/post-checkout"
places="$WORK/places"; rm -rf "$places"; mkdir -p "$places"
out_w6="$(TMPDIR="$places" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$failing_hooks" bash scripts/lauf.sh zwischen 2>&1)"; rc_w6=$?
left_w6="$(ls -A "$places")$(throwaways)"
if [ $rc_w6 -ne 0 ] && [ -z "$left_w6" ]; then
    ok "126 a failed add in zwischen leaves no place behind"
else
    fail "126 a failed add in zwischen leaves no place behind" "rc=$rc_w6 left: $left_w6 $(echo "$out_w6" | tail -2)"
fi
unpin; restore_dev; clear_stub

# The hook reads the note of the final run through lauf.sh, the one judge
# of notes (note_ok): a note made under the mark of a testbed is taken
# neither for dev nor for a release, and a hook that cannot ask refuses.
# Each case calls the hook as git does, with LAUF_PUSH set by hand.
fresh_branch hook-note; clear_stub
change Sources/Models/PlaybackSkip.swift "// a marked final run" "A change with a marked final run"
marked_c="$(git rev-parse HEAD)"
git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse 'HEAD^{tree}') datum=2026-12-22T10:00:00 pruefstaende=marke" HEAD
change Sources/Models/PlaybackSkip.swift "// a clean final run" "A change with a clean final run"
clean_c="$(git rev-parse HEAD)"; doc_note "$clean_c"
git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse 'HEAD^{tree}') datum=2026-12-22T10:00:00 pruefstaende=lauf" HEAD
hook_push() { # <hooks dir> <ref> <sha> [release]
    printf '%s %s %s %s\n' "$3" "$3" "$2" "$( [ "$2" = refs/heads/dev ] && echo "$DEV_NOW" || echo 0000000000000000000000000000000000000000)" \
        | LAUF_PUSH=1 LAUF_RELEASE="${4:-}" bash "$1/pre-push" origin "$WORK/origin.git" 2>&1
}

# 127. dev: the marked note is refused, the mark named.
out_m1="$(hook_push scripts/hooks refs/heads/dev "$marked_c")"; rc_m1=$?
if [ $rc_m1 -ne 0 ] && echo "$out_m1" | grep -q "marke"; then
    ok "127 the hook refuses a marked final run for dev"
else
    fail "127 the hook refuses a marked final run for dev" "rc=$rc_m1 $out_m1"
fi

# 128. dev: the same note without the mark goes through.
out_m2="$(hook_push scripts/hooks refs/heads/dev "$clean_c")"; rc_m2=$?
if [ $rc_m2 = 0 ]; then
    ok "128 the hook takes a clean final run for dev"
else
    fail "128 the hook takes a clean final run for dev" "rc=$rc_m2 $out_m2"
fi

# 129. A release: the marked note is refused for its tag, the mark named.
out_m3="$(hook_push scripts/hooks refs/tags/v9.8 "$marked_c" v9.8)"; rc_m3=$?
if [ $rc_m3 -ne 0 ] && echo "$out_m3" | grep -q "marke"; then
    ok "129 the hook refuses a marked final run for a release"
else
    fail "129 the hook refuses a marked final run for a release" "rc=$rc_m3 $out_m3"
fi

# 130. A release: the clean note goes through.
out_m4="$(hook_push scripts/hooks refs/tags/v9.8 "$clean_c" v9.8)"; rc_m4=$?
if [ $rc_m4 = 0 ]; then
    ok "130 the hook takes a clean final run for a release"
else
    fail "130 the hook takes a clean final run for a release" "rc=$rc_m4 $out_m4"
fi

# 131. lauf.sh vermerk gives the judgement of note_ok: 0 with a fitting
# green note, 1 without, 1 with the mark, each with its reason.
out_v1="$(bash scripts/lauf.sh vermerk "$clean_c" abschluss 27,18.6 2>&1)"; rc_v1=$?
out_v2="$(bash scripts/lauf.sh vermerk "$DEV_NOW" abschluss 27,18.6 2>&1)"; rc_v2=$?
out_v3="$(bash scripts/lauf.sh vermerk "$marked_c" abschluss 27,18.6 2>&1)"; rc_v3=$?
if [ $rc_v1 = 0 ] && [ $rc_v2 = 1 ] && echo "$out_v2" | grep -q "Vermerk" && [ $rc_v3 = 1 ] && echo "$out_v3" | grep -q "marke"; then
    ok "131 lauf.sh vermerk judges a note as note_ok does"
else
    fail "131 lauf.sh vermerk judges a note as note_ok does" "clean=$rc_v1 none=$rc_v2 marked=$rc_v3 $out_v2 / $out_v3"
fi

# 132. The hook reads no note itself.
notes_reads() { grep -n 'git notes' "$1" | grep -v '^[0-9]*: *#' | cut -d: -f1; }
# The probe is a copy of the hook itself with a comment and a read at its end.
probe_notes="$WORK/notes-probe.sh"
{ cat "$REAL/scripts/hooks/pre-push"; printf '%s\n' '# git notes named in a comment' 'git notes --ref=lauf show "$c"'; } > "$probe_notes"
if [ -z "$(notes_reads "$REAL/scripts/hooks/pre-push")" ] && [ "$(notes_reads "$probe_notes")" = "$(wc -l < "$probe_notes" | tr -d ' ')" ]; then
    ok "132 the hook reads notes only through lauf.sh"
else
    fail "132 the hook reads notes only through lauf.sh" "reads at $(notes_reads "$REAL/scripts/hooks/pre-push" | paste -sd ',' -); probe: $(notes_reads "$probe_notes" | paste -sd ',' -)"
fi

# 133. A hook that cannot ask lauf.sh refuses, also for a clean note.
lonely="$WORK/lonely/hooks"; rm -rf "$WORK/lonely"; mkdir -p "$lonely"
cp scripts/hooks/* "$lonely/"
out_m5="$(hook_push "$lonely" refs/heads/dev "$clean_c")"; rc_m5=$?
if [ $rc_m5 -ne 0 ] && echo "$out_m5" | grep -q "konnte nicht fragen"; then
    ok "133 a hook without lauf.sh beside it refuses"
else
    fail "133 a hook without lauf.sh beside it refuses" "rc=$rc_m5 $out_m5"
fi
# The hook asks lauf.sh, and only an answer counts: a line that repeats the
# whole question (the command and every argument) with yes or no, and the
# return that belongs to it. A bare 0 is no answer: an empty lauf.sh ended
# with 0 and let a commit without a note through as one from before the
# script (measured 22.12.2026).
# fake_hooks <name>: the hooks with the lauf.sh on standard input beside them.
fake_hooks() {
    local dir="$WORK/ask/$1"
    rm -rf "$dir"; mkdir -p "$dir/hooks"
    cp scripts/hooks/* "$dir/hooks/"; cat > "$dir/lauf.sh"
    echo "$dir/hooks"
}
could_not_ask() { echo "$1" | grep -q "konnte nicht fragen" && ! echo "$1" | grep -qF "aufraeumen [Zweig"; }
fresh_branch ask-none; clear_stub
change Sources/Models/PlaybackSkip.swift "// no final run" "A change without a final run"
bare_c="$(git rev-parse HEAD)"

# 134. A lauf.sh without the command for the note: refused, said as a
# question that could not be asked, without the usage of lauf.sh.
h="$(sed 's/^vermerk)$/vermerk-missing)/' scripts/lauf.sh | fake_hooks nocommand)"
out_a1="$(hook_push "$h" refs/heads/dev "$clean_c")"; rc_a1=$?
if ! grep -q '^vermerk)$' "$h/../lauf.sh" && [ $rc_a1 -ne 0 ] && could_not_ask "$out_a1"; then
    ok "134 a lauf.sh without the command is a question not asked"
else
    fail "134 a lauf.sh without the command is a question not asked" "rc=$rc_a1 $out_a1"
fi

# 135. A lauf.sh that ends with 2: the same.
h="$(echo 'exit 2' | fake_hooks two)"
out_a2="$(hook_push "$h" refs/heads/dev "$clean_c")"; rc_a2=$?
if [ $rc_a2 -ne 0 ] && could_not_ask "$out_a2"; then
    ok "135 a lauf.sh that ends with 2 is a question not asked"
else
    fail "135 a lauf.sh that ends with 2 is a question not asked" "rc=$rc_a2 $out_a2"
fi

# 136. A lauf.sh that ends with 0 and does not answer this question: empty,
# other words, yes to another commit, yes to a question with one argument
# less. For a commit without a note, one with a marked note, and a branch
# with code before its test (R8).
h_empty="$(printf '' | fake_hooks empty)"
h_words="$(echo 'echo "all is well"' | fake_hooks words)"
cat > "$WORK/fake-other.sh" <<FAKE
args="\$*"
for a in "\$@"; do [ \${#a} = 40 ] && args="\${args/\$a/$DEV_NOW}"; done
echo "antwort \$args: ja"
FAKE
cat > "$WORK/fake-less.sh" <<'FAKE'
[ "$1" = vor-dem-skript ] && { echo "antwort $*: nein, no"; exit 1; }
echo "antwort $1 ${!#}: ja"
FAKE
h_other="$(fake_hooks other < "$WORK/fake-other.sh")"
h_less="$(fake_hooks less < "$WORK/fake-less.sh")"
through=""
for kind in empty words other less; do
    eval "h=\$h_$kind"
    for ask in "none refs/heads/dev $bare_c" "marked refs/heads/dev $marked_c" "r8 refs/heads/ask-none $bare_c"; do
        read -r what ref sha <<< "$ask"
        out_a3="$(hook_push "$h" "$ref" "$sha")"; rc_a3=$?
        { [ $rc_a3 -ne 0 ] && could_not_ask "$out_a3"; } || through="$through $kind/$what(rc=$rc_a3)"
    done
done
if [ -z "$through" ]; then
    ok "136 a 0 without the answer to this question is no yes"
else
    fail "136 a 0 without the answer to this question is no yes" "taken or said otherwise:$through"
fi

# 137. Guard: a missing note is said as a missing note, not as a question
# that could not be asked.
out_a4="$(hook_push scripts/hooks refs/heads/dev "$bare_c")"; rc_a4=$?
if [ $rc_a4 -ne 0 ] && echo "$out_a4" | grep -q "kein Vermerk" && ! echo "$out_a4" | grep -q "konnte nicht fragen"; then
    ok "137 a missing note is said as one"
else
    fail "137 a missing note is said as one" "rc=$rc_a4 $out_a4"
fi

# 138. Guard: a real commit from before the script still goes through (the
# repository of case 57).
out_a5="$(cd "$OLDREPO" && printf '%s %s refs/heads/dev %s\n' "$OLD" "$OLD" 0000000000000000000000000000000000000000 \
    | LAUF_PUSH=1 bash scripts/hooks/pre-push origin "$WORK/old-origin.git" 2>&1)"; rc_a5=$?
if [ $rc_a5 = 0 ]; then
    ok "138 a commit from before the script goes through the hook"
else
    fail "138 a commit from before the script goes through the hook" "rc=$rc_a5 $out_a5"
fi

# 139. Guard: main at a release, the marked note refused and named, the
# clean one taken.
git tag v9.71 "$marked_c"; git tag v9.72 "$clean_c"
out_a6="$(hook_push scripts/hooks refs/heads/main "$marked_c" v9.71)"; rc_a6=$?
out_a6c="$(hook_push scripts/hooks refs/heads/main "$clean_c" v9.72)"; rc_a6c=$?
git tag -d v9.71 v9.72 >/dev/null
if [ $rc_a6 -ne 0 ] && echo "$out_a6" | grep -q "marke" && [ $rc_a6c = 0 ]; then
    ok "139 main at a release takes only a clean final run"
else
    fail "139 main at a release takes only a clean final run" "marked=$rc_a6 $out_a6 / clean=$rc_a6c $out_a6c"
fi

# 140. The answers of lauf.sh repeat the whole question, with 0 for yes and
# 1 for no; a wrong call ends with 2 and answers nothing.
said() { # <want rc> <want line, a prefix for no> <args of lauf.sh...>
    local want="$1" line="$2" got rc; shift 2
    got="$(bash scripts/lauf.sh "$@" 2>/dev/null)"; rc=$?
    case "$line" in
        *": ja") [ "$got" = "$line" ] ;;
        "") [ -z "$got" ] ;;
        *) [ "${got#"$line"}" != "$got" ] && [ "$(echo "$got" | wc -l | tr -d ' ')" = 1 ] ;;
    esac && [ $rc = "$want" ] || wrong="$wrong [$*: rc=$rc $got]"
}
wrong=""
said 0 "antwort vermerk $clean_c abschluss 27,18.6: ja" vermerk "$clean_c" abschluss 27,18.6
said 1 "antwort vermerk $marked_c abschluss 27,18.6: nein, " vermerk "$marked_c" abschluss 27,18.6
said 1 "antwort vermerk $bare_c abschluss 27,18.6: nein, " vermerk "$bare_c" abschluss 27,18.6
said 2 "" vermerk
said 1 "antwort vor-dem-skript $clean_c: nein, " vor-dem-skript "$clean_c"
said 0 "antwort r8 form-ask $bare_c: ja" r8 form-ask "$bare_c"
said 1 "antwort r8 ask-none $bare_c: nein, " r8 ask-none "$bare_c"
if [ -z "$wrong" ]; then
    ok "140 lauf.sh answers the hook with the whole question"
else
    fail "140 lauf.sh answers the hook with the whole question" "$wrong"
fi

# 141. The hook starts a script only in ask. The probes are lines in a copy
# of the hook itself, one per form of the call.
calls_outside_ask() {
    awk '/^[a-z_]+\(\) *\{/ { fn = $1 } /^\}/ { fn = "" }
         /^[ \t]*#/ { next }
         fn != "ask()" && (/(^|[ \t;&|!(])(bash|sh|env|exec|source)[ \t]/ || /"\$\{?lauf\}?"[ \t]+[a-z]/ || /lauf\.sh"[ \t]+[a-z"$]/) { print NR }' "$1"
}
unseen=""
for form in 'bash "$HOOKS/../lauf.sh" r8 a b' 'if ! bash "$lauf" vermerk a b; then :; fi' 'why="$(bash "$lauf" r8 a b)"' '"$lauf" r8 a b'; do
    { cat "$REAL/scripts/hooks/pre-push"; echo "$form"; } > "$WORK/ask-probe.sh"
    calls_outside_ask "$WORK/ask-probe.sh" | grep -qx "$(wc -l < "$WORK/ask-probe.sh" | tr -d ' ')" || unseen="$unseen [$form]"
done
outside="$(calls_outside_ask "$REAL/scripts/hooks/pre-push" | paste -sd ',' -)"
if [ -z "$outside" ] && [ -z "$unseen" ] && grep -q '^ask() {' "$REAL/scripts/hooks/pre-push"; then
    ok "141 the hook asks lauf.sh only in one place"
else
    fail "141 the hook asks lauf.sh only in one place" "outside ask at $outside; probes not seen:$unseen"
fi

# The hook asks rules.py for the message of every new commit, and only an
# answer counts, as with the two commit hooks (their cases, and the fence of
# the one call, are in test-hooks.sh). The branches are named form-, so the
# order of R8 lets them through and only the message decides.
fresh_branch form-rules-bad; clear_stub
change Sources/Models/PlaybackSkip.swift "// a dash" "The row — four buttons"
dash_c="$(git rev-parse HEAD)"
fresh_branch form-rules-good
change Sources/Models/PlaybackSkip.swift "// no dash" "The row has four buttons"
plain_c="$(git rev-parse HEAD)"
rules_hooks() { fake_hooks "$1" < scripts/lauf.sh; }
ask_push() { # <hooks dir> <bad|good>: RC and SAID of the push of that branch
    local sha="$dash_c"; [ "$2" = good ] && sha="$plain_c"
    SAID="$(hook_push "$1" "refs/heads/form-rules-$2" "$sha")"; RC=$?
}
rules_not_asked() { [ "$RC" -ne 0 ] && echo "$SAID" | grep -q "could not ask" || wrong="$wrong $1(rc=$RC)"; }
rules_verdict() { if [ -z "$wrong" ]; then ok "$1"; else fail "$1" "taken or said otherwise:$wrong"; fi; }
answering() { # <dir> <word> <end>: a rules.py that repeats the question
    printf 'import sys\nprint("answer " + " ".join(sys.argv[1:]) + ": %s")\nsys.exit(%s)\n' "$2" "$3" > "$1/rules.py"
}

# 142. An empty rules.py.
wrong=""; h="$(rules_hooks r-empty)"; : > "$h/rules.py"
ask_push "$h" bad; rules_not_asked empty
rules_verdict "142 pre-push: an empty rules.py is a question not asked"

# 143. A 0 without the answer to this question.
wrong=""; h="$(rules_hooks r-other)"
echo 'print("all is well")' > "$h/rules.py"; ask_push "$h" bad; rules_not_asked words
sed '/^if __name__/,$d' scripts/hooks/rules.py > "$h/rules.py"; ask_push "$h" bad; rules_not_asked nomain
echo 'print("answer msg /another/file: clean")' > "$h/rules.py"; ask_push "$h" bad; rules_not_asked other-file
echo 'print("answer staged: clean")' > "$h/rules.py"; ask_push "$h" bad; rules_not_asked other-kind
answering "$h" 'clean\nand more' 0; ask_push "$h" bad; rules_not_asked a-line-more
rules_verdict "143 pre-push: a 0 without the answer to this question is no yes"

# 144. The answer and the return belong together.
wrong=""
for pair in "clean 1" "clean 3" "refused 0" "refused 2"; do
    answering "$h" ${pair% *} ${pair#* }; ask_push "$h" bad; rules_not_asked "${pair% *}-${pair#* }"
done
rules_verdict "144 pre-push: an answer whose return says otherwise is none"

# 145. Guard: the same made answer with its own return is taken.
wrong=""; answering "$h" clean 0; ask_push "$h" bad
[ $RC = 0 ] || wrong="$wrong clean-0(rc=$RC)"
answering "$h" refused 1; ask_push "$h" bad
{ [ $RC -ne 0 ] && ! echo "$SAID" | grep -q "could not ask"; } || wrong="$wrong refused-1(rc=$RC)"
rules_verdict "145 pre-push: an answer with its own return is taken"

# 146. rules.py missing, the list of names missing or empty.
wrong=""; h="$(rules_hooks r-missing)"
echo '    static let roleNames = []' > "$WORK/empty-list.swift"
MAER_ROLE_FENCE="$WORK/no-such-list.swift" ask_push "$h" bad; rules_not_asked no-names
MAER_ROLE_FENCE="$WORK/empty-list.swift" ask_push "$h" good; rules_not_asked empty-names
rm "$h/rules.py"; ask_push "$h" bad; rules_not_asked no-rules.py
rules_verdict "146 pre-push: what rules.py cannot read is a question not asked"

# 147. The shared question itself missing or empty: a clean message is refused.
wrong=""; h="$(rules_hooks r-shared)"; rm -f "$h/ask-rules.sh"
ask_push "$h" good; [ $RC -ne 0 ] || wrong="$wrong missing(rc=0)"
: > "$h/ask-rules.sh"; ask_push "$h" good; [ $RC -ne 0 ] || wrong="$wrong empty(rc=0)"
rules_verdict "147 pre-push: without ask-rules.sh nothing goes through"

# 148. Guard: a breach is said with its rule, a clean message goes through.
wrong=""; ask_push scripts/hooks bad
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "carries a dash" && ! echo "$SAID" | grep -q "could not ask"; } || wrong="$wrong breach(rc=$RC)"
ask_push scripts/hooks good; [ $RC = 0 ] || wrong="$wrong clean(rc=$RC)"
rules_verdict "148 pre-push: a breach is said with its rule, a clean message goes through"

# lauf.sh beside the hook answers one question with the right line and a
# return that does not belong to it; the other questions are answered as a
# green commit answers them.
one_wrong() { # <question> <word> <end>: the hooks beside such a lauf.sh
    printf '%s\n' "[ \"\$1\" = $1 ] && { echo \"antwort \$*: $2\"; exit $3; }" \
        '[ "$1" = vor-dem-skript ] && { echo "antwort $*: nein, no"; exit 1; }' \
        'echo "antwort $*: ja"' | fake_hooks one-wrong
}
wrong_ends() { # <word> <end...>: which of them the hook takes, or says otherwise
    local word="$1" question end; shift
    for question in vor-dem-skript vermerk r8; do
        for end in "$@"; do
            h="$(one_wrong $question "$word" "$end")"
            if [ $question = r8 ]; then ask_push "$h" good; else SAID="$(hook_push "$h" refs/heads/dev "$clean_c")"; RC=$?; fi
            { [ $RC -ne 0 ] && could_not_ask "$SAID"; } || wrong="$wrong $question-$end(rc=$RC)"
        done
    done
}

# 149. Guard: yes with a return that is not 0. The counterpart: the same
# lauf.sh with the right returns lets both pushes through.
wrong=""; wrong_ends ja 1 3
h="$(one_wrong none ja 0)"; ask_push "$h" good; [ $RC = 0 ] || wrong="$wrong right-branch(rc=$RC)"
hook_push "$h" refs/heads/dev "$clean_c" >/dev/null; rc_q=$?; [ $rc_q = 0 ] || wrong="$wrong right-dev(rc=$rc_q)"
rules_verdict "149 a yes of lauf.sh with another return than 0 is no answer"

# 150. Guard: no with a return that is not 1.
wrong=""; wrong_ends "nein, no" 0 2
rules_verdict "150 a no of lauf.sh with another return than 1 is no answer"
restore_dev; clear_stub

# A git that ends with an error at one call: what it did not say is no
# answer, neither an empty list nor an equal tree. Before, push dev moved dev
# with a commit without a note, and a final run noted green at an open tree
# (measured 22.12.2026). The stand-in lies before git on the path, ends with
# 128 at the call FAKE_GIT_BREAK names, with FAKE_GIT_HALF after the first
# line of the real answer, and is git otherwise. A hook git starts itself has
# git's own folder first on the path and never meets the stand-in, so the
# hook is started here as in the cases above.
#=== Teil alle
GIT_REAL="$(command -v git)"; export GIT_REAL
mkdir -p "$WORK/fakegit"
cat > "$WORK/fakegit/git" <<'EOF'
#!/bin/bash
if [ -n "${FAKE_GIT_BREAK:-}" ] && printf '%s\n' "$*" | grep -qE -- "$FAKE_GIT_BREAK"; then
    echo "$*" >> "$FAKE_GIT_LOG"
    [ -n "${FAKE_GIT_HALF:-}" ] && "$GIT_REAL" "$@" | head -1
    echo "fatal: broken by the testbed" >&2
    exit 128
fi
exec "$GIT_REAL" "$@"
EOF
chmod +x "$WORK/fakegit/git"
export FAKE_GIT_LOG="$WORK/fakegit.log"
#=== Teil 6
# with_git <regex> <command...>: the command with git broken at that call,
# whole with an empty one; RC, SAID, and HITS, the broken calls.
with_git() {
    local call="$1"; shift
    : > "$FAKE_GIT_LOG"
    SAID="$(FAKE_GIT_BREAK="$call" PATH="$WORK/fakegit:$PATH" "$@" 2>&1)"; RC=$?
    HITS="$(grep -c . "$FAKE_GIT_LOG")"
}
# stopped <what> [words]: the call was broken, the run ended with an error
# and said so.
stopped() {
    [ "$HITS" -gt 0 ] && [ "$RC" -ne 0 ] && echo "$SAID" | grep -qE -- "${2:-git .*scheiterte}" && return 0
    wrong="$wrong [$1: rc=$RC hits=$HITS $(echo "$SAID" | tail -1 | cut -c1-90)]"
}
went() { [ "$RC" = 0 ] || wrong="$wrong [$1: rc=$RC $(echo "$SAID" | tail -1 | cut -c1-90)]"; }
green_note() { # <kind> [commit]: a green note at its own tree
    git notes --ref=lauf add -f -m "lauf art=$1 laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse "${2:-HEAD}^{tree}") datum=2026-12-22T10:00:00" "${2:-HEAD}" 2>/dev/null
}
server_state() { git ls-remote origin | grep -v refs/notes/; }
hook_line() { # <local ref> <sha> <remote ref> [release]
    printf '%s %s %s 0000000000000000000000000000000000000000\n' "$1" "$2" "$3" \
        | LAUF_PUSH=1 LAUF_RELEASE="${4:-}" bash scripts/hooks/pre-push origin "$WORK/origin.git"
}

# 151. The list of the new commits, failed at once and after its first line.
fresh_branch form-git-list
change Sources/Models/PlaybackSkip.swift "// a dash below" "The row — four buttons"
change Sources/Models/PlaybackSkip.swift "// a clean head" "The row has four buttons"
list_c="$(git rev-parse HEAD)"; wrong=""
with_git "" hook_line "$list_c" "$list_c" refs/heads/form-git-list
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "carries a dash"; } || wrong="$wrong whole(rc=$RC)"
with_git '^rev-list .*--not' hook_line "$list_c" "$list_c" refs/heads/form-git-list; stopped list
FAKE_GIT_HALF=1 with_git '^rev-list .*--not' hook_line "$list_c" "$list_c" refs/heads/form-git-list; stopped half-a-list
rules_verdict "151 pre-push: a list of commits git did not finish refuses"

# 152. The message of a commit.
wrong=""; with_git '^log -1' hook_line "$dash_c" "$dash_c" refs/heads/form-rules-bad; stopped message
rules_verdict "152 pre-push: a message git did not read refuses"

# 153. The commit of a tag: without it no note was asked for.
wrong=""; with_git "" hook_line "$plain_c" "$plain_c" refs/tags/v9.8 v9.8
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "Vermerk"; } || wrong="$wrong whole(rc=$RC)"
with_git '^rev-parse [0-9a-f]+\^\{commit\}$' hook_line "$plain_c" "$plain_c" refs/tags/v9.8 v9.8; stopped tag
rules_verdict "153 pre-push: a tag whose commit git did not read refuses"

# 154. The branch that moved during the push.
wrong=""; git branch -q -f form-rules-moved "$list_c"
with_git "" hook_line refs/heads/form-rules-moved "$plain_c" refs/heads/form-rules-moved
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "gewandert"; } || wrong="$wrong whole(rc=$RC)"
with_git '^rev-parse -q --verify refs/heads/form-rules-moved$' hook_line refs/heads/form-rules-moved "$plain_c" refs/heads/form-rules-moved
stopped moved
git branch -q -D form-rules-moved
rules_verdict "154 pre-push: a branch git did not read refuses"

# 155. The order of R8: not measured is neither yes nor no. lauf.sh ends
# with 2 without an answer, and the hook says that it could not ask.
unanswered() { # <what>
    [ "$RC" = 2 ] && ! echo "$SAID" | grep -q '^antwort ' && { [ -n "${NO_BREAK:-}" ] || [ "$HITS" -gt 0 ]; } && return 0
    wrong="$wrong [$1: rc=$RC hits=$HITS $(echo "$SAID" | tail -1 | cut -c1-90)]"
}
fresh_branch git-order; clear_stub
change docs/a.md "a document first" "A document first"
change Sources/Models/PlaybackSkip.swift "// code first" "Code without a test before it"
order_c="$(git rev-parse HEAD)"; wrong=""
with_git "" bash scripts/lauf.sh r8 git-order "$order_c"; [ $RC = 1 ] || wrong="$wrong whole(rc=$RC)"
with_git '^rev-list --reverse' bash scripts/lauf.sh r8 git-order "$order_c"; unanswered list
FAKE_GIT_HALF=1 with_git '^rev-list --reverse' bash scripts/lauf.sh r8 git-order "$order_c"; unanswered half-a-list
with_git '^diff-tree' bash scripts/lauf.sh r8 git-order "$order_c"; unanswered paths
with_git '^rev-list --reverse' hook_line "$order_c" "$order_c" refs/heads/git-order; stopped hook "konnte nicht fragen"
fresh_branch git-order-red
change MaerTests/PlaybackSkipTests.swift "// a test" "A test whose red is of another tree"
git notes --ref=lauf add -f -m "lauf art=rot gebaut=ja gelaufen=5 rot=1 baum=1111111111111111111111111111111111111111" HEAD 2>/dev/null
change Sources/Models/PlaybackSkip.swift "// its code" "The code after it"
with_git "" bash scripts/lauf.sh r8 git-order-red; [ $RC = 1 ] || wrong="$wrong whole-red(rc=$RC)"
with_git '\^\{tree\}$' bash scripts/lauf.sh r8 git-order-red; unanswered tree-of-the-red
with_git '^notes --ref=lauf show' bash scripts/lauf.sh r8 git-order-red; unanswered note-of-the-red
# origin/dev missing here is the same state: not measured.
git update-ref -d refs/remotes/origin/dev
NO_BREAK=1 with_git "" bash scripts/lauf.sh r8 git-order "$order_c"; NO_BREAK=1 unanswered no-origin-dev
git fetch -q origin
rules_verdict "155 an order git did not read is no answer"

# 156. The judgement of a note: its tree, the note itself.
wrong=""
git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=1111111111111111111111111111111111111111" "$order_c" 2>/dev/null
with_git "" bash scripts/lauf.sh vermerk "$order_c" abschluss 27,18.6
{ [ $RC = 1 ] && echo "$SAID" | grep -q "passt nicht"; } || wrong="$wrong whole(rc=$RC)"
with_git '\^\{tree\}$' bash scripts/lauf.sh vermerk "$order_c" abschluss 27,18.6; unanswered tree
with_git '^notes --ref=lauf show' bash scripts/lauf.sh vermerk "$order_c" abschluss 27,18.6; unanswered note
rules_verdict "156 a note git did not read is no answer"

# 157. The package at push dev and push zweig: its list, and whether a
# commit is a merge. dev does not move. Whole, the package is refused for the
# commit without the proof of its red.
pushed_nothing() { # <what>
    [ "$(server_state)" = "$server_before" ] || { wrong="$wrong [$1 moved the server]"
        git -c core.hooksPath=/dev/null push -q origin ":refs/heads/$(git branch --show-current)" 2>/dev/null; restore_dev; }
}
fresh_branch nachzug-git-list; clear_stub; wrong=""
change Sources/Models/PlaybackSkip.swift "// first" "Red: a first change without its proof"
change Sources/Models/PlaybackSkip.swift "// second" "The head with a note"
green_note abschluss; server_before="$(server_state)"
for target in dev zweig; do
    with_git "" bash scripts/lauf.sh push $target
    { [ $RC -ne 0 ] && echo "$SAID" | grep -q "ohne Beleg des Rots im Paket"; } || wrong="$wrong whole-$target(rc=$RC)"
    pushed_nothing "whole-$target"
    with_git '^rev-list --reverse' bash scripts/lauf.sh push $target; stopped "list-$target"; pushed_nothing "list-$target"
done
fresh_branch nachzug-git-side
change MaerTests/PlaybackSkipTests.swift "// the side" "The side of a merge"; green_note auswahl
fresh_branch nachzug-git-merge
change docs/a.md "the main side" "The main side of a merge"; green_note auswahl
git merge -q --no-verify --no-ff -m "Merge the side" nachzug-git-side >/dev/null 2>&1
git notes --ref=lauf add -f -m "lauf art=rot gebaut=ja gelaufen=5 rot=1 baum=$(git rev-parse 'HEAD^{tree}')" HEAD 2>/dev/null
merge_c="$(git rev-parse HEAD)"
change docs/a.md "the head" "The head after a merge"; green_note auswahl
rules_verdict "157 a package git did not read pushes nothing"

# 158. The commit to push: an empty one would name a deletion at the server
# (:refs/heads/...). Each target stops there and says git, and the server
# stays as it was.
fresh_branch nachzug-git-head; wrong=""
change docs/a.md "a green head" "A head with its note"; green_note abschluss
git -c core.hooksPath=/dev/null push -q origin HEAD:refs/heads/nachzug-git-head 2>/dev/null
server_before="$(server_state)"
for target in zweig dev nachzug doku; do
    with_git '^rev-parse HEAD$' bash scripts/lauf.sh push $target; stopped "$target" "git rev-parse.*scheiterte"
    [ "$(server_state)" = "$server_before" ] || wrong="$wrong [$target moved the server]"
done
git -c core.hooksPath=/dev/null push -q origin :refs/heads/nachzug-git-head 2>/dev/null
rules_verdict "158 a head git did not read pushes nothing and says so"

# 159. zwischen: a package git did not list is not one that carries its notes.
all_noted="jeder Commit des Pakets traegt seinen Vermerk"
git checkout -q nachzug-git-list; clear_stub; wrong=""
with_git '^rev-list --reverse' bash scripts/lauf.sh zwischen; stopped list
echo "$SAID" | grep -q "$all_noted" && wrong="$wrong list-said-all"
git checkout -q nachzug-git-merge
with_git '(\^2$|^rev-list --parents)' bash scripts/lauf.sh zwischen; stopped merge
echo "$SAID" | grep -q "$all_noted" && wrong="$wrong merge-said-all"
rules_verdict "159 zwischen stops at a package git did not read"

# 160. The state of the tree: an open tree is never clean because git did
# not say so. No note is written, nothing is pushed.
no_new_note() { [ -z "$(head_note)" ] || { wrong="$wrong [$1 noted: $(head_note | tail -1 | cut -c1-70)]"; git notes --ref=lauf remove HEAD >/dev/null 2>&1; }; }
fresh_branch nachzug-git-open; wrong=""
change docs/a.md "an open tree" "A commit under an open tree"
echo "// open" >> Sources/Models/Lonely.swift
clear_stub; with_git "" bash scripts/lauf.sh abschluss
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "nicht sauber"; } || wrong="$wrong whole(rc=$RC)"
for way in "auswahl --basis $DEV_NOW" abschluss zwischen; do
    clear_stub; with_git '^status' bash scripts/lauf.sh $way; stopped "${way%% *}"; no_new_note "${way%% *}"
done
green_note abschluss; server_before="$(server_state)"
with_git '^status' bash scripts/lauf.sh push dev; stopped push; pushed_nothing push
git checkout -q -- .
rules_verdict "160 a tree git did not read is not a clean one"

# 161. The stamp of the release program: two answers git did not give are
# not two equal ones.
fresh_branch nachzug-git-stamp; clear_stub; touch "$STUB/stale-stamp"; wrong=""
change docs/a.md "a stamp" "A commit with a foreign program"
with_git "" bash scripts/lauf.sh abschluss; { [ $RC -ne 0 ] && [ -z "$(head_note)" ]; } || wrong="$wrong whole(rc=$RC)"
with_git '^rev-parse --short' bash scripts/lauf.sh abschluss
{ [ "$HITS" -gt 0 ] && [ $RC -ne 0 ]; } || wrong="$wrong stamp(rc=$RC hits=$HITS)"
no_new_note stamp
clear_stub
rules_verdict "161 a stamp git did not read notes nothing"

# 162. The testbeds a change touches: a change git did not list touches not
# none of them.
fresh_branch bench-git; clear_stub; wrong=""
change scripts/hooks/bench-witness.txt "a line" "A line beside the hooks"
with_git '^diff --name-only [0-9a-f]{40}$' bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; stopped changed; no_new_note changed
clear_stub; with_git '^ls-files --others --exclude-standard -- scripts$' bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; stopped untracked; no_new_note untracked
fresh_branch bench-git-red; clear_stub; touch "$STUB/bench-red"
change scripts/lauf/test-lauf.sh "# a red witness" "Red: a witness of the run script"
with_git '^diff --name-only HEAD\^ HEAD$' bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; stopped red-bench; no_new_note red-bench
clear_stub
rules_verdict "162 testbeds of a change git did not read note nothing"

# 163. The note itself: one git did not write is said, and none stands
# without its tree.
append='^notes --ref=lauf append'; tree='^rev-parse HEAD\^\{tree\}$'
fresh_branch nachzug-git-write; wrong=""
change docs/a.md "a note" "A commit to note"
for way in "auswahl --basis $DEV_NOW" abschluss; do
    clear_stub; with_git "$append" bash scripts/lauf.sh $way; stopped "append-${way%% *}"; no_new_note "append-${way%% *}"
    clear_stub; with_git "$tree" bash scripts/lauf.sh $way; stopped "tree-${way%% *}"; no_new_note "tree-${way%% *}"
done
fresh_branch git-write-red
change MaerTests/PlaybackSkipTests.swift "// a red to note" "Red: a witness to note"
for call in "$append" "$tree"; do
    clear_stub; touch "$STUB/red"; with_git "$call" bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; stopped "red $call"; no_new_note "red $call"
done
git checkout -q bench-git-red
for call in "$append" "$tree"; do
    clear_stub; touch "$STUB/bench-red"; with_git "$call" bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; stopped "bench $call"; no_new_note "bench $call"
done
clear_stub
rules_verdict "163 a note git did not write is said"

# 164. aufraeumen: the worktrees, the list of the branches, and the mark of
# a branch without a commit of its own.
fresh_branch git-tidy; wrong=""
git -c core.hooksPath=/dev/null push -q origin "$DEV_NOW:refs/heads/git-held" 2>/dev/null
git branch -q -f git-held "$DEV_NOW"; git worktree add -q "$WORK/wt-git-held" git-held
with_git "" bash scripts/lauf.sh aufraeumen git-held; { [ $RC -ne 0 ] && on git-held; } || wrong="$wrong whole(rc=$RC)"
with_git '^worktree list' bash scripts/lauf.sh aufraeumen git-held; stopped worktrees
on git-held || { wrong="$wrong [deleted a branch a worktree holds]"; git -c core.hooksPath=/dev/null push -q origin "$DEV_NOW:refs/heads/git-held" 2>/dev/null; }
# reason: in the work folder of the testbed, which its trap deletes whole.
git worktree remove --force "$WORK/wt-git-held"
with_git "" bash scripts/lauf.sh aufraeumen; went list
with_git '^for-each-ref' bash scripts/lauf.sh aufraeumen; stopped branches
with_git '^rev-parse refs/remotes/origin/' bash scripts/lauf.sh aufraeumen; stopped own-commit
echo "$SAID" | grep -q "ohne eigenen Commit" && wrong="$wrong [said without a commit of its own]"
git -c core.hooksPath=/dev/null push -q origin :refs/heads/git-held 2>/dev/null
rules_verdict "164 aufraeumen stops at what git did not read"

# 165. release: a server that did not answer has no word on the tag; a tag
# that git did not take back is not gone; without a fetch no release.
wrong=""; git config remote.origin.tagOpt --no-tags
git -c core.hooksPath=/dev/null push -q origin "$REL:refs/tags/v9.61" 2>/dev/null; git tag -d v9.61 >/dev/null 2>&1
with_git "" bash scripts/lauf.sh release v9.61 961 --sha "$REL"
{ [ $RC -ne 0 ] && echo "$SAID" | grep -q "am Server schon da"; } || wrong="$wrong whole(rc=$RC)"
with_git '^ls-remote' bash scripts/lauf.sh release v9.61 961 --sha "$REL"; stopped ls-remote "git ls-remote.*scheiterte"
git tag -d v9.61 >/dev/null 2>&1
with_git '^(push|tag -d)' bash scripts/lauf.sh release v9.62 962 --sha "$REL"; stopped tag-stays "Tag v9.62 .*noch"
echo "$SAID" | grep -q "wieder weg" && wrong="$wrong [said the tag is gone]"
git tag -d v9.62 >/dev/null 2>&1
with_git '^fetch' bash scripts/lauf.sh release v9.63 963 --sha "$REL"; stopped fetch "origin nicht erreicht"
[ -z "$(remote_ref refs/tags/v9.63)" ] || wrong="$wrong [released without a fetch]"
git tag -d v9.63 >/dev/null 2>&1
git -c core.hooksPath=/dev/null push -q origin :refs/tags/v9.61 :refs/tags/v9.63 2>/dev/null
git config --unset remote.origin.tagOpt
rules_verdict "165 release stops at what git did not say"

# 166. The selection: a search git did not finish found not nothing.
fresh_branch git-choice; wrong=""
printf 'enum Alt {}\n' >> Sources/Models/Lonely.swift
printf 'struct AltTests {\n    @Test func one() {}\n    let a = Alt.self\n}\n' > MaerTests/AltTests.swift
git add -A; git commit -q --no-verify -m "A second type in a file"; alt_base="$(git rev-parse HEAD)"
printf 'struct Lonely {}\n' > Sources/Models/Lonely.swift
git add -A; git commit -q --no-verify -m "The second type goes"
with_git "" bash scripts/lauf.sh auswahl --basis "$alt_base" --nur-zeigen; went whole
echo "$SAID" | grep -q "datei AltTests" || wrong="$wrong whole-without-AltTests"
with_git '^grep ' bash scripts/lauf.sh auswahl --basis "$alt_base" --nur-zeigen; stopped search "git grep"
with_git '^show ' bash scripts/lauf.sh auswahl --basis "$alt_base" --nur-zeigen; stopped file "git show"
rules_verdict "166 a selection git did not finish stops"

# 167. Guard: what git answers with nothing stays an answer: an empty
# package, a branch without Sources/, a commit without a note, a type no
# test names, a file that is new, gone or moved.
fresh_branch git-nothing; clear_stub; wrong=""
with_git "" bash scripts/lauf.sh zwischen; went empty-package; echo "$SAID" | grep -q "$all_noted" || wrong="$wrong empty-package-unsaid"
with_git "" bash scripts/lauf.sh r8 git-nothing; went empty-order
change docs/a.md "no sources" "A document only"
with_git "" bash scripts/lauf.sh r8 git-nothing; went no-sources
with_git "" bash scripts/lauf.sh vermerk "$(git rev-parse HEAD)" abschluss 27,18.6
{ [ $RC = 1 ] && echo "$SAID" | grep -q "nein, kein Vermerk am Commit"; } || wrong="$wrong no-note(rc=$RC)"
change Sources/Models/Lonely.swift "extension Lonely {}" "A type no test names"
with_git "" bash scripts/lauf.sh auswahl --basis HEAD^ --nur-zeigen; went no-test
echo "$SAID" | grep -q "keine eigene Suite getroffen" || wrong="$wrong no-test-unsaid"
before_files="$(git rev-parse HEAD)"
printf 'struct Fresh {}\n' > Sources/Models/Fresh.swift
git rm -q Sources/Models/Gone.swift; git mv Sources/Views/RowView.swift Sources/Views/RowThere.swift
git add -A; git commit -q --no-verify -m "A file comes, one goes, one moves"
with_git "" bash scripts/lauf.sh auswahl --basis "$before_files" --nur-zeigen; went files
{ echo "$SAID" | grep -qx "datei GoneTests" && echo "$SAID" | grep -qx "datei RowViewTests"; } || wrong="$wrong files-not-chosen"
rules_verdict "167 what git answers with nothing stays an answer"

# 168. Every call of git in the hooks and in lauf.sh reads its end, or says
# beside it why not (a comment with "git:" on its line or the line above). A
# loop over $(git ...), a pipe after git and a comparison with $(git ...)
# lose the end; an assignment and a bare call keep it only when it is read
# on the line or the next. The probes are lines in a copy of the hook, one
# per form. rules.py and auswahl.py start git in one place that reads it.
unread_git() {
    python3 -I - "$1" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
CALL = re.compile(r'(?<![\w./"-])git (?:-C "\$ROOT" )?[a-z][a-z-]+')
RETURN = re.compile(r"^\s*(?:local\s+)?\w*rc\w*=\$\?|;\s*\w*rc\w*=\$\?")

def inner(line, start):
    """How deep the call stands in $(...) or <(...), and where that ends."""
    opened = [m.end() for m in re.finditer(r"[$<]\(", line[:start])]
    for begin in reversed(opened):
        depth = 1
        for i in range(begin, len(line)):
            depth += {"(": 1, ")": -1}.get(line[i], 0)
            if depth == 0:
                break
        if i >= start:
            return begin, i
    return None

def read(n, line, call):
    after = lines[n + 1] if n + 1 < len(lines) else ""
    place = inner(line, call.start())
    stretch = line[call.start():place[1] if place else len(line)]
    if re.search(r"(?<!\|)\|(?!\|)", re.sub(r"'[^']*'|\"[^\"]*\"", "", stretch)):
        return False
    if place is None:
        # What follows && alone is skipped without a word when git fails.
        if re.search(r"^\s*(?:if|elif|while|until)\s|\|\||;\s*\w*rc\w*=\$\?", line):
            return True
        return after.strip() == "}" or bool(RETURN.search(after))
    before, rest = line[:place[0]], line[place[1] + 1:].lstrip('"')
    if re.search(r"<\($", before) or not re.search(r"(?:^|;|\bif !?|\{|&&|\|\|)\s*\w+=\"?\$\($", before):
        return False
    return bool(re.match(r"\s*(?:\|\||&&|;\s*\w*rc\w*=\$\?|;\s*then)", rest)) or (not rest.strip() and bool(RETURN.search(after)))

for n, line in enumerate(lines):
    if line.lstrip().startswith("#"):
        continue
    # A statement that goes on in the next line is read with it.
    if line.endswith("\\") and n + 1 < len(lines):
        line = line[:-1] + " " + lines[n + 1].lstrip()
    reason = re.search(r"#.*\bgit: ", line) or (n > 0 and re.match(r"\s*#.*\bgit: ", lines[n - 1]))
    for call in CALL.finditer(line):
        if not reason and not read(n, line, call):
            print(n + 1)
            break
PY
}
wrong=""
for file in scripts/lauf.sh scripts/hooks/pre-commit scripts/hooks/pre-push scripts/hooks/commit-msg scripts/hooks/ask-rules.sh; do
    at="$(unread_git "$REAL/$file")" || wrong="$wrong [$file: the fence itself failed]"
    [ -z "$at" ] || wrong="$wrong [$file at $(echo $at | tr ' ' ',')]"
done
probe_git() { # <seen|quiet> <line>: whether the fence names that last line
    local last; { cat "$REAL/scripts/hooks/pre-push"; printf '%s\n' "$2"; } > "$WORK/git-probe.sh"
    last="$(wc -l < "$WORK/git-probe.sh" | tr -d ' ')"
    if unread_git "$WORK/git-probe.sh" | grep -qx "$last"; then [ "$1" = seen ]; else [ "$1" = quiet ]; fi || wrong="$wrong [probe $1: $2]"
}
probe_git seen 'for c in $(git rev-list HEAD); do'
probe_git seen 'if git diff --name-only | grep -q docs; then'
probe_git seen '[ -z "$(git status --porcelain)" ]'
probe_git seen 'tree="$(git write-tree)"'
probe_git seen 'local tree="$(git write-tree)" || exit 1'
probe_git seen 'done < <(git rev-list HEAD)'
probe_git seen 'git notes --ref=lauf append -m x HEAD'
probe_git seen 'git notes --ref=lauf append -m x HEAD && echo noted'
probe_git quiet $'git merge-base --is-ancestor a b \\\n    || exit 1'
probe_git quiet 'tree="$(git write-tree)" || exit 1'
probe_git quiet 'tree="$(git write-tree)"; rc=$?'
probe_git quiet 'if git merge-base --is-ancestor a b; then'
probe_git quiet 'git fetch -q origin || exit 1'
probe_git quiet 'git worktree prune # git: only tidies its list'
[ "$(grep -c '\["git"' "$REAL/scripts/hooks/rules.py")" = 1 ] || wrong="$wrong [rules.py starts git at $(grep -c '\["git"' "$REAL/scripts/hooks/rules.py") places]"
[ "$(grep -c '\["git"' "$REAL/scripts/lauf/auswahl.py")" = 1 ] || wrong="$wrong [auswahl.py starts git at more than one place]"
loose="$(grep -n 'check=False' "$REAL/scripts/lauf/auswahl.py" | grep -v '# git: ' | cut -d: -f1 | paste -sd ',' -)"
[ -z "$loose" ] || wrong="$wrong [auswahl.py unread at $loose]"
rules_verdict "168 every call of git reads its end or says why not"

# 169, 170. A change of pre-push alone, and of ask-rules.sh alone, runs both
# testbeds: the cases of pre-push are in test-lauf.sh, and a note without
# them says green for a hook nobody asked.
both_benches() { # <file>
    fresh_branch bench-one; clear_stub; wrong=""
    change "$1" "# a line" "A line in one file of the hooks"
    with_git "" bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; went run
    { [ "$(bench_calls hooks)" = 1 ] && [ "$(bench_calls lauf)" = 1 ] && head_note | grep -q "pruefstaende=hooks,lauf"; } \
        || wrong="$wrong hooks=$(bench_calls hooks) lauf=$(bench_calls lauf) $(head_note | grep -o 'pruefstaende=[a-z,]*')"
}
both_benches scripts/hooks/pre-push; rules_verdict "169 a change of pre-push alone runs both testbeds"
both_benches scripts/hooks/ask-rules.sh; rules_verdict "170 a change of ask-rules.sh alone runs both testbeds"

# 171. Guard: a change of lauf.sh alone runs only its own testbed.
fresh_branch bench-one-lauf; clear_stub; wrong=""
change scripts/lauf.sh "# a line" "A line in the run script"
with_git "" bash scripts/lauf.sh auswahl --basis "$DEV_NOW"; went run
{ [ "$(bench_calls hooks)" = 0 ] && [ "$(bench_calls lauf)" = 1 ]; } || wrong="$wrong hooks=$(bench_calls hooks) lauf=$(bench_calls lauf)"
rules_verdict "171 a change of lauf.sh alone runs its own testbed"

# 172. Without the server push and zwischen go on against the last known
# origin/dev, which leaves more commits to measure, not fewer, and say so.
fresh_branch nachzug-git-fetch; clear_stub; wrong=""
change docs/a.md "no server" "A commit without the server"; green_note abschluss
for way in zwischen "push dev"; do
    with_git "" bash scripts/lauf.sh $way; went "whole-$way"
    echo "$SAID" | grep -q "origin nicht erreicht" && wrong="$wrong [whole-$way said it]"
    restore_dev
    with_git '^fetch' bash scripts/lauf.sh $way; went "$way"
    { [ "$HITS" -gt 0 ] && echo "$SAID" | grep -q "origin nicht erreicht"; } || wrong="$wrong [$way unsaid]"
    restore_dev
done
rules_verdict "172 a fetch that failed is said, and the run goes on"
restore_dev; git fetch -q origin; clear_stub

# 217. A selection that does not read whole runs nothing and notes nothing:
# tests that lead to no suite, and a name without a file. The text gate runs
# no suite of the app and takes no such list.
fresh_branch auswahl-lose; clear_stub; wrong=""
printf '@Test func alone() { _ = Lonely.self }\n' > MaerTests/LooseTests.swift
git add -A; git commit -q --no-verify -m "A test without a suite"
said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 2>&1)"; rc_loose=$?
{ [ $rc_loose = 2 ] && echo "$said" | grep -q "LooseTests gehoeren zu keiner Suite" && [ ! -s "$STUB/xcodebuild.log" ]; } || wrong="$wrong auswahl(rc=$rc_loose)"
[ -z "$(git notes --ref=lauf show HEAD 2>/dev/null)" ] || wrong="$wrong auswahl-note"
{ sed -n '/^types_of_files() {/,/^}/p' "$REAL/scripts/lauf.sh"; echo 'ROOT="$PWD"; printf "FenceTests\nNoSuchTests\nZetaTests\n" | types_of_files'; } > "$WORK/types.sh"
bash "$WORK/types.sh" >/dev/null 2>&1 && wrong="$wrong no-file-unread"
# A loose test beside a suite: the suite would run, the test would not.
{ sed -n '/^types_of_files() {/,/^}/p' "$REAL/scripts/lauf.sh"; echo 'ROOT="$PWD"; echo BesideTests | types_of_files'; } > "$WORK/types.sh"
for head in '@Test func alone() { _ = Lonely.self }' '@MainActor @Test("x")\nfunc alone() { _ = Lonely.self }' '@MainActor\n@Test("x", arguments: [1])\nfunc alone(n: Int) { _ = Lonely.self }'; do
    { printf 'struct BesideTests {\n    @Test func inside() { _ = Lonely.self }\n}\n\n'; printf "$head\n"; } > MaerTests/BesideTests.swift
    said_beside="$(bash "$WORK/types.sh" 2>&1)" && wrong="$wrong beside-unread($head)"
    echo "$said_beside" | grep -q "in BesideTests gehoeren zu keiner Suite" || wrong="$wrong beside-unsaid($head)"
done
# Tests of a type and of its extension, and a mark in a text, are no loose ones.
printf 'struct BesideTests {\n    @Test\n    func inside() { _ = Lonely.self }\n    let text = """\n    @Test func a() {}\n    """\n}\nextension BesideTests {\n    @Test func more() { _ = Lonely.self }\n}\n' > MaerTests/BesideTests.swift
bash "$WORK/types.sh" >/dev/null 2>&1 || wrong="$wrong beside-refused"
rm -f MaerTests/BesideTests.swift
if [ -z "$wrong" ]; then ok "217 a selection that does not read whole notes nothing"; else fail "217 a selection that does not read whole notes nothing" "$wrong $said"; fi
fresh_branch auswahl-ende; clear_stub

#=== Teil 7
# 104. A fixture that wants red counts only a run that reached the tests and
# was red there: a run that stops before them (here at the disk) ends with 1
# as well, and is no red.
clear_stub; touch "$STUB/red"
halted="$(fixture red env LAUF_MIN_GB=999999 bash scripts/lauf.sh auswahl --basis "$DEV_NOW")"
halted_run="$(fixture red-run env LAUF_MIN_GB=999999 bash scripts/lauf.sh auswahl --basis "$DEV_NOW")"
clear_stub
if echo "$halted" | grep -q "^FAIL fixture" && echo "$halted_run" | grep -q "^FAIL fixture"; then
    ok "104 a run that stops before the tests is no red of a fixture"
else
    fail "104 a run that stops before the tests is no red of a fixture" "the fixture took the halt as red: red ${halted:-no output} / red-run ${halted_run:-no output}"
fi

# 190. The split final run: one build, every suite in exactly one part per
# runtime, a suite nobody listed included, and the note of a final run.
#=== Teil 7 8 9 10 11
git checkout -q -b split "$BASE"
export LAUF_SIMS_27="Maer-Abschluss-27 Maer-Test-Bau" LAUF_SIMS_18="Maer-Abschluss-18"
four_suites="FenceTests FourButtonsTests PlaybackSkipTests PlayerToolsTests"
#=== Teil 7
# What an earlier case measured at the same tree would count as well.
afresh() { rm -f "$LAUF_BAU/gemessen.json"; }
split_note() { git notes --ref=lauf show HEAD 2>/dev/null | grep "art=abschluss"; }
printf 'AlphaTests\nBetaTests\nGammaTests\n' > "$STUB/suites"
change Sources/Models/PlaybackSkip.swift "// split" "A change for the split run"
clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"
out_split_red="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_red=$?; note_split_red="$(split_note)"
clear_stub; afresh; echo BBBB1860-0000-0000-0000-000000000000 > "$STUB/part-short"
out_split_short="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_short=$?; note_split_short="$(split_note)"
clear_stub; afresh; echo C1F0240C-E988-41D2-9081-4CFF0B8EA34B > "$STUB/part-cut"
out_split_cut="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_cut=$?; note_split_cut="$(split_note)"
if [ $rc_split_red = 1 ] && [ -z "$note_split_red" ] && echo "$out_split_red" | grep -q "the row keeps four buttons"; then
    ok "190 a red part leaves no note and names its case"; else fail "190 a red part leaves no note and names its case" "rc=$rc_split_red note=$note_split_red $out_split_red"; fi
if [ $rc_split_short = 3 ] && [ -z "$note_split_short" ] && echo "$out_split_short" | grep -q "nicht gemessen, Faelle 5 von 6"; then
    ok "191 a part that ran fewer cases than given is not measured"; else fail "191 a part that ran fewer cases than given is not measured" "rc=$rc_split_short note=$note_split_short $out_split_short"; fi
if [ $rc_split_cut = 3 ] && [ -z "$note_split_cut" ]; then
    ok "192 a part without its closing line is not measured"; else fail "192 a part without its closing line is not measured" "rc=$rc_split_cut note=$note_split_cut $out_split_cut"; fi
rm -f "$LAUF_ABLAGE"/rot-*.log
# Under full load, for which it does not wait either.
clear_stub; afresh; full_load; echo NewTests >> "$STUB/suites"
out_split="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split=$?
parts_27="$(grep -E '^part (AAAA2700|C1F0240C)' "$STUB/xcodebuild.log" | sed 's/.* //' | sort | tr '\n' ' ')"
parts_18="$(grep '^part BBBB1860' "$STUB/xcodebuild.log" | sed 's/.* //' | sort | tr '\n' ' ')"
all_suites="MaerTests/AlphaTests MaerTests/BetaTests MaerTests/GammaTests MaerTests/NewTests "
if [ $rc_split = 0 ] && split_note | grep "laufzeiten=27,18.6 ergebnis=gruen" | grep -qF "$LOUD_NOTE" && echo "$out_split" | grep -qF "$LOUD_SAID" && [ "$(grep -c '^split-build' "$STUB/xcodebuild.log")" = 1 ] \
    && [ "$parts_27" = "$all_suites" ] && [ "$parts_18" = "$all_suites" ] && [ -z "$(ls -A "$LAUF_ABLAGE" 2>/dev/null)" ] \
    && [ ! -s "$STUB/booted" ]; then
    ok "193 a green split run built once, ran every suite once per runtime and writes the final note"
else fail "193 a green split run built once, ran every suite once per runtime and writes the final note" "rc=$rc_split 27=$parts_27 18=$parts_18 booted=$(cat "$STUB/booted" 2>/dev/null) $out_split"; fi
# A case over three seconds that the list does not name is said at the end,
# and turns nothing red; each part says where its time went.
clear_stub; afresh; cp scripts/lauf/langsame-faelle.txt "$STUB/slow"
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_way=$?
if [ $rc_way = 0 ] && [ "$(echo "$said" | grep '^verteilt: neu ueber 3 s: ' | sed 's/.* s: //' | tr '\n' '|')" = 'one of several 5.5 s (18.6, 27)|a case that \"waits\" long 4.2 s (18.6, 27)|' ] \
    && [ "$(echo "$said" | grep -cE '^verteilt: Teil [^ ]+: in den Faellen 22 s, im Lauf 0 s, im Aufruf [0-9]+ s$')" = 3 ]; then
    ok "251 a new slow case is named at the end of a split run, and turns nothing red"
else fail "251 a new slow case is named at the end of a split run, and turns nothing red" "rc=$rc_way $said"; fi
clear_stub; afresh; echo open > open.txt
out_split_dirty="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_dirty=$?; rm -f open.txt
: > "$STUB/suites"
out_split_none="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_none=$?
if [ $rc_split_dirty != 0 ] && echo "$out_split_dirty" | grep -q open.txt && [ $rc_split_none = 3 ]; then
    ok "194 the split run refuses an open tree, and a suite without cases is not measured"
else fail "194 the split run refuses an open tree, and a suite without cases is not measured" "$rc_split_dirty $out_split_dirty / $rc_split_none $out_split_none"; fi
# A commit of its own: the green run above left its note at the one before.
change Sources/Models/PlaybackSkip.swift "// stands" "A change for the parts that hang"
printf 'AlphaTests\nBetaTests\n' > "$STUB/suites"
clear_stub; afresh; echo BBBB1860-0000-0000-0000-000000000000 > "$STUB/part-stands"
out_split_stands="$(LAUF_STEHT_S=3 bash scripts/lauf.sh verteilt 2>&1)"; rc_split_stands=$?
if [ $rc_split_stands = 3 ] && [ -z "$(split_note)" ] && echo "$out_split_stands" | grep -q 'steht seit 3 s, zuletzt begonnen: "the one that waits"'; then
    ok "195 a part that names no further case is ended, named and not measured"
else fail "195 a part that names no further case is ended, named and not measured" "rc=$rc_split_stands $out_split_stands"; fi
# 196. A part that hangs is given to the other simulator, and the run is green.
clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-stands"
out_split_again="$(LAUF_STEHT_S=3 bash scripts/lauf.sh verteilt 2>&1)"; rc_split_again=$?
hung_suite="$(grep '^part AAAA2700' "$STUB/xcodebuild.log" | sed 's/.* //')"
if [ $rc_split_again = 0 ] && split_note | grep -q "ergebnis=gruen" && [ -n "$hung_suite" ] \
    && grep -q "^part C1F0240C.* $hung_suite\$" "$STUB/xcodebuild.log"; then
    ok "196 the suites of a part that hangs run on the other simulator"
else fail "196 the suites of a part that hangs run on the other simulator" "rc=$rc_split_again suite=$hung_suite $out_split_again"; fi
# 197. A run after a red at the same tree runs only what is not green yet,
# and its note names what was red there before; another tree begins anew.
change Sources/Models/PlaybackSkip.swift "// again" "A second change for the split run"
clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"
fixture red-run bash scripts/lauf.sh verteilt
red_suite="$(grep '^part AAAA2700' "$STUB/xcodebuild.log" | sed 's/.* //')"
clear_stub; out_split_rest="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_rest=$?
rest="$(grep '^part ' "$STUB/xcodebuild.log" | sed 's/.* //' | sort | tr '\n' ' ')"; note_split_rest="$(split_note)"
change Sources/Models/PlaybackSkip.swift "// other" "A third change for the split run"
clear_stub; out_split_other="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_other=$?
other="$(grep -c '^part ' "$STUB/xcodebuild.log")"
if [ $rc_split_rest = 0 ] && echo "$note_split_rest" | grep -q "vorher_rot=Fall_the_row_keeps_four_buttons" && ! split_note | grep -q "vorher_rot" && [ "$rest" = "$red_suite " ] && [ $rc_split_other = 0 ] && [ "$other" = 4 ]; then
    ok "197 the run after a red takes up only what is not green at this tree"
else fail "197 the run after a red takes up only what is not green at this tree" "rc=$rc_split_rest red=$red_suite rest=$rest other=$other $out_split_rest $out_split_other"; fi
# 214. A commit made while the parts run gets no note, and what they said is
# not kept as green for any tree.
change Sources/Models/PlaybackSkip.swift "// meanwhile" "A fourth change for the split run"
clear_stub; afresh; touch "$STUB/meanwhile"
out_split_mean="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_split_mean=$?
if [ $rc_split_mean = 1 ] && [ "$(git log -1 --format=%s)" = "A commit during the run" ] && [ -z "$(split_note)" ] \
    && [ ! -e "$LAUF_BAU/gemessen.json" ] && echo "$out_split_mean" | grep -q "waehrend des Laufs geaendert"; then
    ok "214 a commit during the split run gets no note"
else fail "214 a commit during the split run gets no note" "rc=$rc_split_mean note=$(split_note) $out_split_mean"; fi
# 215. A red said before a part hangs stays a red, although its suites are
# green on the other simulator.
clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-stands"; touch "$STUB/red-before-stand"
out_split_lost="$(LAUF_STEHT_S=3 bash scripts/lauf.sh verteilt 2>&1)"; rc_split_lost=$?
if [ $rc_split_lost = 1 ] && [ -z "$(split_note)" ] && echo "$out_split_lost" | grep -q "the row keeps four buttons"; then
    ok "215 a red before a part hangs stays a red"
else fail "215 a red before a part hangs stays a red" "rc=$rc_split_lost note=$(split_note) $out_split_lost"; fi
rm -f "$LAUF_ABLAGE"/rot-*.log
# 222 to 231. A full run that ended on both runtimes stays of use: the
# correction runs its red case and what the change touches, and that is
# enough for dev, main and a tag.
# The full runs know two suites; the corrected one those a selection names too.
two_suites() { printf 'AlphaTests\nBetaTests\n' > "$STUB/suites"; }
all_suites() { printf 'AlphaTests\nBetaTests\nFenceTests\nFourButtonsTests\nPlaybackSkipTests\nPlayerToolsTests\n' > "$STUB/suites"; }
red_full() { # <branch> <file of the stub> ...: a commit whose full run is red
    fresh_branch "$1"; shift
    printf 'struct FourButtonsTests {\n    @Test("the row keeps four buttons") func four() {}\n}\n' > MaerTests/FourButtonsTests.swift
    git add -A; git commit -q --no-verify -m "A commit without a note of its own"
    clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"
    [ $# -eq 0 ] || echo BBBB1860-0000-0000-0000-000000000000 > "$STUB/$1"
    two_suites; fixture red-run bash scripts/lauf.sh verteilt
    all_suites; clear_stub; echo '◇ Test "the row keeps four buttons" started.' > "$STUB/warnings"
}
notes_of() { git notes --ref=lauf show "$1" 2>/dev/null; }
# 222. The case is corrected: only its suite and the fences run, on both
# runtimes, split over the simulators, and dev takes the note; the commit
# below it carries no green one.
red_full nachlauf-gut; full_at="$(git rev-parse HEAD)"
change MaerTests/FourButtonsTests.swift "// corrected" "The case is corrected"
out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?; note_after="$(notes_of HEAD)"
ran_after="$(grep '^part ' "$STUB/xcodebuild.log" | awk '{ print substr($2, 1, 8) }' | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }')$(grep '^part ' "$STUB/xcodebuild.log" | sed 's/.* //' | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }')"
out_dev="$(bash scripts/lauf.sh push dev 2>&1)"; rc_dev=$?
if [ $rc_after = 0 ] && [ $rc_dev = 0 ] && [ "$ran_after" = "AAAA2700=1 BBBB1860=2 C1F0240C=1 MaerTests/FenceTests=2 MaerTests/FourButtonsTests=2 " ] \
    && notes_of "$full_at" | grep -q "^lauf art=grundlage laufzeiten=27,18.6 ergebnis=rot .*cpu_frei=80 speicher_frei=65 .*gelaufen=27:4,18.6:4 rot=1 rote=27:FourButtonsTests/four()$" \
    && echo "$note_after" | grep -q "^lauf art=korrektur laufzeiten=27,18.6 ergebnis=gruen .*voll=$full_at rote=27:FourButtonsTests/four() auswahl=FenceTests,FourButtonsTests$"; then
    ok "222 a corrected red case runs alone with the fences, and dev takes it"
else fail "222 a corrected red case runs alone with the fences, and dev takes it" "rc=$rc_after push=$rc_dev ran=$ran_after full=$(notes_of "$full_at" | tail -1) note=$note_after $out_after $out_dev"; fi
# 223. That note is on dev, and a release takes it: the full run ended on
# both runtimes and the correction is green. The commit of the red run
# itself is no release.
corrected="$(git rev-parse HEAD)"; doc_note "$corrected"; doc_note "$full_at"
out_rel_red="$(bash scripts/lauf.sh release v9.98 998 --sha "$full_at" 2>&1)"; rc_rel_red=$?
out_rel_after="$(bash scripts/lauf.sh release v9.99 999 --sha "$corrected" 2>&1)"; rc_rel_after=$?
if [ $rc_dev = 0 ] && [ $rc_rel_after = 0 ] && [ "$(git ls-remote origin 'refs/tags/v9.99^{}' | cut -f1)" = "$corrected" ] \
    && [ $rc_rel_red != 0 ] && echo "$out_rel_red" | grep -q "release verlangt den Vermerk des vollen Laufs" && [ -z "$(remote_ref refs/tags/v9.98)" ]; then
    ok "223 a release takes the note of a correction, not the red run"; else fail "223 a release takes the note of a correction, not the red run" "rc=$rc_rel_after $out_rel_after / red rc=$rc_rel_red $out_rel_red"; fi
git -c core.hooksPath=/dev/null push -q origin ":refs/tags/v9.99" 2>/dev/null; git tag -d v9.99 >/dev/null 2>&1
restore_dev; git fetch -q origin
# 224. The case is red still: no push, and what was red joins the full run.
red_full nachlauf-rot; full_at="$(git rev-parse HEAD)"
change MaerTests/FourButtonsTests.swift "// not corrected" "The case is red still"
echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"
out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
out_dev="$(bash scripts/lauf.sh push dev 2>&1)"; rc_dev=$?
if [ $rc_after != 0 ] && [ $rc_dev != 0 ] && [ -z "$(notes_of HEAD)" ] \
    && notes_of "$full_at" | grep -q "^lauf art=grundlage .*nachlauf=$(git rev-parse HEAD) rote=27:FourButtonsTests/four()$"; then
    ok "224 a red case that is not corrected gets no push"
else fail "224 a red case that is not corrected gets no push" "rc=$rc_after push=$rc_dev note=$(notes_of HEAD) $out_after $out_dev"; fi
# 259. A case with several arguments counts with the seconds of all of them:
# the bundle gives the case their mean. A case without arguments, and one
# whose arguments carry no seconds, count as they stand.
mkdir -p "$WORK/bundle"
cat > "$WORK/bundle/xcrun" <<'EOF'
#!/bin/bash
echo '{"testNodes": [{"nodeType": "Test Suite", "children": [
 {"nodeType": "Test Case", "nodeIdentifier": "HeldTests/many(_:)", "durationInSeconds": 2.0,
  "children": [{"nodeType": "Arguments", "durationInSeconds": 1.0}, {"nodeType": "Arguments", "durationInSeconds": 3.0}]},
 {"nodeType": "Test Case", "nodeIdentifier": "HeldTests/one()", "durationInSeconds": 0.5},
 {"nodeType": "Test Case", "nodeIdentifier": "FenceTests/unsaid(_:)", "durationInSeconds": 0.25, "children": [{"nodeType": "Arguments"}]}]}]}'
EOF
chmod +x "$WORK/bundle/xcrun"
spent="$(PATH="$WORK/bundle:$PATH" python3 -I -c 'import sys
sys.path.insert(0, sys.argv[1])
sys.dont_write_bytecode = True
import verteilt
print(*(f"{suite}={seconds}" for suite, seconds in sorted(verteilt.durations("a bundle").items())))' "$REAL/scripts/lauf" 2>&1)"
if [ "$spent" = "MaerTests/FenceTests=0.25 MaerTests/HeldTests=4.5" ]; then ok "259 a case with several arguments weighs as much as all of them"
else fail "259 a case with several arguments weighs as much as all of them" "$spent"; fi

#=== Teil 8
# 225. A full run that did not end on both runtimes is no ground. It is
# named, since a green one may stand further back.
red_full nachlauf-halb part-cut; full_at="$(git rev-parse HEAD)"
change MaerTests/FourButtonsTests.swift "// corrected" "The case is corrected"
out_after="$(bash scripts/lauf.sh nachlauf "$full_at" 2>&1)"; rc_after=$?
out_dev="$(bash scripts/lauf.sh push dev 2>&1)"; rc_dev=$?
if [ $rc_after != 0 ] && [ $rc_dev != 0 ] && echo "$out_after" | grep -q "zu Ende lief: voller Lauf verlangt" \
    && ! notes_of "$full_at" | grep -q "art=grundlage" && [ ! -e "$STUB/xcodebuild.log" ]; then
    ok "225 a full run that was cut short is no ground"
else fail "225 a full run that was cut short is no ground" "rc=$rc_after push=$rc_dev $(notes_of "$full_at") $out_after"; fi
# 226. A path nobody assigned demands the full run, and nothing starts.
red_full nachlauf-fremd
mkdir -p Neu; change Neu/unbekannt.txt "new" "A file of no known group"
out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
if [ $rc_after != 0 ] && echo "$out_after" | grep -q "voller Lauf verlangt.*Neu/unbekannt.txt" && [ -z "$(notes_of HEAD)" ] && [ ! -e "$STUB/xcodebuild.log" ]; then
    ok "226 a path of no known group demands the full run"
else fail "226 a path of no known group demands the full run" "rc=$rc_after $out_after"; fi
# 227. A full run whose cases were all green and that stopped afterwards is a
# ground too: the correction runs the selection alone.
fresh_branch nachlauf-gruen
for suite in AlphaTests BetaTests; do printf 'struct %s {\n    @Test func a() {}\n    @Test func b() {}\n}\n' $suite > MaerTests/$suite.swift; done
git add -A; git commit -q --no-verify -m "Two suites the full run finds green"
two_suites; clear_stub; afresh; bash scripts/lauf.sh verteilt > "$WORK/protokoll" 2>&1; rc_full=$?
git notes --ref=lauf remove HEAD >/dev/null 2>&1; full_at="$(git rev-parse HEAD)"
out_ground="$(bash scripts/lauf.sh grundlage "$WORK/protokoll" 2>&1)"; rc_ground=$?
change Sources/Models/PlaybackSkip.swift "// after a green run" "A correction after a green full run"
all_suites; clear_stub; out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
if [ $rc_full = 0 ] && [ $rc_ground = 0 ] && [ $rc_after = 0 ] \
    && notes_of "$full_at" | grep -q "^lauf art=grundlage .*ergebnis=offen .*gelaufen=27:4,18.6:4 rot=0 rote=keine$" \
    && notes_of HEAD | grep -q "^lauf art=korrektur .*voll=$full_at rote=keine auswahl=FenceTests,PlaybackSkipTests,PlayerToolsTests$"; then
    ok "227 a green full run that stopped afterwards is a ground"
else fail "227 a green full run that stopped afterwards is a ground" "rc=$rc_full/$rc_ground/$rc_after $(notes_of "$full_at") $(notes_of HEAD) $out_ground $out_after"; fi
# 228. The release build comes first and from an empty folder: a warning
# there stops the run before a simulator starts.
wrong=""
for way in abschluss verteilt nachlauf; do
    clear_stub; afresh; mkdir -p "$LAUF_BAU/release"; touch "$LAUF_BAU/release/left"
    echo "/w/A.swift:1:1: warning: main actor-isolated property" > "$STUB/warnings-release"
    said="$(bash scripts/lauf.sh $way 2>&1)"; rc_way=$?
    { [ $rc_way != 0 ] && echo "$said" | grep -q "actor-isolated im Release-Bau" && [ ! -e "$LAUF_BAU/release/left" ] \
        && ! grep -qE '^(start|split)' "$STUB/xcodebuild.log" && ! grep -q '^bootstatus' "$STUB/simctl.log" 2>/dev/null; } || wrong="$wrong $way(rc=$rc_way) $said"
done
if [ -z "$wrong" ]; then ok "228 the release build comes first, from an empty folder"; else fail "228 the release build comes first, from an empty folder" "$wrong"; fi
# 229. The logs of an own simulator are emptied before the run; those of a
# booted one stay, and it is named. A run before makes both simulators known.
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
git notes --ref=lauf remove HEAD >/dev/null 2>&1; clear_stub
for udid in AAAA2700-0000-0000-0000-000000000000 BBBB1860-0000-0000-0000-000000000000; do
    mkdir -p "$LAUF_SIM_DEVICES/$udid/data/var/db/diagnostics/Persist"; touch "$LAUF_SIM_DEVICES/$udid/data/var/db/diagnostics/Persist/old"
done
echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/booted"
said="$(bash scripts/lauf.sh abschluss 2>&1)"; rc_logs=$?
if [ $rc_logs = 0 ] && [ -e "$LAUF_SIM_DEVICES/AAAA2700-0000-0000-0000-000000000000/data/var/db/diagnostics/Persist/old" ] \
    && [ -z "$(ls -A "$LAUF_SIM_DEVICES/BBBB1860-0000-0000-0000-000000000000/data/var/db/diagnostics")" ] \
    && echo "$said" | grep -q "Protokolle von AAAA2700.* bleiben: Booted"; then
    ok "229 the logs of an own simulator are emptied, a booted one keeps them"
else fail "229 the logs of an own simulator are emptied, a booted one keeps them" "rc=$rc_logs $said"; fi
# 230. The green note of a final run is a ground as it stands.
fresh_branch nachlauf-abschluss
change Sources/Models/PlaybackSkip.swift "// a final run" "A commit with a green final run"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss; full_at="$(git rev-parse HEAD)"
change Sources/Models/PlaybackSkip.swift "// one word" "One word after the review"
clear_stub; out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
if [ $rc_after = 0 ] && ! notes_of "$full_at" | grep -q "art=grundlage" \
    && notes_of HEAD | grep -q "^lauf art=korrektur .*voll=$full_at rote=keine auswahl=FenceTests,PlaybackSkipTests,PlayerToolsTests$"; then
    ok "230 the green note of a final run is a ground"
else fail "230 the green note of a final run is a ground" "rc=$rc_after $(notes_of HEAD) $out_after"; fi
# 231. A red full run that was cut short blocks the older green one behind
# it, until a whole run at its commit lifts that.
red_full nachlauf-sperre part-cut; full_at="$(git rev-parse HEAD)"
git notes --ref=lauf append -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse 'HEAD~1^{tree}') datum=2026-12-23T10:00:00" HEAD~1 2>/dev/null
change MaerTests/FourButtonsTests.swift "// corrected" "The case is corrected"
out_block="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_block=$?; block_note="$(notes_of "$full_at" | grep '^lauf art=sperre ')"
git checkout -q --detach "$full_at"; clear_stub; afresh; fixture 0 bash scripts/lauf.sh verteilt
git checkout -q nachlauf-sperre; clear_stub; out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
if [ $rc_block != 0 ] && echo "$out_block" | grep -q "gesperrt.*voller Lauf verlangt" && [ -n "$block_note" ] \
    && [ $rc_after = 0 ] && notes_of HEAD | grep -q "^lauf art=korrektur .*voll=$full_at rote=keine "; then
    ok "231 a red full run without a ground blocks an older one until a whole run"
else fail "231 a red full run without a ground blocks an older one until a whole run" "rc=$rc_block/$rc_after block=$block_note $out_block $out_after"; fi
# reason: setup only, dev without the note this case gave it, so the chains
# below find no full run but their own.
git notes --ref=lauf remove "$DEV_NOW" >/dev/null 2>&1
clear_stub; rm -f "$LAUF_ABLAGE"/rot-*.log
# 232 to 235. A nachlauf that ended on both runtimes is a ground itself. Its
# suites hold two cases each in the test files, as the stub runs them; the red
# case of the full run is green in it, and another one is red.
part_suites() { grep '^part ' "$STUB/xcodebuild.log" | sed 's/.* MaerTests\///' | sort -u | paste -sd ',' -; }
red_link() { # <branch> <file of the stub> <suites the built suite names>: a red full run, and at the head a red nachlauf
    local suite
    red_full "$1"; full_at="$(git rev-parse HEAD)"; rm -f "$LAUF_ABLAGE"/rot-*.log
    for suite in FenceTests PlaybackSkipTests; do printf 'struct %s {\n    @Test func a() {}\n    @Test func b() {}\n}\n' $suite > MaerTests/$suite.swift; done
    printf 'struct FourButtonsTests {\n    @Test("the row keeps its buttons") func four() {}\n    @Test func b() {}\n}\n' > MaerTests/FourButtonsTests.swift
    printf 'struct PlayerToolsTests {\n    @Test("the row keeps four buttons") func tools() {}\n    @Test func b() {}\n}\n' > MaerTests/PlayerToolsTests.swift
    git add -A; git commit -q --no-verify -m "The case is corrected, and another is red"
    clear_stub; echo '◇ Test "the row keeps its buttons" started.' > "$STUB/warnings"
    echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"
    [ -z "$2" ] || echo BBBB1860-0000-0000-0000-000000000000 > "$STUB/$2"
    printf '%s\n' $3 > "$STUB/suites"
    bash scripts/lauf.sh nachlauf > "$WORK/protokoll" 2>&1; rc_link=$?
    link_at="$(git rev-parse HEAD)"; link_note="$(notes_of HEAD)"
    change MaerTests/SoundCurveTests.swift "// $1" "The other case is corrected"
    clear_stub; printf '%s\n' $four_suites SoundCurveTests > "$STUB/suites"
    printf '◇ Test "%s" started.\n' "the row keeps four buttons" "the row keeps its buttons" > "$STUB/warnings"
}
#=== Teil 9
# 232. The next one runs the red case of that nachlauf and what changed since
# its tree, not the red one of the full run again; dev takes it, and it is
# the ground of the one after it. The full run stays named.
red_link nachlauf-kette "" "$four_suites"
out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?; ran_after="$(part_suites)"; second_at="$(git rev-parse HEAD)"; note_after="$(notes_of HEAD)"
out_dev="$(bash scripts/lauf.sh push dev 2>&1)"; rc_dev=$?
restore_dev; git fetch -q origin
change MaerTests/SoundCurveTests.swift "// third" "A change after the green one"
rm -f "$STUB/xcodebuild.log"; out_third="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_third=$?; ran_third="$(part_suites)"
if [ $rc_link != 0 ] && [ $rc_after = 0 ] && [ $rc_dev = 0 ] && [ $rc_third = 0 ] \
    && echo "$link_note" | grep -q "^lauf art=grundlage laufzeiten=27,18.6 ergebnis=rot .* seit=$full_at voll=$full_at gelaufen=27:8,18.6:8 rot=1 rote=27:PlayerToolsTests/tools()$" \
    && ! notes_of "$full_at" | grep -q " nachlauf=" \
    && [ "$ran_after" = FenceTests,PlayerToolsTests,SoundCurveTests ] \
    && echo "$note_after" | grep -q "^lauf art=korrektur .* seit=$link_at voll=$full_at rote=27:PlayerToolsTests/tools() auswahl=FenceTests,SoundCurveTests$" \
    && [ "$ran_third" = FenceTests,SoundCurveTests ] \
    && notes_of HEAD | grep -q "^lauf art=korrektur .* seit=$second_at voll=$full_at rote=keine auswahl=FenceTests,SoundCurveTests$"; then
    ok "232 a nachlauf that ended is the ground of the next one"
else fail "232 a nachlauf that ended is the ground of the next one" "rc=$rc_link/$rc_after/$rc_third push=$rc_dev ran=$ran_after/$ran_third link=$link_note note=$note_after $(tail -3 "$WORK/protokoll") $out_after $out_third"; fi
# 233. A chain with a gap goes back to its full run, and one without a full
# run is no ground: the full run is demanded, and nothing starts.
git notes --ref=lauf remove "$link_at" >/dev/null 2>&1
change MaerTests/SoundCurveTests.swift "// fourth" "A change over a gap"
rm -f "$STUB/xcodebuild.log"; out_gap="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_gap=$?; ran_gap="$(part_suites)"; note_gap="$(notes_of HEAD)"
git notes --ref=lauf remove "$full_at" >/dev/null 2>&1
change MaerTests/SoundCurveTests.swift "// fifth" "A change without a full run"
# An older full run of the cases above is a ground too: without any note
# there is none, and the others come back for the cases below.
notes_kept="$(git rev-parse refs/notes/lauf)"; git update-ref -d refs/notes/lauf
rm -f "$STUB/xcodebuild.log"; out_none="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_none=$?; none_note="$(notes_of HEAD)"
git update-ref refs/notes/lauf "$notes_kept"
if [ $rc_gap = 0 ] && [ "$ran_gap" = FenceTests,FourButtonsTests,PlaybackSkipTests,PlayerToolsTests,SoundCurveTests ] \
    && echo "$note_gap" | grep -q " seit=$full_at voll=$full_at " \
    && [ $rc_none != 0 ] && echo "$out_none" | grep -q "voller Lauf verlangt" && [ -z "$none_note" ] && [ ! -e "$STUB/xcodebuild.log" ]; then
    ok "233 a chain counts only without a gap down to its full run"
else fail "233 a chain counts only without a gap down to its full run" "rc=$rc_gap/$rc_none ran=$ran_gap note=$note_gap $out_gap $out_none"; fi
# 234. A nachlauf that was cut short, or in which a suite it chose did not
# run, is no ground: its red case joins the full run, and the next one is
# measured against that.
wrong=""
for way in part-cut suite-gone; do
    if [ $way = part-cut ]; then red_link "nachlauf-$way" part-cut "$four_suites"
    else red_link "nachlauf-$way" "" "FenceTests FourButtonsTests PlayerToolsTests"; fi
    out_after="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_after=$?
    { [ $rc_link != 0 ] && [ -z "$link_note" ] && grep -q "$([ $way = part-cut ] && echo 'nicht gemessen' || echo 'der Nachlauf ist keine Grundlage: auf 27 liefen 6 Faelle, die gewaehlten Suiten haben 8')" "$WORK/protokoll" \
        && notes_of "$full_at" | grep -q "^lauf art=grundlage .*nachlauf=$link_at rote=27:PlayerToolsTests/tools()$" \
        && [ $rc_after = 0 ] && [ "$(part_suites)" = FenceTests,FourButtonsTests,PlaybackSkipTests,PlayerToolsTests,SoundCurveTests ] \
        && notes_of HEAD | grep -q " seit=$full_at voll=$full_at "; } || wrong="$wrong $way(rc=$rc_link/$rc_after ran=$(part_suites) link=$link_note) $(tail -3 "$WORK/protokoll") $out_after"
done
if [ -z "$wrong" ]; then ok "234 a nachlauf that did not end is no ground"; else fail "234 a nachlauf that did not end is no ground" "$wrong"; fi
# 235. The note of a red nachlauf whose script wrote none comes from its
# protocol, its store and the logs of all its parts; without one of them
# there is none.
red_link nachlauf-beleg "" "$four_suites"
git notes --ref=lauf remove "$link_at" >/dev/null 2>&1; git checkout -q --detach "$link_at"
logs_27="$(ls "$LAUF_ABLAGE"/rot-*-27-*.log)"; logs_18="$(ls "$LAUF_ABLAGE"/rot-*-18.6-*.log)"
out_less="$(bash scripts/lauf.sh grundlage nachlauf "$LAUF_BAU/gemessen-nachlauf.json" "$WORK/protokoll" $logs_18 2>&1)"; rc_less=$?; note_less="$(notes_of HEAD)"
out_proof="$(bash scripts/lauf.sh grundlage nachlauf "$LAUF_BAU/gemessen-nachlauf.json" "$WORK/protokoll" $logs_27 $logs_18 2>&1)"; rc_proof=$?
if [ $rc_less != 0 ] && [ -z "$note_less" ] && [ $rc_proof = 0 ] \
    && [ "$(notes_of HEAD | sed 's/ datum=[^ ]*//')" = "$(echo "$link_note" | sed 's/ datum=[^ ]*//')" ]; then
    ok "235 a red nachlauf without its note gets it from its evidence"
else fail "235 a red nachlauf without its note gets it from its evidence" "rc=$rc_less/$rc_proof $(notes_of HEAD) / $link_note $out_less $out_proof"; fi
git checkout -q nachlauf-beleg
clear_stub; rm -f "$LAUF_ABLAGE"/rot-*.log
# 236. A suite a selection asks for and that did not run is named, with how
# many did, and the run is not green; a helper type beside it runs nothing
# and is no such suite. xcodebuild says no word of either.
fresh_branch verlangt; clear_stub
printf 'struct SoundCurveTests {\n    @Test func one() {}\n}\nstruct CurveHelper {}\n' > MaerTests/SoundCurveTests.swift
git add -A; git commit -q --no-verify -m "A suite with a helper beside it"
printf 'SoundCurveTests\nCurveHelper\n' > "$STUB/suite-gone"
out_gone="$(bash scripts/lauf.sh auswahl --basis HEAD~1 2>&1)"; rc_gone=$?; note_gone="$(notes_of HEAD)"
clear_stub; echo CurveHelper > "$STUB/suite-gone"
out_there="$(bash scripts/lauf.sh auswahl --basis HEAD~1 2>&1)"; rc_there=$?
if [ $rc_gone != 0 ] && [ -z "$note_gone" ] && echo "$out_gone" | grep -q "verlangte Suiten: 1 von 2 gelaufen, nicht gelaufen: SoundCurveTests$" \
    && [ $rc_there = 0 ] && notes_of HEAD | grep -q "ergebnis=gruen" && echo "$out_there" | grep -q "verlangte Suiten: 2 von 2 gelaufen$"; then
    ok "236 a suite asked for that did not run is named and not green"
else fail "236 a suite asked for that did not run is named and not green" "rc=$rc_gone/$rc_there note=$note_gone $out_gone $out_there"; fi
# 237. A name that runs nothing says why: the suite stands inside another
# one, also when its type begins at the margin, or nothing is called so. With
# the outer name it runs.
fresh_branch verschachtelt; clear_stub; wrong=""
printf 'extension OuterSuites {\n@Suite(.serialized)\nstruct HeldTests {\n    @Test func one() {}\n}\n}\n' > MaerTests/HeldTests.swift
git add -A; git commit -q --no-verify -m "A suite inside another one"
for asked in "HeldTests|HeldTests (steht in OuterSuites)" "NoSuchTests|NoSuchTests (keine Suite dieses Namens)"; do
    # Beside other suites, whose cases ran, and alone, where none did.
    for runs in suite-gone empty; do
        clear_stub; echo "${asked%%|*}" > "$STUB/$runs"
        said="$(bash scripts/lauf.sh wiederhole "${asked%%|*}" 2 2>&1)"; rc_way=$?
        { [ $rc_way != 0 ] && echo "$said" | grep -qF "0 von 1 gelaufen, nicht gelaufen: ${asked#*|}"; } || wrong="$wrong ${asked%%|*}:$runs(rc=$rc_way) $said"
    done
done
clear_stub; said="$(bash scripts/lauf.sh wiederhole OuterSuites/HeldTests 2 2>&1)"; rc_way=$?
{ [ $rc_way = 0 ] && echo "$said" | grep -q "verlangte Suiten: 1 von 1 gelaufen$"; } || wrong="$wrong whole(rc=$rc_way) $said"
if [ -z "$wrong" ]; then ok "237 a name that runs nothing says where its suite stands"; else fail "237 a name that runs nothing says where its suite stands" "$wrong"; fi
#=== Teil 10
# 238. The same for the split run of chosen suites: one the built suite does
# not hold is named and leaves no note; one inside a suite that runs as well
# is not missing.
red_full verlangt-verteilt; rm -f "$LAUF_ABLAGE"/rot-*.log
printf 'extension OuterSuites {\n@Suite(.serialized)\nstruct HeldTests {\n    @Test func one() {}\n}\n}\n' > MaerTests/HeldTests.swift
change MaerTests/FourButtonsTests.swift "// corrected" "The case is corrected, and a suite inside another is new"
out_gone="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_gone=$?; note_gone="$(notes_of HEAD)"
echo OuterSuites >> "$STUB/suites"; rm -f "$STUB/xcodebuild.log"
out_there="$(bash scripts/lauf.sh nachlauf 2>&1)"; rc_there=$?
if [ $rc_gone = 3 ] && [ -z "$note_gone" ] && echo "$out_gone" | grep -q "2 von 4 verlangten Suiten sind gebaut, nicht gelaufen: HeldTests (steht in OuterSuites), OuterSuites$" \
    && [ $rc_there = 0 ] && echo "$out_there" | grep -q "3 von 3 verlangten Suiten sind gebaut$" && notes_of HEAD | grep -q "^lauf art=korrektur .*ergebnis=gruen"; then
    ok "238 a chosen suite the built one does not hold is named and not green"
else fail "238 a chosen suite the built one does not hold is named and not green" "rc=$rc_gone/$rc_there note=$note_gone $out_gone $out_there"; fi
# 239. A simulator that does not boot is shut down and booted once more on
# its own, and the run goes on; the second failure ends it without a note.
fresh_branch bootet-nicht; two_suites; wrong=""
change Sources/Models/PlaybackSkip.swift "// boots" "A change for a simulator that does not boot"
slow=BBBB1860-0000-0000-0000-000000000000
for way in verteilt abschluss; do
    for fails in 1 2; do
        clear_stub; afresh; git notes --ref=lauf remove HEAD >/dev/null 2>&1
        for i in $(seq $fails); do echo $slow; done > "$STUB/boot-fails"
        said="$(bash scripts/lauf.sh $way 2>&1)"; rc_way=$?
        boots="$(grep -c "^bootstatus $slow" "$STUB/simctl.log")"
        between="$(awk -v u="$slow" '$1 == "bootstatus" && $2 == u { n++ } n == 1 && $1 == "shutdown" && $2 == u { c++ } END { print c + 0 }' "$STUB/simctl.log")"
        if [ $fails = 1 ]; then
            { [ $rc_way = 0 ] && [ "$boots" = 2 ] && [ "$between" -ge 1 ] && notes_of HEAD | grep -q "^lauf art=abschluss .*ergebnis=gruen" \
                && echo "$said" | grep -q "einmal einzeln neu" && [ ! -s "$STUB/booted" ]; } || wrong="$wrong $way:$fails(rc=$rc_way boots=$boots between=$between) $said"
        else
            { [ $rc_way != 0 ] && [ "$boots" = 2 ] && [ -z "$(notes_of HEAD | grep "ergebnis=gruen")" ] \
                && echo "$said" | grep -q "liess sich nicht booten"; } || wrong="$wrong $way:$fails(rc=$rc_way boots=$boots) $said"
        fi
    done
done
if [ -z "$wrong" ]; then ok "239 a simulator that does not boot gets one more try"; else fail "239 a simulator that does not boot gets one more try" "$wrong"; fi
# 240. A simulator that did not start the app is shut down, and the run on it
# begins once more; the second failure is red without a note, and a run with
# a red case is not repeated.
fresh_branch startet-nicht; wrong=""
change Sources/Models/PlaybackSkip.swift "// starts" "A change for an app that does not start"
for fails in 1 2; do
    clear_stub; for i in $(seq $fails); do echo "$WORK_SIM"; done > "$STUB/start-fails"
    said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 2>&1)"; rc_way=$?; starts="$(grep -c '^start ' "$STUB/xcodebuild.log")"
    [ "$starts" = 2 ] && echo "$said" | grep -q "startete die App nicht" || wrong="$wrong $fails(starts=$starts)"
    if [ $fails = 1 ]; then { [ $rc_way = 0 ] && notes_of HEAD | grep -q "ergebnis=gruen"; } || wrong="$wrong once(rc=$rc_way) $said"
    else { [ $rc_way != 0 ] && [ -z "$(notes_of HEAD)" ]; } || wrong="$wrong twice(rc=$rc_way) $said"; fi
    git notes --ref=lauf remove HEAD >/dev/null 2>&1
done
clear_stub; touch "$STUB/red"; said="$(bash scripts/lauf.sh auswahl --basis HEAD~1 2>&1)"; rc_way=$?
{ [ $rc_way != 0 ] && [ "$(grep -c '^start ' "$STUB/xcodebuild.log")" = 1 ]; } || wrong="$wrong red(rc=$rc_way)"
if [ -z "$wrong" ]; then ok "240 a run whose app did not start begins once more"; else fail "240 a run whose app did not start begins once more" "$wrong"; fi
# 241. In the split run only that part runs once more, on its own simulator
# and after the others, and its line stands once; the second failure is not
# measured.
fresh_branch teil-startet-nicht; two_suites; wrong=""
change Sources/Models/PlaybackSkip.swift "// part" "A change for a part whose app does not start"
for fails in 1 2; do
    clear_stub; afresh; for i in $(seq $fails); do echo AAAA2700-0000-0000-0000-000000000000; done > "$STUB/start-fails"
    said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_way=$?
    own="$(grep '^part AAAA2700' "$STUB/xcodebuild.log" | sed 's/.* //' | sort | uniq -c | awk '{ print $1 }' | sort -u | tr '\n' ' ')"
    last="$(grep -E '^part (AAAA2700|C1F0240C)' "$STUB/xcodebuild.log" | tail -1 | cut -c6-13)"
    { [ "$own" = "2 " ] && [ "$last" = AAAA2700 ] && [ "$(echo "$said" | grep -c '^verteilt: Teil 27-1: [a-z ]*, Faelle')" = 1 ] \
        && echo "$said" | grep -q "Teil 27-1: der Simulator startete die App nicht"; } || wrong="$wrong $fails(ran=$own last=$last)"
    if [ $fails = 1 ]; then { [ $rc_way = 0 ] && split_note | grep -q "ergebnis=gruen"; } || wrong="$wrong once(rc=$rc_way) $said"
    else { [ $rc_way = 3 ] && [ -z "$(split_note)" ]; } || wrong="$wrong twice(rc=$rc_way) $said"; fi
    git notes --ref=lauf remove HEAD >/dev/null 2>&1
done
if [ -z "$wrong" ]; then ok "241 a part whose app did not start runs once more alone"; else fail "241 a part whose app did not start runs once more alone" "$wrong"; fi
# 242. A case that ends itself with Test.cancel counts as run in the closing
# line, like one that is skipped: every part says how many there were, with
# the reason or that none was given. A title that holds the word itself
# hides no reason, and the run stays green.
fresh_branch beendet-sich; two_suites; wrong=""
change Sources/Models/PlaybackSkip.swift "// cancelled" "A change for cases that end themselves"
clear_stub; afresh; cat > "$STUB/warnings" <<'EOF'
➜ Test "a row that needs sound" skipped: "no sound here"
➜ Test auditRun() skipped.
➜ Test "a jump in a silent stream" was cancelled after 1.764 seconds: "the player gave the jump back"
➜ Test "a second jump" was cancelled after 0.020 seconds: "the player gave the jump back"
➜ Test laterJump() was cancelled after 1.002 seconds.
➜ Test "a skipped row stays" was cancelled after 0.500 seconds: "no row here"
EOF
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc_way=$?
for line in "1 ausgelassen: no sound here" "2 ausgelassen: the player gave the jump back" "2 ausgelassen: ohne Grund" "1 ausgelassen: no row here"; do
    times="$(echo "$said" | grep -cE "^verteilt: Teil [^ ]+: $line\$")"
    [ "$times" = 3 ] || wrong="$wrong [$line]($times of 3 parts)"
done
if [ $rc_way = 0 ] && split_note | grep -q "ergebnis=gruen" && [ -z "$wrong" ]; then ok "242 a case that ends itself is said with its reason"
else fail "242 a case that ends itself is said with its reason" "rc=$rc_way$wrong $said"; fi
clear_stub; rm -f "$LAUF_ABLAGE"/rot-*.log
# 247. After a green full run only a document, a picture or the numbers of the
# stamp changed: nachtrag asks the two packages and starts no simulator, its
# note says which run it stands on, and dev takes it. A second one on top
# names the same full run.
all_suites
fresh_branch nachtrag; printf '\t\tMARKETING_VERSION = 9.0;\n\t\tCURRENT_PROJECT_VERSION = 90;\n' > Maer.xcodeproj/project.pbxproj
git add -A; git commit -q --no-verify -m "A commit with a full run"
clear_stub; fixture 0 bash scripts/lauf.sh abschluss
full_at="$(git rev-parse HEAD)"
change docs/a.md "later" "A document after the run"; mkdir -p screenshots/en; printf 'png\n' > screenshots/en/1.png
sed -i '' 's/9\.0;/9.1;/; s/= 90;/= 91;/' Maer.xcodeproj/project.pbxproj; git add -A; git commit -q --no-verify -m "A picture and the stamp"
clear_stub; out_add="$(bash scripts/lauf.sh nachtrag 2>&1)"; rc_add=$?; note_add="$(notes_of HEAD)"
calls="$(grep -c '^part \|^start ' "$STUB/xcodebuild.log" 2>/dev/null)"
out_dev="$(bash scripts/lauf.sh push dev 2>&1)"; rc_dev=$?
first_add="$(git rev-parse HEAD)"; change README.md "later" "The readme after it"
out_add2="$(bash scripts/lauf.sh nachtrag 2>&1)"; rc_add2=$?; note_add2="$(notes_of HEAD)"
if [ $rc_add = 0 ] && [ "${calls:-0}" = 0 ] && [ $rc_dev = 0 ] && [ $rc_add2 = 0 ] \
    && echo "$note_add" | grep -q "^lauf art=korrektur laufzeiten=27,18.6 ergebnis=gruen .*zaeune=.* seit=$full_at voll=$full_at rote=keine auswahl=nachtrag$" \
    && echo "$note_add2" | grep -q "seit=$first_add voll=$full_at rote=keine auswahl=nachtrag$"; then
    ok "247 after a green run only documents changed: the packages are enough"
else fail "247 after a green run only documents changed: the packages are enough" "rc=$rc_add calls=$calls push=$rc_dev rc2=$rc_add2 note=$note_add note2=$note_add2 $out_add $out_dev $out_add2"; fi
restore_dev; git fetch -q origin

# 248. Everything else demands a run: a source, a test, a script, a project
# line beyond the stamp, a page the app reads, a licence the app carries, a
# file no list names; and no green run behind, a red one, a red package.
wrong=""
add_refused() { # <what> <words>
    local said rc; said="$(bash scripts/lauf.sh nachtrag 2>&1)"; rc=$?
    { [ $rc -ne 0 ] && echo "$said" | grep -q -- "$2" && ! notes_of HEAD | grep -q 'auswahl=nachtrag'; } || wrong="$wrong [$1: rc=$rc $(echo "$said" | tail -2)]"
}
for file in Sources/Models/Lonely.swift MaerTests/PlaybackSkipTests.swift scripts/lauf.sh Maer.xcodeproj/project.pbxproj site/l/index.html LICENSE docs/maer-sync-contract.md docs/unlisted.md; do
    git checkout -q -B nachtrag-nein "$full_at"; mkdir -p "$(dirname "$file")"; change "$file" "# later" "A change of $file"
    add_refused "$file" "$file"
done
git checkout -q -B nachtrag-nein "$BASE"; change docs/a.md "alone" "A document without a run behind"; add_refused no-run "voller Lauf verlangt"
red_full nachtrag-rot; change docs/a.md "red" "A document after a red run"; add_refused red-run "rote Faelle"
git checkout -q -B nachtrag-nein "$full_at"; change docs/a.md "fence" "A document a fence refuses"; clear_stub; echo fences > "$STUB/swift-red"; add_refused fence "Stufe 1 rot"; clear_stub
git checkout -q dev; git branch -q -D nachtrag nachtrag-nein nachtrag-rot; reset_base
rules_verdict "248 anything but a document, a picture and the stamp demands a run"

#=== Teil 11
# A version has one full run. The suites of these cases are green, and the
# project file names a version, so the run script can tell.
stamped_full() { # <branch> <version>: a commit with a green full run
    fresh_branch "$1"; printf '\t\tMARKETING_VERSION = %s;\n\t\tCURRENT_PROJECT_VERSION = 90;\n' "$2" > Maer.xcodeproj/project.pbxproj
    git add -A; git commit -q --no-verify -m "Version $2"
    clear_stub; afresh; all_suites; fixture 0 bash scripts/lauf.sh verteilt; full_at="$(git rev-parse HEAD)"; clear_stub
}
ran_suites() { grep '^part ' "$STUB/xcodebuild.log" 2>/dev/null | sed 's/.* //' | sort -u | tr '\n' ' '; }
# 252. The next final run of the same version is the correction after the
# first, for both words, and says so; at a tree that is green already nothing
# runs; a stamp of the same version alone changes nothing of that.
stamped_full einmal 9.0; wrong=""
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && [ -z "$(ran_suites)" ] && echo "$said" | grep -q "steht schon, kein Lauf"; } || wrong="$wrong [same tree: rc=$rc $(ran_suites) $said]"
for way in verteilt abschluss; do
    sed -i '' "s/VERSION = 9[0-9]*;/VERSION = 9$((${#way} % 10));/" Maer.xcodeproj/project.pbxproj
    change Sources/Models/PlaybackSkip.swift "// $way" "A correction before $way"; clear_stub
    said="$(bash scripts/lauf.sh $way 2>&1)"; rc=$?
    { [ $rc = 0 ] && notes_of HEAD | grep -q "^lauf art=korrektur .*voll=$full_at " && echo "$said" | grep -q "^lauf: 9.0 hat seinen vollen Lauf an .*: nachlauf statt $way" \
        && ! ran_suites | grep -q AlphaTests && ran_suites | grep -q PlaybackSkipTests; } || wrong="$wrong [$way: rc=$rc $(ran_suites) $said $(notes_of HEAD)]"
done
rules_verdict "252 the second final run of a version is the correction after the first"
# 253. A reason runs all of it again and stands in the note; without one, and
# with any other word, nothing starts.
change Sources/Models/PlaybackSkip.swift "// again" "One more change"; clear_stub; wrong=""
for bad in "--voll" "--ganz" "--voll a b"; do
    # reason: the words are split on purpose
    said="$(bash scripts/lauf.sh verteilt $bad 2>&1)"; rc=$?
    { [ $rc = 2 ] && [ ! -e "$STUB/xcodebuild.log" ]; } || wrong="$wrong [$bad: rc=$rc $said]"
done
said="$(bash scripts/lauf.sh verteilt --voll "the player is new" 2>&1)"; rc=$?
{ [ $rc = 0 ] && ran_suites | grep -q AlphaTests && notes_of HEAD | grep -q "^lauf art=abschluss .* grund=the_player_is_new$"; } || wrong="$wrong [reason: rc=$rc $(ran_suites) $said $(notes_of HEAD)]"
rules_verdict "253 a second full run of a version asks for a reason and notes it"
# 254. What the selection cannot place runs whole, never less, with the path
# as the reason; a new version has its own full run.
stamped_full einmal-fremd 9.0; wrong=""
mkdir -p Neu; change Neu/unbekannt.txt "new" "A file of no known group"
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && ran_suites | grep -q AlphaTests && notes_of HEAD | grep -q "^lauf art=abschluss .* grund=.*Neu/unbekannt.txt" && echo "$said" | grep -q "doch nachlauf reicht nicht"; } || wrong="$wrong [unknown: rc=$rc $(ran_suites) $said]"
sed -i '' 's/9\.0;/9.1;/' Maer.xcodeproj/project.pbxproj; git commit -qa --no-verify -m "Version 9.1"; clear_stub
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && ran_suites | grep -q AlphaTests && echo "$said" | grep -q "der erste volle Lauf fuer 9.1"; } || wrong="$wrong [version: rc=$rc $(ran_suites) $said]"
rules_verdict "254 an unknown path and a new version run whole"
# 255. After a red full run of the version the next word is the correction
# too: its red case and what changed.
red_full einmal-rot; printf '\t\tMARKETING_VERSION = 9.0;\n' > Maer.xcodeproj/project.pbxproj; git add -A; git commit -q --no-verify -m "Version 9.0"
wrong=""; two_suites; clear_stub; afresh; echo AAAA2700-0000-0000-0000-000000000000 > "$STUB/part-red"; fixture red-run bash scripts/lauf.sh verteilt; full_at="$(git rev-parse HEAD)"
change MaerTests/FourButtonsTests.swift "// corrected" "The case is corrected"
all_suites; clear_stub; echo '◇ Test "the row keeps four buttons" started.' > "$STUB/warnings"
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && notes_of HEAD | grep -q "^lauf art=korrektur .*voll=$full_at rote=27:FourButtonsTests/four() "; } || wrong="$wrong [rc=$rc $said $(notes_of HEAD)]"
rules_verdict "255 the final run after a red one of the version is its correction"
# 256. What lies beside the app is known to a correction: the run script, the
# hooks, a picture, the stamp; a phase of the build and a line of the project
# beyond the stamp are not.
stamped_full einmal-bekannt 9.0; wrong=""
tree="$(git rev-parse 'HEAD^{tree}')"
for file in scripts/lauf.sh scripts/lauf/karte.txt scripts/hooks/pre-push screenshots/en/1.png .github/ISSUE_TEMPLATE/a.yml; do
    mkdir -p "$(dirname "$file")"; echo "# later" >> "$file"
done
sed -i '' 's/= 90;/= 91;/' Maer.xcodeproj/project.pbxproj; git add -A; git commit -q --no-verify -m "Beside the app"
said="$(python3 -I scripts/lauf/auswahl.py --seit "$tree" 2>&1)"
{ ! echo "$said" | grep -qE '^voll' && echo "$said" | grep -q '^datei FenceTests$'; } || wrong="$wrong [beside: $said]"
echo "# later" >> scripts/release-keys.sh; echo "OTHER = 1;" >> Maer.xcodeproj/project.pbxproj; git add -A; git commit -q --no-verify -m "Part of the build"
said="$(python3 -I scripts/lauf/auswahl.py --seit "$tree" 2>&1)"
[ "$(echo "$said" | sort | tr '\n' '|')" = "voller Lauf: Maer.xcodeproj/project.pbxproj|voller Lauf: scripts/release-keys.sh|" ] || wrong="$wrong [build: $said]"
rules_verdict "256 a correction knows what lies beside the app"
# 257. Before it begins a final run says what the push will still ask. A red
# commit of only scripts without its proof is a hint and holds no push; one
# of a test of the app holds it.
fresh_branch vorher-gesagt; clear_stub; afresh; all_suites; wrong=""
change scripts/lauf/test-lauf.sh "# red" "Red: a case of the run script"; tools_red="$(git rev-parse --short HEAD)"
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && echo "$said" | sed -n '1,/Simulatoren bereit/p' | grep -q "dem Push fehlt ausser diesem Lauf: nur ein Hinweis, Skripte ohne Beleg des Rots: $tools_red; frei sind"; } || wrong="$wrong [hint: rc=$rc $said]"
said="$(bash scripts/lauf.sh push dev 2>&1)"; rc=$?; restore_dev; git fetch -q origin
{ [ $rc = 0 ] && echo "$said" | grep -q "nur ein Hinweis, Skripte ohne Beleg des Rots: $tools_red"; } || wrong="$wrong [push: rc=$rc $said]"
change MaerTests/PlaybackSkipTests.swift "// red" "Red: a case of the app"; app_red="$(git rev-parse --short HEAD)"; clear_stub
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && echo "$said" | sed -n '1,/Simulatoren bereit/p' | grep -q "ohne Beleg des Rots im Paket: $app_red (lauf.sh rotbeweis"; } || wrong="$wrong [said: rc=$rc $said]"
said="$(bash scripts/lauf.sh push dev 2>&1)"; rc=$?; restore_dev; git fetch -q origin
{ [ $rc != 0 ] && echo "$said" | grep -q "ohne Beleg des Rots im Paket: $app_red"; } || wrong="$wrong [held: rc=$rc $said]"
rules_verdict "257 a final run says first what the push will ask, and scripts hold nothing"
# 258. The testbeds of a final run come after the note of the app and leave
# their own; a red one leaves the note of the app, ends the run red and stops
# the push of these scripts.
wrong=""
for bench in green red; do
    fresh_branch "bett-$bench"; change scripts/lauf.sh "# a line" "A line in the run script"; clear_stub; afresh; all_suites
    [ $bench = green ] || touch "$STUB/bench-red"
    said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?; lines="$(notes_of HEAD | sed -n 's/^lauf art=\([a-z]*\).*ergebnis=\([a-z]*\).*/\1:\2/p' | tr '\n' ' ')"
    push="$(bash scripts/lauf.sh push dev 2>&1)"; rc_push=$?; restore_dev; git fetch -q origin
    if [ $bench = green ]; then { [ $rc = 0 ] && [ $rc_push = 0 ] && [ "$lines" = "abschluss:gruen pruefstand:gruen " ]; } || wrong="$wrong [green: rc=$rc push=$rc_push $lines $said $push]"
    else { [ $rc = 1 ] && [ $rc_push != 0 ] && [ "$lines" = "abschluss:gruen pruefstand:rot " ] && echo "$push" | grep -q "Pruefstaende der Skripte sind rot: a_red_case_of_lauf\|Pruefstaende der Skripte sind rot: a red case of lauf"; } || wrong="$wrong [red: rc=$rc push=$rc_push $lines $said $push]"; fi
done
rules_verdict "258 the testbeds hold no note of the app, and red ones hold their scripts"
# 260. A machine without the driver of the silent device starts nothing: no
# build and no simulator, for the split run and for the selection.
wrong=""; stamped_full ohne-ton 9.2; change Sources/Models/PlaybackSkip.swift "// quiet" "A change before a machine without the driver"
for way in verteilt auswahl; do
    clear_stub; said="$(LAUF_STILLER_TREIBER="$DEV/none.driver" bash scripts/lauf.sh $way 2>&1)"; rc=$?
    { [ $rc = 2 ] && [ ! -e "$STUB/xcodebuild.log" ] && ! grep -q '^boot' "$STUB/simctl.log" 2>/dev/null && echo "$said" | grep -q "stille Geraet fehlt.*none.driver"; } || wrong="$wrong [$way: rc=$rc $(ls "$STUB") $said]"
done
rules_verdict "260 without the driver of the silent device no run starts"
# 261. The runs that measure the app send their notes themselves, green and
# red, beside the ones another machine left on the server meanwhile; a push
# takes the ones of the server in. A server out of reach leaves the run and
# its note as they are, and says so.
wrong=""; here_and_there() { [ "$(git ls-remote origin refs/notes/lauf | cut -f1)" = "$(git rev-parse refs/notes/lauf)" ]; }
other="$WORK/other"; git clone -q "$WORK/origin.git" "$other" 2>/dev/null
( cd "$other"; git config user.email w@example.org; git config user.name w ) || wrong="$wrong [no second machine]"
elsewhere() { # <words>: a note of another machine at the first commit
    ( cd "$other" && git fetch -q origin "+refs/notes/lauf:refs/notes/lauf" 2>/dev/null; git notes --ref=lauf append -m "$1" "$BASE" 2>/dev/null \
        && git -c core.hooksPath=/dev/null push -q origin refs/notes/lauf:refs/notes/lauf 2>/dev/null ) || wrong="$wrong [the other machine did not send: $1]"
}
stamped_full senden 9.3; here_and_there || wrong="$wrong [the full run did not send]"
noted="$(git rev-parse refs/notes/lauf)"; git update-ref -d refs/notes/lauf
said="$(bash scripts/lauf.sh push zweig 2>&1)"; rc=$?
{ [ $rc = 0 ] && here_and_there && [ "$(git ls-remote origin refs/heads/senden | cut -f1)" = "$(git rev-parse HEAD)" ]; } || wrong="$wrong [push: rc=$rc $said]"
[ "$(git rev-parse -q --verify refs/notes/lauf)" ] || git update-ref refs/notes/lauf "$noted"
elsewhere "lauf from=elsewhere"; change Sources/Models/PlaybackSkip.swift "// sent" "A correction beside another machine"; clear_stub
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?
{ [ $rc = 0 ] && here_and_there && notes_of HEAD | grep -q "art=korrektur" && notes_of "$BASE" | grep -q "from=elsewhere"; } || wrong="$wrong [beside: rc=$rc $said]"
elsewhere "lauf from=again"; red_full senden-rot
{ here_and_there && notes_of HEAD | grep -q "ergebnis=rot" && notes_of "$BASE" | grep -q "from=again"; } || wrong="$wrong [red: $(notes_of HEAD)]"
git checkout -q senden
change Sources/Models/PlaybackSkip.swift "// alone" "A correction without a server"; clear_stub; git remote set-url origin "$WORK/none.git"
said="$(bash scripts/lauf.sh verteilt 2>&1)"; rc=$?; git remote set-url origin "$WORK/origin.git"
{ [ $rc = 0 ] && notes_of HEAD | grep -q "art=korrektur" && echo "$said" | grep -q "gingen nicht zum Server"; } || wrong="$wrong [alone: rc=$rc $said]"
rules_verdict "261 a run sends its notes beside those of another machine, and a push takes them in"
# 262. The last line of a note is the last word, so the notes of another
# machine come in by their date: a green one from before does not lift the
# full run of here that blocks, a block from before does not hold the green
# one of here, and a line both sides hold stands once.
wrong=""
far_note() { # <fields before the tree> [fields after the date]: from the other machine, at this commit, years ago
    ( cd "$other" && git fetch -q "$REPO" HEAD && tree="$(git rev-parse 'FETCH_HEAD^{tree}')" && git fetch -q origin "+refs/notes/lauf:refs/notes/lauf" && git notes --ref=lauf append -m "lauf $1 baum=$tree datum=2020-01-01T10:00:00${2:+ $2}" "$here" \
        && git -c core.hooksPath=/dev/null push -q origin refs/notes/lauf:refs/notes/lauf ) >/dev/null 2>&1 || wrong="$wrong [the other machine did not send: $1]"
}
taken_in() { # <what> <end of nachtrag> [its words]: a push takes the notes in, whatever it says itself, and nachtrag asks the last word
    said="$(bash scripts/lauf.sh push zweig 2>&1)"; notes_of HEAD | grep -q "datum=2020" || wrong="$wrong [$1: not taken in: $said]"
    [ "$(notes_of HEAD | grep '^lauf ' | head -1 | grep -c 'datum=2020')" = 1 ] || wrong="$wrong [$1: the old line is not the first: $(notes_of HEAD)]"
    [ -z "$(notes_of HEAD | grep . | sort | uniq -d)" ] || wrong="$wrong [$1: a line stands twice: $(notes_of HEAD)]"
    said="$(bash scripts/lauf.sh nachtrag 2>&1)"; rc=$?
    { [ $rc = "$2" ] && echo "$said" | grep -q "${3:-}"; } || wrong="$wrong [$1: nachtrag rc=$rc $said]"
}
fresh_branch wort-rot; git commit -q --no-verify --allow-empty -m "A commit whose full run was cut short"; here="$(git rev-parse HEAD)"
git notes --ref=lauf append -m "lauf art=sperre laufzeiten=27,18.6 ergebnis=rot baum=$(git rev-parse 'HEAD^{tree}') datum=$(date +%Y-%m-%dT%H:%M:%S)" HEAD 2>/dev/null
far_note "art=abschluss laufzeiten=27,18.6 ergebnis=gruen" "zaeune=7 regeln=7"; clear_stub; taken_in "an old green" 1 "(gesperrt)"
stamped_full wort-gruen 9.4; here="$(git rev-parse HEAD)"
far_note "art=sperre laufzeiten=27,18.6 ergebnis=rot"
git notes --ref=lauf append -m "lauf here=too datum=$(date +%Y-%m-%dT%H:%M:%S)" HEAD 2>/dev/null; clear_stub; taken_in "an old red" 0
rules_verdict "262 the notes of another machine come in by their date, each line once"
git checkout -q dev; git branch -q -D ohne-ton senden senden-rot wort-rot wort-gruen; restore_dev; git fetch -q origin
git checkout -q dev; git branch -q -D einmal einmal-fremd einmal-rot einmal-bekannt vorher-gesagt bett-green bett-red; restore_dev; reset_base; all_suites

unset LAUF_SIMS_27 LAUF_SIMS_18
git checkout -q dev; git branch -q -D split; reset_base

# The note of the documents: main and a tag go out only when every document
# of the list is checked in the version the commit has and no code came after
# what was read. The release here is the usual one: the code, its reading, a
# corrected document, the version stamp, each a commit of its own.
fresh_branch dokumente; clear_stub
mkdir -p Maer.xcodeproj
printf '\t\tMARKETING_VERSION = 9.0;\n\t\tCURRENT_PROJECT_VERSION = 90;\n\t\tNAME = "Maer";\n' > Maer.xcodeproj/project.pbxproj
git add -A; git commit -q --no-verify -m "A project with a stamp"
change Sources/Models/PlaybackSkip.swift "// the last code" "The last code before the release"
doc_read="$(git rev-parse HEAD)"
change docs/a.md "a corrected line" "A corrected document"; doc_corrected="$(git rev-parse HEAD)"
sed -i '' 's/9\.0;/9.70;/; s/= 90;/= 970;/' Maer.xcodeproj/project.pbxproj
change README.md "9.70 (Build 970)" "Version stamp 9.70 Build 970"
doc_stamp="$(git rev-parse HEAD)"; green_note abschluss
doc_hook() { with_git "" hook_line "$1" "$1" refs/tags/v9.70 v9.70; }
doc_says() { # <what> <words>: refused, and with these words
    { [ $RC -ne 0 ] && echo "$SAID" | grep -qE -- "$2"; } || wrong="$wrong [$1: rc=$RC $(echo "$SAID" | tail -1 | cut -c1-160)]"
}

# 243. Without the note a tag and main are refused and the note is named; dev
# goes through with the note of the full run alone.
wrong=""; git tag -f v9.70 "$doc_stamp" >/dev/null 2>&1
doc_hook "$doc_stamp"; doc_says tag "verlangt den Vermerk der Dokumente.*kein Vermerk der Dokumente"
with_git "" hook_line "$doc_stamp" "$doc_stamp" refs/heads/main v9.70; doc_says main "^pre-push: main verlangt den Vermerk der Dokumente"
with_git "" hook_line "$doc_stamp" "$doc_stamp" refs/heads/dev; went dev
rules_verdict "243 main and a tag ask for the note of the documents, dev does not"

# 244. A usual release passes: the code read before the corrected document
# and the stamp, the sheet of the whole list, its note at the stamp. The
# sheet refuses an open verdict, a missing file, a version that is not the
# commit's, a reading nobody named, and an open tree.
wrong=""; sheet="$WORK/bogen"; early="$WORK/bogen-frueh"
bash scripts/lauf.sh dokumente bogen "$doc_read" > "$early" 2>"$WORK/said" || wrong="$wrong [no sheet: $(cat "$WORK/said")]"
[ "$(grep -cE '^offen [0-9a-f]{40} (nutzer|technik|haus) ' "$early")" = 3 ] && grep -qx "gelesen offen" "$early" || wrong="$wrong [sheet: $(grep -v '^#' "$early" | tr '\n' ',')]"
sed -i '' "s/^offen/stimmt/; s/^gelesen .*/gelesen $doc_read/" "$early"
sheet_note() { with_git "" bash scripts/lauf.sh dokumente vermerk "$sheet"; }
cp "$early" "$sheet"; sheet_note; doc_says stale "nach der Pruefung geaendert: README.md, docs/a.md"
bash scripts/lauf.sh dokumente bogen --nach "$early" > "$sheet" 2>"$WORK/said" || wrong="$wrong [no second sheet: $(cat "$WORK/said")]"
[ "$(grep -c '^offen ' "$sheet")" = 2 ] && grep -qE '^stimmt .* docs/documents.txt$' "$sheet" && grep -qx "gelesen $doc_read" "$sheet" || wrong="$wrong [taken over: $(grep -v '^#' "$sheet" | tr '\n' ',')]"
sheet_note; doc_says open "ohne Urteil: README.md, docs/a.md"
sed -i '' 's/^offen/berichtigt/' "$sheet"; cp "$sheet" "$WORK/bogen-ganz"
grep -v ' docs/a.md$' "$WORK/bogen-ganz" > "$sheet"; sheet_note; doc_says gap "nicht geprueft: docs/a.md"
sed 's/^gelesen .*/gelesen offen/' "$WORK/bogen-ganz" > "$sheet"; sheet_note; doc_says unread "nicht, bis zu welchem Commit"
sed 's/^berichtigt/passt/' "$WORK/bogen-ganz" > "$sheet"; sheet_note; doc_says word "nicht lesbar"
cp "$WORK/bogen-ganz" "$sheet"; echo open > open.txt; sheet_note; doc_says dirty "nicht sauber"; rm -f open.txt
git notes --ref=dokumente show "$doc_stamp" >/dev/null 2>&1 && wrong="$wrong [a refused sheet left a note]"
sheet_note; went sheet
[ "$(git notes --ref=dokumente show "$doc_stamp" 2>/dev/null | cut -d' ' -f1 | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }')" = "berichtigt=2 dokumente=1 stimmt=1 " ] || wrong="$wrong [note: $(git notes --ref=dokumente show "$doc_stamp" 2>&1 | tr '\n' ',')]"
git tag -d v9.70 >/dev/null 2>&1
git -c core.hooksPath=/dev/null push -q -f origin "$doc_stamp:refs/heads/dev" 2>/dev/null; git fetch -q origin
main_was="$(remote_ref refs/heads/main)"
git notes --ref=dokumente show "$doc_stamp" > "$WORK/doc-note" 2>/dev/null; git notes --ref=dokumente remove "$doc_stamp" >/dev/null 2>&1
with_git "" bash scripts/lauf.sh release v9.70 970 --sha "$doc_stamp" --main; doc_says release "release verlangt den Vermerk der Dokumente"
[ -z "$(remote_ref refs/tags/v9.70)" ] && [ "$(remote_ref refs/heads/main)" = "$main_was" ] || wrong="$wrong [released without the note]"
git tag -d v9.70 >/dev/null 2>&1; git notes --ref=dokumente add -f -F "$WORK/doc-note" "$doc_stamp" 2>/dev/null
with_git "" bash scripts/lauf.sh dokumente senden; went send
[ -n "$(git ls-remote origin refs/notes/dokumente)" ] || wrong="$wrong [the note is not on the server]"
with_git "" bash scripts/lauf.sh release v9.70 970 --sha "$doc_stamp" --main; went released
[ "$(remote_ref refs/heads/main)" = "$doc_stamp" ] && [ -n "$(remote_ref refs/tags/v9.70)" ] || wrong="$wrong [not on the server]"
git -c core.hooksPath=/dev/null push -q -f origin ":refs/tags/v9.70" "$main_was:refs/heads/main" 2>/dev/null; restore_dev; git fetch -q origin; git tag -d v9.70 >/dev/null 2>&1
rules_verdict "244 a usual release passes with the note of a whole sheet"

# 245. The judge: a note of another commit, a document changed after its
# check, a document missing from the note, code after what was read (a
# source, a test, the project beyond the stamp, a file the list does not
# name), a reading that lies not behind the commit, a note nobody can read, a
# commit without a list, an entry without a file, and a git that ends with an
# error, which is no answer.
wrong=""
doc_judged() { # <what> <words> <commit>
    git notes --ref=lauf add -f -m "lauf art=abschluss laufzeiten=27,18.6 ergebnis=gruen zaeune=7 regeln=7 baum=$(git rev-parse "$3^{tree}")" "$3" 2>/dev/null
    doc_hook "$3"; doc_says "$1" "$2"
}
doc_after() { # <what> <words> <file> <line>: one more commit after the stamp
    git checkout -q -B dokumente-danach "$doc_stamp"; mkdir -p "$(dirname "$3")"; change "$3" "$4" "A commit after the check: $1"
    doc_note HEAD "$doc_read"; doc_judged "$1" "$2" "$(git rev-parse HEAD)"
}
doc_note "$doc_stamp" "$doc_read"; doc_hook "$doc_stamp"; went whole
doc_after source "kam Code dazu: Sources/Models/Lonely.swift" Sources/Models/Lonely.swift "// later"
doc_after test "kam Code dazu: MaerTests/PlaybackSkipTests.swift" MaerTests/PlaybackSkipTests.swift "// later"
doc_after project "kam Code dazu: Maer.xcodeproj/project.pbxproj" Maer.xcodeproj/project.pbxproj "OTHER = 1;"
doc_after unlisted "kam Code dazu: docs/new.md" docs/new.md "a page"
doc_after gone "Dateien, die es nicht gibt: docs/none.md" docs/documents.txt "haus docs/none.md"
git checkout -q -B dokumente-danach "$doc_stamp"; change docs/a.md "later" "A document after the check"
git notes --ref=dokumente add -f -m "$(doc_text "$doc_stamp" "$doc_read")" HEAD 2>/dev/null
doc_judged changed "nach der Pruefung geaendert: docs/a.md" "$(git rev-parse HEAD)"
git checkout -q -B dokumente-danach "$doc_stamp"; change Sources/Models/Lonely.swift "// later" "Code after the check"
doc_judged elsewhere "kein Vermerk der Dokumente am Commit" "$(git rev-parse HEAD)"
git notes --ref=dokumente add -f -m "$(doc_text "$doc_stamp" "$doc_read")" HEAD 2>/dev/null
doc_judged copied "gehoert zu einem anderen Inhalt" "$(git rev-parse HEAD)"
later="$(git rev-parse HEAD)"; doc_note "$doc_stamp" "$later"; doc_judged ahead "liegt nicht vor" "$doc_stamp"
git notes --ref=dokumente add -f -m "$(doc_text "$doc_stamp" "$doc_read" | grep -v ' README.md$')" "$doc_stamp" 2>/dev/null
doc_judged missing "nicht geprueft: README.md" "$doc_stamp"
for text in "geprueft" "$(doc_text "$doc_stamp" | sed 1d)" "$(doc_text "$doc_stamp" | sed 's/^stimmt/offen/')" "$(doc_text "$doc_stamp" | sed '1s/gelesen=[0-9a-f]*/gelesen=/')"; do
    git notes --ref=dokumente add -f -m "$text" "$doc_stamp" 2>/dev/null; doc_judged unreadable "ist nicht lesbar" "$doc_stamp"
done
git checkout -q -B dokumente-danach "$doc_stamp"; git rm -q docs/documents.txt; git commit -q --no-verify -m "No list"
doc_note HEAD "$doc_read"; doc_judged no-list "hat kein Verzeichnis" "$(git rev-parse HEAD)"
git checkout -q dokumente; doc_note "$doc_stamp" "$doc_read"
for call in '^notes --ref=dokumente show' '^ls-tree -r' "^show $doc_stamp:docs/documents.txt" '^diff --no-renames' "^merge-base --is-ancestor $doc_read"; do
    with_git "$call" hook_line "$doc_stamp" "$doc_stamp" refs/tags/v9.70 v9.70; stopped "$call" "konnte nicht fragen"
done
rules_verdict "245 the note of the documents holds only for what was checked and read"

# 246. The next check begins at what the last one read: the sheet names it,
# the code and the documents that changed since, and the note carries it.
wrong=""; change Sources/Models/Lonely.swift "// next" "Code of the next version"; change docs/a.md "next" "A document of the next version"
bash scripts/lauf.sh dokumente bogen > "$sheet" 2>"$WORK/said" || wrong="$wrong [no sheet: $(cat "$WORK/said")]"
grep -q "^# Seit: $doc_read" "$sheet" && grep -qx "# Code seither: 1 Dateien. Dokumente geaendert: README.md docs/a.md" "$sheet" || wrong="$wrong [$(grep '^# [SC]' "$sheet" | tr '\n' ',')]"
sed -i '' "s/^offen/stimmt/; s/^gelesen .*/gelesen HEAD/" "$sheet"; sheet_note; went next
git notes --ref=dokumente show HEAD 2>/dev/null | head -1 | grep -q "^dokumente gelesen=$(git rev-parse HEAD) seit=$doc_read " || wrong="$wrong [$(git notes --ref=dokumente show HEAD 2>&1 | head -1)]"
rules_verdict "246 the next check begins at what the last one read"
git checkout -q dev; git branch -q -D dokumente dokumente-danach; reset_base

# 249. A commit from before the list of the documents, beside the one that
# brought it to dev, needs no note of them; one that took the list out does.
wrong=""
git checkout -q --orphan alt-ohne-liste; git rm -q --cached docs/documents.txt; git commit -q --no-verify -m "A version from before the list"; before_list="$(git rev-parse HEAD)"
git checkout -q -f dev; git checkout -q -b liste-weg; git rm -q docs/documents.txt; git commit -q --no-verify -m "The list went"; without_list="$(git rev-parse HEAD)"
out="$(bash scripts/lauf.sh vermerk "$before_list" dokumente 2>&1)"; rc=$?
[ $rc = 0 ] && [ "$out" = "antwort vermerk $before_list dokumente: ja" ] || wrong="$wrong [before: rc=$rc $out]"
out="$(bash scripts/lauf.sh vermerk "$without_list" dokumente 2>&1)"; rc=$?
[ $rc = 1 ] || wrong="$wrong [went: rc=$rc $out]"
with_git "^log --diff-filter=A .*documents.txt" bash scripts/lauf.sh vermerk "$before_list" dokumente; [ "$RC" = 2 ] || wrong="$wrong [git failed: rc=$RC]"
git checkout -q -f dev; git branch -q -D alt-ohne-liste liste-weg; reset_base
rules_verdict "249 a version from before the list of the documents needs no note of them"

# 250. The stamp of the real project: a Release build from a commit that is
# not on dev stops, one named a measurement goes through and carries a mark
# in place of the commit, which no release takes; an archive never does.
wrong=""; stamp_repo="$WORK/stamp"; git init -q "$stamp_repo"
python3 - "$REAL/Maer.xcodeproj/project.pbxproj" > "$WORK/stamp.sh" <<'PY'
import json, plistlib, subprocess, sys
project = plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", sys.argv[1]], capture_output=True, check=True).stdout)
found = [o["shellScript"] for o in project["objects"].values() if "GitSHA" in o.get("shellScript", "")]
assert len(found) == 1
print(found[0])
PY
( cd "$stamp_repo"; git config user.email w@example.org; git config user.name w; echo a > a; git add a; git commit -q --no-verify -m one; git update-ref refs/remotes/origin/dev HEAD; echo b > a; git commit -q --no-verify -am two )
stamp() { # <variables>...: leaves RC, SAID and MARK
    plutil -create xml1 "$WORK/built.plist"
    SAID="$(env SRCROOT="$stamp_repo" TARGET_BUILD_DIR="$WORK" INFOPLIST_PATH=built.plist DERIVED_FILE_DIR="$WORK/derived" CONFIGURATION=Release "$@" sh "$WORK/stamp.sh" 2>&1)"; RC=$?
    MARK="$(plutil -extract GitSHA raw "$WORK/built.plist" 2>/dev/null)"
}
head_two="$(git -C "$stamp_repo" rev-parse --short HEAD)"
stamp ACTION=build; [ $RC != 0 ] && echo "$SAID" | grep -q "not on origin/dev" || wrong="$wrong [plain: rc=$RC $SAID]"
stamp ACTION=build MAER_MEASUREMENT=YES; [ $RC = 0 ] && [ "$MARK" = "measurement-$head_two" ] || wrong="$wrong [measurement: rc=$RC mark=$MARK $SAID]"
git -C "$stamp_repo" rev-parse -q --verify "$MARK^{commit}" >/dev/null 2>&1 && wrong="$wrong [the mark names a commit]"
stamp ACTION=install MAER_MEASUREMENT=YES; [ $RC != 0 ] && echo "$SAID" | grep -q "never an archive" || wrong="$wrong [archive: rc=$RC $SAID]"
echo c > "$stamp_repo/a"; stamp ACTION=build MAER_MEASUREMENT=YES; [ $RC != 0 ] && echo "$SAID" | grep -q "dirty tree" || wrong="$wrong [dirty: rc=$RC $SAID]"
git -C "$stamp_repo" checkout -q -- a; git -C "$stamp_repo" update-ref refs/remotes/origin/dev HEAD
stamp ACTION=install; [ $RC = 0 ] && [ "$MARK" = "$head_two" ] || wrong="$wrong [usual: rc=$RC mark=$MARK $SAID]"
rules_verdict "250 a measurement of the store build is marked and never an archive"

# 103. A fixture that runs lauf.sh and throws its output away checks what
# it got: it goes through the helper fixture, keeps its return in a
# variable or behind && or ||, or says in a comment starting with "# reason:"
# on its line or the line above why its return does not matter. A fixture
# that stops unseen leaves the cases after it green on another state than
# their comment says.
bare_fixtures() {
    python3 - "$1" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
for i, line in enumerate(lines):
    if line.strip().startswith("#") or not re.search(r"lauf\.sh.*>/dev/null", line):
        continue
    # A return counts only when it is read after it is kept, and || true
    # or || : swallows it.
    kept = re.search(r"\b(\w+)=\$\?", line)
    if kept and any(re.search(r"\$\{?" + kept.group(1) + r"\b", later) for later in lines[i + 1:]):
        continue
    if re.search(r">/dev/null 2>&1\s*(&&|\|\|)", line) and not re.search(r"\|\|\s*(true|:)(\s|;|$)", line):
        continue
    if "# reason:" in line or (i > 0 and lines[i - 1].strip().startswith("# reason:")):
        continue
    print(i + 1)
PY
}
probe="$TEMP/bare-probe.sh"; L="lauf.sh"
printf '%s\n' "bash scripts/$L abschluss >/dev/null 2>&1" \
    "bash scripts/$L abschluss >/dev/null 2>&1; rc=\$?" \
    "# reason: the run only leaves its note" "bash scripts/$L auswahl >/dev/null 2>&1" \
    "[ \$rc = 0 ] || echo stopped" \
    "bash scripts/$L abschluss >/dev/null 2>&1 || true" \
    "bash scripts/$L abschluss >/dev/null 2>&1 || :" \
    "bash scripts/$L abschluss >/dev/null 2>&1; unread=\$?" > "$probe"
bare="$(bare_fixtures "$LAUF/test-lauf.sh")"
if [ -z "$bare" ] && [ "$(bare_fixtures "$probe" | tr '\n' ',')" = "1,6,7,8," ]; then
    ok "103 every fixture of lauf.sh checks its return or says why not"
else
    fail "103 every fixture of lauf.sh checks its return or says why not" "$(echo "$bare" | grep -c .) bare, at lines $(echo $bare | tr ' ' ',' | cut -c1-160); probe: $(bare_fixtures "$probe" | tr '\n' ',')"
fi

#=== Teil alle
echo "$SECONDS" > "$BETT_ZEIT"
echo "failures: $failures"
[ "$failures" -eq 0 ]
