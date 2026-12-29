#!/bin/bash
# test-hooks.sh: the witnesses of the commit hooks. Builds a throwaway
# repository with these hooks, and for every rule commits one case the hook
# must refuse and one it must let through. Prints one line per case and
# exits non-zero when any case goes the wrong way.
set -u
HOOKS="$(cd "$(dirname "$0")" && pwd)"
# A name the hooks refuse, taken from their one list: the workshop does not
# carry the names itself.
ROLE="$(python3 -I "$HOOKS/rules.py" rolle)" || exit 2
ROLE_CAPITAL="$(echo "${ROLE:0:1}" | tr '[:lower:]' '[:upper:]')${ROLE:1}"
ROLE_UPPER="$(echo "$ROLE" | tr '[:lower:]' '[:upper:]')"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hooks-witness.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
REPO="$WORK/repo"
git init -q "$REPO"
cd "$REPO" || exit 2
git config core.hooksPath "$HOOKS"
git config user.name lzs
git config user.email 352619651+maer-lzs@users.noreply.github.com
# The witness repository lies in a temporary path on purpose: it carries the
# throwaway mark, so only the rule about such trees decides there.
echo "witness repository of the commit hooks" > .wegwerf
mkdir -p Sources docs
echo "base" > docs/base.md
git add -A && git commit -q -m "Base of the witness repository" --no-verify

failures=0
# The mark of a green run of the text fences for the staged tree, where
# lauf.sh texte writes it: a witness of another rule that commits a document
# carries it, so only the cases of the text gate below decide about it.
mark_texts() {
    local marks
    marks="$(git rev-parse --path-format=absolute --git-common-dir)/lauf/texte"
    mkdir -p "$(dirname "$marks")"; echo "texte baum=$(git write-tree) ergebnis=gruen" >> "$marks"
}
is_text() { echo "$1" | grep -qE '(^docs/|^site/|\.md$|^README)'; }
# expect <refuse|pass> <name> <file> <content> <message>
expect() {
    local want="$1" name="$2" file="$3" content="$4" message="$5"
    mkdir -p "$(dirname "$file")"
    printf '%s\n' "$content" >> "$file"
    git add "$file"
    is_text "$file" && mark_texts
    if git commit -q -m "$message" >/dev/null 2>"$WORK/err"; then got=pass; else got=refuse; fi
    if [ "$got" = "$want" ]; then
        echo "ok   $want  $name"
    else
        echo "FAIL want $want, got $got: $name"; sed 's/^/     /' "$WORK/err" | head -3
        failures=$((failures + 1))
    fi
    # Leave the index clean for the next case.
    git reset -q --hard HEAD
}

expect refuse "message names a role"        docs/a.md "one" "The $ROLE session adds a line"
expect pass   "message without a name"      docs/a.md "two" "A line about the queue"
expect refuse "message carries a trailer"   docs/b.md "one" $'Adds a line\n\nCo-Authored-By: Someone <a@b.c>'
expect refuse "message names a channel code" docs/b.md "two" "Builds K-EQ-13 in the sheet"
expect refuse "message cites a decision"    docs/b.md "three" "Entscheid A is built"
expect refuse "message carries a dash"      docs/c.md "one" "The row — four buttons"
expect refuse "message is German"           docs/c.md "two" "Die Taste wird nicht mehr gezeigt"
expect pass   "message quotes one German word" docs/c.md "three" "The notice says Schon abonniert"
expect pass   "message quotes a German sentence in quotation marks" docs/c.md "four" 'The line said "Wenn an, erscheinen Künstler und Alben" before'
expect refuse "comment is German"           Sources/A.swift "// Die Zeile wird nicht mehr gezeigt" "A comment in the source"
expect pass   "comment is English"          Sources/B.swift "// The row is shown once" "A comment in the source"
expect refuse "comment names a role"        Sources/C.swift "// $ROLE_CAPITAL asked for this" "A comment in the source"
expect refuse "line carries an access value" Sources/D.swift 'let token = "abcdef0123456789abcdef0123"' "A constant in the source"
expect pass   "line names a key without its value" Sources/E.swift 'let tokenKey = AppKeys.podcastIndex' "A constant in the source"
# The published test vectors of the Noise handshake are long hex strings by
# nature: under MaerTests/Fixtures/Noise/ the hex rule alone stands aside,
# every other access rule still holds there. The value is built here, so
# this script carries no such string itself.
VECTOR="$(printf 'a1%.0s' {1..32})"
expect pass   "a test vector of the Noise fixtures carries hex" MaerTests/Fixtures/Noise/v.json "{\"key\": \"$VECTOR\"}" "A test vector"
expect refuse "hex outside the Noise fixtures"                MaerTests/Fixtures/Other/v.json "{\"key\": \"$VECTOR\"}" "A test vector"
TOKEN="$(printf 'b2%.0s' {1..12})"
expect refuse "a token in the Noise fixtures"                 MaerTests/Fixtures/Noise/w.json "let token = \"$TOKEN\"" "A test vector"
expect refuse "a password in the Noise fixtures"              MaerTests/Fixtures/Noise/x.json "password = \"$TOKEN\"" "A test vector"
expect refuse "new markdown line carries a dash" docs/d.md "The row – four buttons" "A line in the docs"
expect pass   "new markdown line without a dash" docs/e.md "The row, four buttons" "A line in the docs"

