#!/bin/bash
# compare-active.sh <active hooks> <hooks of the repository>: whether the
# hooks git runs (core.hooksPath, ~/Developer/maer-haken) are the hooks of
# this tree. Prints one line: "same", "differs: <files>" or "skipped: <why>"
# where the active folder is not on this machine (the mini, the box).
set -u
active="$1"
repo="$2"
if [ ! -d "$active" ]; then
    echo "skipped: no active hooks at $active"
    exit 0
fi
differ=()
for file in "$repo"/*; do
    name="$(basename "$file")"
    [ "$name" = "__pycache__" ] && continue
    cmp -s "$file" "$active/$name" || differ+=("$name")
done
for file in "$active"/*; do
    name="$(basename "$file")"
    [ "$name" = "__pycache__" ] && continue
    [ -e "$repo/$name" ] || differ+=("$name")
done
if [ ${#differ[@]} -eq 0 ]; then
    echo "same"
else
    echo "differs: ${differ[*]}"
fi
