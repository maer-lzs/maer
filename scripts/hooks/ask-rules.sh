# ask-rules.sh: the one place that asks rules.py, read by the three hooks
# beside it (plain sh, two of them run in it).
# ask_rules <msg file|staged>: 0 clean, 1 a rule is broken, 2 not asked.
# Only an answer counts: the line that repeats the whole question with clean
# and 0, or with refused and 1. Anything else (an empty, missing or broken
# rules.py, other words, the answer to another question, another return) was
# no answer, and not knowing is no green: said so, and the hook refuses. The
# reasons of rules.py go to standard error as they come.
ask_rules() {
    rules_said="$(python3 -I "$(dirname "$0")/rules.py" "$@" </dev/null)"
    rules_rc=$?
    [ "$rules_rc" = 0 ] && [ "$rules_said" = "answer $*: clean" ] && return 0
    [ "$rules_rc" = 1 ] && [ "$rules_said" = "answer $*: refused" ] && return 1
    echo "could not ask ($*): the rules ended with $rules_rc without an answer to this question" >&2
    return 2
}