# What already stands in the code and must pass.
expect pass   "message names the app with its umlaut" docs/i.md "one" "Mär shows the sheet"
expect pass   "comment names the app with its umlaut" Sources/G.swift "// Mär keeps the row" "A comment in the source"
expect pass   "new Swift file with the licence header" Sources/H.swift $'// Mär — an audio player for self-hosted open ecosystems\n// Copyright (C) 2026 Laurenz Schröder\n// SPDX-License-Identifier: GPL-3.0-or-later\n// Additional terms apply — see LICENSE-ADDITIONAL-TERMS' "A new file in the source"
expect pass   "German text in a string literal" Sources/I.swift 'Text("Schon abonniert, die Taste wird nicht mehr gezeigt")' "A display text in the source"
expect pass   "German text in the catalog"  Sources/Localizable.xcstrings '"value" : "Die Taste wird nicht mehr gezeigt"' "A display text in the catalog"
expect pass   "German line in the inventory" docs/components.md "| Die Reihe zeigt vier Tasten und nicht mehr fuenf |" "A row of the inventory"

# What would slip through otherwise.
expect refuse "message names a channel hash" docs/j.md "one" "Follows the order as in a2caecfd"
expect refuse "message names a role in capitals" docs/j.md "two" "The $ROLE_UPPER review adds a line"
expect refuse "message names a role inside a word" docs/j.md "three" "A $ROLE-built row"
expect refuse "string holds 40 hex characters" Sources/J.swift 'let seed = "0123456789abcdef0123456789abcdef01234567"' "A constant in the source"
expect refuse "line carries an authorization value" docs/k.md "Authorization: token ghp0123456789abcdefABCDEF" "A line in the docs"
expect refuse "Swift comment carries a dash" Sources/K.swift "// The row — four buttons" "A comment in the source"

# The author: another identity is refused.
git config user.email someone@example.com
expect refuse "another author"              docs/f.md "one" "A line by someone else"
git config user.email 352619651+maer-lzs@users.noreply.github.com

# A tree in a temporary path without the throwaway mark is refused.
rm .wegwerf && git commit -q -am "Drop the mark" --no-verify
expect refuse "tree in a temporary path without the mark" docs/g.md "one" "A line in a temporary tree"
echo "witness repository of the commit hooks" > .wegwerf
git add .wegwerf && git commit -q -m "Mark again" --no-verify

# The changelog hint does not refuse: a change under Sources without the
# changelog passes and says so.
printf '// The rest of the row\n' > Sources/F.swift
git add Sources/F.swift
if git commit -q -m "Another line in the source" 2>"$WORK/err"; then
    grep -q "CHANGELOG" "$WORK/err" && echo "ok   pass  changelog hint without refusal" \
        || { echo "FAIL changelog hint missing"; failures=$((failures + 1)); }
else
    echo "FAIL changelog hint refused the commit"; failures=$((failures + 1))
fi

expect refuse "message names the branch push in German" docs/e.md "one" "Witnesses refused by push zweig"
expect refuse "message names the repeat in German"      docs/e.md "two" "wiederhole runs one case many times"

expect refuse "trailing comment in Swift is German" Sources/H.swift 'let a = 1 // Die Zeile wird nicht mehr gezeigt' "A constant in the source"
expect refuse "Python docstring on one line is German" tools/a.py '"""Die Zeile wird nicht mehr gezeigt."""' "A tool in Python"
expect refuse "Python docstring over lines is German" tools/b.py $'def f():\n    """Reads the file.\n\n    Die Zeile wird nicht mehr gezeigt.\n    """' "A tool in Python"
expect refuse "trailing comment in Python is German" tools/c.py 'x = 1  # Die Zeile wird nicht mehr gezeigt' "A tool in Python"
expect refuse "trailing comment in bash is German" tools/d.sh 'x=1  # Die Zeile wird nicht mehr gezeigt' "A tool in bash"
expect pass   "an address in a Swift string is no comment" Sources/I.swift 'let u = "https://example.org/die/zeile/wird/nicht/mehr/gezeigt"' "A constant in the source"
expect pass   "a hash sign in a bash string is no comment" tools/e.sh 'echo "# Die Zeile wird nicht mehr gezeigt"' "A tool in bash"
expect pass   "technical terms are no channel codes" docs/f.md "one" "Reads UTF-8 names, HTTP-2 and SHA-256 sums with AES-GCM"
expect refuse "a channel code stays refused beside them" docs/f.md "two" "Reads UTF-8 names for K-EQ-13"

