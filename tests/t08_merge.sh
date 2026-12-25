#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q r && cd r
printf 'a\nb\nc\n' > f; "$GITD" add f; "$GITD" commit -q -m base
"$GITD" switch -c side; printf 'a\nb\nC\n' > f; "$GITD" commit -q -a -m side
"$GITD" switch main; printf 'A\nb\nc\n' > f; "$GITD" commit -q -a -m main
"$GITD" merge side
eq "$(tr -d '\n' < f)" AbC
git fsck --strict
"$GITD" switch -c other; echo other > f; "$GITD" commit -q -a -m other
"$GITD" switch main; echo mine > f; "$GITD" commit -q -a -m mine
if "$GITD" merge other; then fail "expected a conflict"; fi
eq "$(git status --porcelain)" "UU f"
"$GITD" merge --abort
eq "$(cat f)" mine