# Comments are read from the whole staged file, one tokenizer per language:
# a line inserted into an existing docstring, a block comment or a heredoc
# is judged by where it stands, not by its own text alone.
mkdir -p tools
printf 'def f():\n    """Reads the file.\n\n    Returns the rows.\n    """\n    return 1\n' > tools/doc.py
git add tools/doc.py && git commit -q -m "A tool in Python" >/dev/null 2>&1
python3 - <<'EOF'
p = "tools/doc.py"
lines = open(p).read().split("\n")
lines.insert(3, "    Die Zeile wird nicht mehr gezeigt.")
open(p, "w").write("\n".join(lines))
EOF
git add tools/doc.py
if git commit -q -m "A line in the documentation of a tool" >/dev/null 2>"$WORK/err"; then
    echo "FAIL want refuse: a German line inserted into an existing docstring"; failures=$((failures + 1))
else
    echo "ok   refuse  a German line inserted into an existing docstring"
fi
git reset -q --hard HEAD
expect pass   "a comment marker inside a Swift multiline string is text" Sources/J.swift $'let s = """\n    // Die Zeile wird nicht mehr gezeigt\n    """' "A text in the source"
expect pass   "a comment marker inside a Swift raw string is text" Sources/K.swift 'let s = #"a // Die Zeile wird nicht mehr gezeigt"#' "A text in the source"
expect refuse "a German line inside a nested block comment" Sources/L.swift $'/* outer /* inner */\n   Die Zeile wird nicht mehr gezeigt\n*/' "A comment in the source"
expect refuse "an open quote before a hash sign leaves the shell file unread" tools/f.sh "echo don't # Die Zeile wird nicht mehr gezeigt" "A tool in bash"
expect pass   "a hash sign inside a heredoc is its content" tools/g.sh $'cat <<EOF\n# Die Zeile wird nicht mehr gezeigt\nEOF' "A tool in bash"
expect pass   "a length of a variable is no comment" tools/h.sh 'n=${#list}' "A tool in bash"
expect pass   "an extended Swift regex with quotes is a literal" Sources/N.swift 'let r = #/static let (\w+) = "([^"]+)"/#' "A pattern in the source"
expect pass   "a bare Swift regex with a quote is a literal" Sources/O.swift 'let r = /label: "([^"]+)"/' "A pattern in the source"
expect refuse "a division before a German comment is code" Sources/P.swift 'let q = a / b // Die Zeile wird nicht mehr gezeigt' "A constant in the source"
expect refuse "a Python file that does not parse is not read" tools/i.py 'def f(:' "A tool in Python"
expect refuse "a Swift file with an open string is not read" Sources/M.swift 'let s = "open' "A text in the source"

# The hooks read the index, never the working tree: a file changed after it
# was staged does not change what the hook sees.
printf 'clean\n' > Sources/F.swift && git add Sources/F.swift
printf '// Die Zeile wird nicht mehr gezeigt\n' >> Sources/F.swift
if git commit -q -m "A clean line staged, the working tree changed after" >/dev/null 2>"$WORK/err"; then
    echo "ok   pass  the working tree changed after the staging does not count"
else
    echo "FAIL want pass: the working tree changed after the staging does not count"; failures=$((failures + 1))
fi
git reset -q --hard HEAD
printf '// Die Zeile wird nicht mehr gezeigt\n' > Sources/G.swift && git add Sources/G.swift
printf '// The row is shown once\n' > Sources/G.swift
if git commit -q -m "A German comment staged, the working tree cleaned after" >/dev/null 2>"$WORK/err"; then
    echo "FAIL want refuse: the staged German comment counts though the working tree is clean"; failures=$((failures + 1))
else
    echo "ok   refuse  the staged German comment counts though the working tree is clean"
fi
git reset -q --hard HEAD
rm -f Sources/G.swift
# The throwaway mark counts only in the index: an untracked .wegwerf in a
# temporary tree is no mark.
UNMARKED="$WORK/unmarked"
git init -q "$UNMARKED"
(
    cd "$UNMARKED" || exit 2
    git config core.hooksPath "$HOOKS"; git config user.name lzs; git config user.email 352619651+maer-lzs@users.noreply.github.com
    echo "not staged" > .wegwerf
    echo "a line" > a.md && git add a.md
    git commit -q -m "A line in a temporary tree" >/dev/null 2>&1
) && marked=pass || marked=refuse
if [ "$marked" = refuse ]; then
    echo "ok   refuse  an untracked throwaway mark is no mark"
else
    echo "FAIL want refuse: an untracked throwaway mark is no mark"; failures=$((failures + 1))
fi

# A string statement is a comment wherever it stands in a Python module: as
# the docstring of an attribute and as a block between statements.
expect refuse "a German attribute docstring in Python" tools/m.py $'X = 1\n"""Die Zeile wird nicht mehr gezeigt."""' "A tool in Python"
expect refuse "a German string block between statements in Python" tools/n.py $'import os\nY = os.sep\n"""\nDie Zeile wird nicht mehr gezeigt.\n"""\nZ = 2' "A tool in Python"
# A Swift line that begins with a slash is a division unless it reads as a
# regex literal; a regex never ends on a space, so the comment after it counts.
expect refuse "a German comment after a line that begins with a slash in Swift" Sources/Q.swift $'let w = 4\n    /2 // Die Zeile wird nicht mehr gezeigt /z' "A constant in the source"
# JavaScript regex literals are literals: the line of the site with a quote
# in a character class is read, and its English comment passes.
expect pass   "a JavaScript regex with a quote in a class is a literal" site/k.js $'return encodeURIComponent(value).replace(/[!\'()*]/g, function (c) {\n  return c; // The character is kept\n});' "A script of the site"
# Paths with a space or an umlaut are read like any other path.
expect refuse "a German comment in a file whose path has a space" "Sources/Mit Leer.swift" "// Die Zeile wird nicht mehr gezeigt" "A comment in the source"
expect refuse "a German comment in a file whose path has an umlaut" "Sources/Grüße.swift" "// Die Zeile wird nicht mehr gezeigt" "A comment in the source"
# A here string and a shift inside arithmetic open no heredoc; a Kotlin
# template holds code, and a string inside it is a string.
expect pass   "a here string opens no heredoc" tools/o.sh $'cat <<< word\n# A comment after it' "A tool in bash"
expect pass   "a shift in arithmetic opens no heredoc" tools/p.sh $'x=$(( a << b ))\n# A comment after it' "A tool in bash"
expect pass   "a string inside a Kotlin template is a string" app/T.kt 'val t = "${ "Die Zeile//wird nicht mehr gezeigt" }"' "A constant in Kotlin"

# A rename is read by its added lines only: a file with an old German comment
# moves through, a new German line in the moved file is refused, and a change
# of type from a link to a file is read as new content.
judge() {
    local want="$1" name="$2"
    if git commit -q -m "$3" >/dev/null 2>"$WORK/err"; then got=pass; else got=refuse; fi
    if [ "$got" = "$want" ]; then echo "ok   $want  $name"; else
        echo "FAIL want $want, got $got: $name"; sed 's/^/     /' "$WORK/err" | head -3; failures=$((failures + 1)); fi
    git reset -q --hard HEAD
}
# The hook finds renames itself, whatever the configuration of the machine.
git config diff.renames false
mkdir -p Sources/alt
printf 'let a = 1\n// Die Zeile wird nicht mehr gezeigt\nlet b = 2\n' > Sources/alt/Old.swift
git add Sources/alt/Old.swift && git commit -q --no-verify -m "A source with an old comment"
git mv Sources/alt/Old.swift Sources/alt/Moved.swift
judge pass "a pure rename of a file with an old German comment" "Move a source"
printf 'let c = 3\n// Die Zeile wird nicht mehr gezeigt\nlet d = 4\n' > Sources/alt/Second.swift
git add Sources/alt/Second.swift && git commit -q --no-verify -m "A second source with an old comment"
git mv Sources/alt/Second.swift Sources/alt/Again.swift
printf '// Die Zeile wird nicht mehr gezeigt, wieder\n' >> Sources/alt/Again.swift && git add Sources/alt/Again.swift
judge refuse "a rename with a new German line" "Move a source and add a line"
git config --unset diff.renames
ln -s Old.swift Sources/alt/Link.swift && git add Sources/alt/Link.swift && git commit -q --no-verify -m "A link to a source"
rm Sources/alt/Link.swift && printf '// Die Zeile wird nicht mehr gezeigt\n' > Sources/alt/Link.swift && git add Sources/alt/Link.swift
judge refuse "a change of type from a link to a file is read" "Replace a link with a source"

# The boundary of a name, as the fence of the sources draws it: inside an
# identifier in camel case on either side, in capitals, beside an underscore.
for form in "app$ROLE_CAPITAL" "${ROLE}Tests" "${ROLE_UPPER}_FIXTURES" "APP_$ROLE_UPPER" \
            "app$ROLE_UPPER" "${ROLE}_x" "x_$ROLE"; do
    expect refuse "message names a role as $form" docs/n.md "$form" "A row reads $form now"
    expect refuse "comment names a role as $form" Sources/N.swift "// $form reads it" "A source reads it"
done
for word in Kontakt Spielplan; do
    expect pass "a quiet word stays quiet: $word" docs/q.md "$word" "A line about $word"
done

# The note of a decision: the hook and the fence of the sources read the
# same samples, so the shapes found are the same in both.
while read -r want text; do
    case "$want" in hit|miss) ;; *) continue ;; esac
    got="$(python3 -I "$HOOKS/rules.py" decision "$text")"
    if [ "$got" = "$want" ]; then
        echo "ok   $want  decision sample: $text"
    else
        echo "FAIL want $want, got $got: decision sample: $text"; failures=$((failures + 1))
    fi
done < "$HOOKS/decision-samples.txt"
# A hook that cannot read the shapes refuses loudly instead of passing all.
MAER_DECISION_FENCE="$WORK/missing.swift" expect refuse "a hook without its shapes refuses" docs/d.md "one" "A plain line"

# The active hooks against these: a copy that is the same, one that differs,
# and none at all, then the real copy as a line of its own.
mkdir -p "$WORK/active-same" "$WORK/active-other"
cp "$HOOKS"/* "$WORK/active-same/" 2>/dev/null
cp "$HOOKS"/* "$WORK/active-other/" 2>/dev/null
echo "# drift" >> "$WORK/active-other/rules.py"
for case in "same:active-same" "differs:active-other" "skipped:active-none"; do
    want="${case%%:*}"
    got="$(bash "$HOOKS/compare-active.sh" "$WORK/${case#*:}" "$HOOKS" 2>/dev/null | head -1 | cut -d: -f1)"
    if [ "$got" = "$want" ]; then
        echo "ok   $want  the comparison of the active hooks"
    else
        echo "FAIL want $want, got $got: the comparison of the active hooks"; failures=$((failures + 1))
    fi
done
echo "line $(bash "$HOOKS/compare-active.sh" "$HOME/Developer/maer-haken/scripts/hooks" "$HOOKS" 2>&1 | head -1)"

# The hooks leave no bytecode beside them: the folder of the hooks holds no
# cache after the commits above.
cache="$(find "$HOOKS" -name __pycache__ 2>/dev/null | head -1)"
if [ -z "$cache" ]; then
    echo "ok   pass  no bytecode beside the hooks"
else
    echo "FAIL want none: bytecode beside the hooks at $cache"; failures=$((failures + 1)); rm -rf "$cache"
fi

# The text gate. A commit that changes a document, the changelog or a readme
# needs the mark of a green run of the text fences (`lauf.sh texte`) for
# exactly its staged tree; a mark of another tree is none, and a change of
# code needs no mark. The run itself has its witnesses in test-lauf.sh.
# gate <refuse|pass> <name> <file> <none|fresh|stale>
gate() {
    local want="$1" name="$2" file="$3" mark="$4"
    mkdir -p "$(dirname "$file")"
    printf '%s\n' "a line for the gate: $name" >> "$file"
    git add "$file"
    case "$mark" in
        fresh) mark_texts ;;
        stale) mark_texts; printf '%s\n' "a line after the mark" >> "$file"; git add "$file" ;;
    esac
    if git commit -q -m "A line for the text gate" >/dev/null 2>"$WORK/err"; then got=pass; else got=refuse; fi
    local said=1
    [ "$want" = refuse ] && ! grep -q "lauf.sh texte" "$WORK/err" && said=0
    if [ "$got" = "$want" ] && [ $said = 1 ]; then
        echo "ok   $want  $name"
    else
        echo "FAIL want $want, got $got (the refusal names lauf.sh texte: $said): $name"; sed 's/^/     /' "$WORK/err" | head -3
        failures=$((failures + 1))
    fi
    git reset -q --hard HEAD
}
gate refuse "a document without a mark of the text fences"    docs/gate.md none
gate pass   "a document with a fresh mark of its staged tree" docs/gate.md fresh
gate refuse "a document whose mark is of another tree"        docs/gate.md stale
gate refuse "the changelog without a mark"                    CHANGELOG.md none
gate refuse "a readme without a mark"                         README.md none
gate pass   "a change of code needs no mark"                  Sources/Gate.swift none
# In a linked worktree the mark is found through the common git directory,
# where lauf.sh texte writes it, not in the worktree's own one.
git worktree add -q --detach "$WORK/linked" HEAD
(
    cd "$WORK/linked" || exit 2
    gate refuse "a document in a linked worktree without a mark"            docs/linked.md none
    gate pass   "a document in a linked worktree with a mark in the common directory" docs/linked.md fresh
    echo "$failures" > "$WORK/linked-failures"
)
failures="$(cat "$WORK/linked-failures")"
# reason: in the work folder of the testbed, which its trap deletes whole.
git worktree remove --force "$WORK/linked"

# The hooks ask rules.py, and only an answer counts: the line that repeats
# the whole question with clean and 0, or with refused and 1. A bare 0 is no
# answer: an empty rules.py ended with 0, and every hook read that as no rule
# broken (measured 22.12.2026). The cases of pre-push are in test-lauf.sh.
NAMES="$HOOKS/../../tools/fences/Tests/FenceTests/TextGate/PublicReadmeFenceTests.swift"
SHAPES="$HOOKS/../../tools/fences/Tests/FenceTests/Repository/CommentReader.swift"
# rules_copy <name>: a copy of the hooks for a case to break.
rules_copy() {
    local dir="$WORK/rules/$1"
    rm -rf "$dir"; mkdir -p "$dir"; cp "$HOOKS"/* "$dir/" 2>/dev/null
    echo "$dir"
}
# ask_hook <dir> <commit-msg|pre-commit> <bad|good> [list of names]: runs the
# hook as git does and leaves its return in RC and its words in SAID.
ask_hook() {
    local dir="$1" hook="$2" args=()
    case "$2/$3" in
        commit-msg/bad)  printf 'The row — four buttons\n' > "$WORK/ask-msg" ;;
        commit-msg/good) printf 'The row has four buttons\n' > "$WORK/ask-msg" ;;
        pre-commit/bad)  printf '// Die Zeile wird nicht mehr gezeigt\n' > Sources/Ask.swift ;;
        pre-commit/good) printf '// The row is shown once\n' > Sources/Ask.swift ;;
    esac
    if [ "$hook" = commit-msg ]; then args=("$WORK/ask-msg"); else git add Sources/Ask.swift; fi
    SAID="$(MAER_ROLE_FENCE="${4:-$NAMES}" MAER_DECISION_FENCE="$SHAPES" sh "$dir/$hook" "${args[@]+"${args[@]}"}" 2>&1)"; RC=$?
    git reset -q --hard HEAD
}
# not_asked <what>: the hook refused and said that it could not ask.
not_asked() {
    [ "$RC" -ne 0 ] && echo "$SAID" | grep -q "could not ask" && return 0
    wrong="$wrong $1(rc=$RC)"
}
# verdict <name>: green when nothing went wrong since wrong was emptied.
verdict() {
    if [ -z "$wrong" ]; then echo "ok   ask   $1"; else
        echo "FAIL ask   $1: taken or said otherwise:$wrong"; failures=$((failures + 1)); fi
}
# answering <dir> <word> <end>: a rules.py that repeats the question.
answering() {
    printf 'import sys\nprint("answer " + " ".join(sys.argv[1:]) + ": %s")\nsys.exit(%s)\n' "$2" "$3" > "$1/rules.py"
}
for hook in commit-msg pre-commit; do
    wrong=""; dir="$(rules_copy empty)"; : > "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked empty
    verdict "$hook: an empty rules.py is a question not asked"

    # Ends with 0 without the answer to this question: other words, no call
    # of main, another file, the other kind, a line more than the answer.
    wrong=""; dir="$(rules_copy words)"; echo 'print("all is well")' > "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked words
    dir="$(rules_copy nomain)"; sed '/^if __name__/,$d' "$HOOKS/rules.py" > "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked nomain
    dir="$(rules_copy other)"; echo 'print("answer msg /another/file: clean")' > "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked other-file
    dir="$(rules_copy kind)"
    if [ $hook = commit-msg ]; then echo 'print("answer staged: clean")'; else echo 'print("answer msg: clean")'; fi > "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked other-kind
    dir="$(rules_copy more)"; answering "$dir" 'clean\nand more' 0
    ask_hook "$dir" $hook bad; not_asked a-line-more
    verdict "$hook: a 0 without the answer to this question is no yes"

    # The answer and the return belong together.
    wrong=""; dir="$(rules_copy ends)"
    for pair in "clean 1" "clean 3" "refused 0" "refused 2"; do
        answering "$dir" ${pair% *} ${pair#* }
        ask_hook "$dir" $hook bad; not_asked "${pair% *}-${pair#* }"
    done
    verdict "$hook: an answer whose return says otherwise is none"

    # Guard: the same made answer with its own return is taken.
    wrong=""; answering "$dir" clean 0; ask_hook "$dir" $hook bad
    [ $RC = 0 ] || wrong="$wrong clean-0(rc=$RC)"
    answering "$dir" refused 1; ask_hook "$dir" $hook bad
    { [ $RC -ne 0 ] && ! echo "$SAID" | grep -q "could not ask"; } || wrong="$wrong refused-1(rc=$RC)"
    verdict "$hook: an answer with its own return is taken"

    # What rules.py needs and cannot read is no breach of a rule: the file
    # itself, the list of names missing or empty, the reader of comments
    # empty or broken for a staged source.
    wrong=""; dir="$(rules_copy missing)"; rm "$dir/rules.py"
    ask_hook "$dir" $hook bad; not_asked no-rules.py
    dir="$(rules_copy names)"
    ask_hook "$dir" $hook bad "$WORK/no-such-list.swift"; not_asked no-names
    echo '    static let roleNames = []' > "$WORK/empty-list.swift"
    ask_hook "$dir" $hook good "$WORK/empty-list.swift"; not_asked empty-names
    if [ $hook = pre-commit ]; then
        dir="$(rules_copy reader)"; : > "$dir/comments.py"
        ask_hook "$dir" $hook bad; not_asked empty-comments.py
        echo 'def (' > "$dir/comments.py"
        ask_hook "$dir" $hook bad; not_asked broken-comments.py
    fi
    verdict "$hook: what rules.py cannot read is a question not asked"

    # The shared question itself missing or empty: a clean change is refused.
    wrong=""; dir="$(rules_copy shared)"; rm -f "$dir/ask-rules.sh"
    ask_hook "$dir" $hook good; [ $RC -ne 0 ] || wrong="$wrong missing(rc=0)"
    : > "$dir/ask-rules.sh"
    ask_hook "$dir" $hook good; [ $RC -ne 0 ] || wrong="$wrong empty(rc=0)"
    verdict "$hook: without ask-rules.sh nothing goes through"

    # Guard: a real breach is said with its rule, a clean one goes through.
    wrong=""; ask_hook "$HOOKS" $hook bad
    { [ $RC -ne 0 ] && echo "$SAID" | grep -qE "carries a dash|not English" && ! echo "$SAID" | grep -q "could not ask"; } \
        || wrong="$wrong breach(rc=$RC)"
    ask_hook "$HOOKS" $hook good; [ $RC = 0 ] || wrong="$wrong clean(rc=$RC)"
    verdict "$hook: a breach is said with its rule, a clean one goes through"
done

# rules.py answers with the whole question on standard output, the reasons
# beside it; a wrong call ends with 2 and answers nothing.
answers() { # <want rc> <want line> <args of rules.py...>
    local want="$1" line="$2" got rc; shift 2
    got="$(python3 -I "$HOOKS/rules.py" "$@" 2>/dev/null)"; rc=$?
    [ "$got" = "$line" ] && [ $rc = "$want" ] || wrong="$wrong [$1: rc=$rc $got]"
}
wrong=""
printf 'The row has four buttons\n' > "$WORK/clean-msg"; printf 'The row — four buttons\n' > "$WORK/bad-msg"
answers 0 "answer msg $WORK/clean-msg: clean" msg "$WORK/clean-msg"
answers 1 "answer msg $WORK/bad-msg: refused" msg "$WORK/bad-msg"
printf '// The row is shown once\n' > Sources/Ask.swift; git add Sources/Ask.swift
answers 0 "answer staged: clean" staged
printf '// Die Zeile wird nicht mehr gezeigt\n' > Sources/Ask.swift; git add Sources/Ask.swift
answers 1 "answer staged: refused" staged
git reset -q --hard HEAD
answers 2 "" msg
answers 2 "" nothing
verdict "rules.py answers with the whole question"

# Only ask-rules.sh starts rules.py. The probes are lines in a copy of each
# hook, one per form of the call.
rules_calls() { grep -nE 'rules\.py|python' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' | cut -d: -f1; }
wrong=""
for file in "$HOOKS"/*; do
    hook="$(basename "$file")"
    case "$hook" in *.*|__pycache__) continue ;; esac
    [ -z "$(rules_calls "$file")" ] || wrong="$wrong $hook:$(rules_calls "$file" | paste -sd ',' -)"
    for form in 'python3 -I "$(dirname "$0")/rules.py" staged || exit 1' 'exec python3 -I "$HOOKS/rules.py" msg "$1"' 'why="$(python3 -I "$rules" msg "$message" 2>&1)"'; do
        { cat "$file"; echo "$form"; } > "$WORK/rules-probe"
        rules_calls "$WORK/rules-probe" | grep -qx "$(wc -l < "$WORK/rules-probe" | tr -d ' ')" || wrong="$wrong $hook:probe-not-seen[$form]"
    done
done
[ "$(rules_calls "$HOOKS/ask-rules.sh" 2>/dev/null | wc -l | tr -d ' ')" = 1 ] || wrong="$wrong ask-rules.sh:no-single-call"
verdict "only ask-rules.sh starts rules.py"

# A git that ends with an error at one call: what it did not say is no
# answer. Before, a failed diff was read as nothing staged, and the hook let
# the change through (measured 22.12.2026). The stand-in lies before git on
# the path, ends with 128 at the call FAKE_GIT_BREAK names and is git
# otherwise. The hook is started here, not by git, which puts its own folder
# first on the path. The cases of pre-push and lauf.sh are in test-lauf.sh.
GIT_REAL="$(command -v git)"; export GIT_REAL
mkdir -p "$WORK/fakegit"
cat > "$WORK/fakegit/git" <<'EOF'
#!/bin/bash
if [ -n "${FAKE_GIT_BREAK:-}" ] && printf '%s\n' "$*" | grep -qE -- "$FAKE_GIT_BREAK"; then
    echo "$*" >> "$FAKE_GIT_LOG"
    echo "fatal: broken by the testbed" >&2
    exit 128
fi
exec "$GIT_REAL" "$@"
EOF
chmod +x "$WORK/fakegit/git"
export FAKE_GIT_LOG="$WORK/fakegit.log"
# staged_with <regex>: pre-commit over what is staged, git broken at that
# call; its return in RC, its words in SAID, the broken calls in HITS.
staged_with() {
    : > "$FAKE_GIT_LOG"
    SAID="$(FAKE_GIT_BREAK="$1" PATH="$WORK/fakegit:$PATH" MAER_ROLE_FENCE="$NAMES" MAER_DECISION_FENCE="$SHAPES" sh "$HOOKS/pre-commit" 2>&1)"; RC=$?
    HITS="$(grep -c . "$FAKE_GIT_LOG")"
}

# rules.py: the diff, the staged file, the author, the top of the tree, the
# mark of a throwaway tree. Whole, the same clean change goes through.
wrong=""
printf '// The row is shown once\n' > Sources/Ask.swift; git add Sources/Ask.swift
staged_with ""; [ $RC = 0 ] || wrong="$wrong whole(rc=$RC)"
for call in 'diff --cached -M' '^show :' '^var ' '^rev-parse --show-toplevel' '(^cat-file -e|^ls-files .*wegwerf)'; do
    staged_with "$call"
    { [ $RC -ne 0 ] && [ "$HITS" -gt 0 ] && echo "$SAID" | grep -q "could not ask"; } || wrong="$wrong [$call: rc=$RC hits=$HITS]"
done
git reset -q --hard HEAD
verdict "pre-commit: a git that fails in rules.py is a question not asked"

# The diff of the text gate: refused, and the reason is git, not the mark.
wrong=""
printf 'a line\n' >> docs/base.md; git add docs/base.md
staged_with ""; { [ $RC -ne 0 ] && echo "$SAID" | grep -q "lauf.sh texte"; } || wrong="$wrong whole(rc=$RC)"
staged_with '^diff --cached --name-only'
{ [ $RC -ne 0 ] && [ "$HITS" -gt 0 ] && echo "$SAID" | grep -q "git diff failed" && ! echo "$SAID" | grep -q "lauf.sh texte"; } \
    || wrong="$wrong broken(rc=$RC hits=$HITS)"
git reset -q --hard HEAD
verdict "pre-commit: a git that fails at the text gate is no change without documents"

# Guard: what git answers with nothing stays an answer: nothing staged, a
# file that moved, a file that goes, a source without a comment.
wrong=""
staged_with ""; [ $RC = 0 ] || wrong="$wrong nothing-staged(rc=$RC)"
printf '// The row is shown once\nstruct Moved {}\n' > Sources/Moved.swift; git add Sources/Moved.swift
git commit -q --no-verify -m "A file to move"
git mv Sources/Moved.swift Sources/There.swift
staged_with ""; [ $RC = 0 ] || wrong="$wrong moved(rc=$RC)"
git reset -q --hard HEAD
git rm -q Sources/Moved.swift
staged_with ""; [ $RC = 0 ] || wrong="$wrong gone(rc=$RC)"
git reset -q --hard HEAD
printf 'struct Plain {}\n' > Sources/Plain.swift; git add Sources/Plain.swift
staged_with ""; [ $RC = 0 ] || wrong="$wrong no-comment(rc=$RC)"
git reset -q --hard HEAD
verdict "pre-commit: nothing staged, a moved, a gone and an uncommented file go through"

# pre-push beside a lauf.sh that only answers: main and a tag ask for the
# note of the documents after that of the full run, with the reason in the
# refusal, dev never asks for it, and other words are no answer. What the note
# has to say is judged by lauf.sh, in test-lauf.sh.
wrong=""; asked="$WORK/push"; mkdir -p "$asked/hooks"; cp "$HOOKS"/* "$asked/hooks/"
cat > "$asked/lauf.sh" <<'EOF'
echo "$*" >> "$ASKED_LOG"
case "$*" in
    vor-dem-skript*) echo "antwort $*: nein, neuer"; exit 1;;
    *" dokumente") [ "$DOCUMENTS" = ja ] && { echo "antwort $*: ja"; exit 0; }
        [ "$DOCUMENTS" = nein ] && { echo "antwort $*: nein, docs/base.md fehlt"; exit 1; }
        exit 0;;
    *) echo "antwort $*: ja";;
esac
EOF
export ASKED_LOG="$WORK/asked.log"
head_sha="$(git rev-parse HEAD)"; git tag v1.0
push_with() { # <answer> <remote ref> <words|pass>
    : > "$ASKED_LOG"
    SAID="$(echo "$head_sha $head_sha $2 0000000000000000000000000000000000000000" \
        | DOCUMENTS="$1" LAUF_PUSH=1 LAUF_RELEASE=v1.0 MAER_ROLE_FENCE="$NAMES" MAER_DECISION_FENCE="$SHAPES" bash "$asked/hooks/pre-push" origin x 2>&1)"; RC=$?
    if [ "$3" = pass ]; then [ $RC = 0 ]; else [ $RC -ne 0 ] && echo "$SAID" | grep -q -- "$3"; fi || wrong="$wrong [$1 $2: rc=$RC $SAID]"
}
for ref in refs/heads/main refs/tags/v1.0; do
    push_with ja $ref pass
    grep -qx "vermerk $head_sha dokumente" "$ASKED_LOG" || wrong="$wrong [$ref did not ask]"
    push_with nein $ref "verlangt den Vermerk der Dokumente.*docs/base.md fehlt"
    push_with stumm $ref "konnte nicht fragen"
done
# A corrected red full run is enough for all three, so the hook asks for both kinds.
for ref in refs/heads/main refs/tags/v1.0 refs/heads/dev; do
    push_with ja $ref pass
    grep -qx "vermerk $head_sha abschluss korrektur 27,18.6" "$ASKED_LOG" || wrong="$wrong [$ref asked: $(cat "$ASKED_LOG" | tr '\n' ';')]"
done
push_with nein refs/heads/dev pass
grep -q dokumente "$ASKED_LOG" && wrong="$wrong [dev asked]"
git tag -d v1.0 >/dev/null
verdict "pre-push: main and a tag ask for the note of the documents, dev does not"

# The time a commit takes with both hooks: under two seconds.
printf 'speed\n' > docs/h.md && git add docs/h.md && mark_texts
start=$(python3 -c 'import time; print(time.time())')
git commit -q -m "A line to time the hooks" 2>/dev/null
end=$(python3 -c 'import time; print(time.time())')
seconds=$(python3 -c "print(round($end - $start, 2))")
if python3 -c "import sys; sys.exit(0 if $end - $start < 2 else 1)"; then
    echo "ok   time  $seconds s for one commit"
else
    echo "FAIL time  $seconds s for one commit"; failures=$((failures + 1))
fi

echo "failures: $failures"
[ "$failures" -eq 0 ]
