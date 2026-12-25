#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q r && cd r
echo 1 > a; "$GITD" add a; "$GITD" commit -q -m one
echo 2 > a; "$GITD" add a; "$GITD" restore --staged a
eq "$(git status --porcelain)" " M a"
"$GITD" restore a
eq "$(cat a)" 1
"$GITD" mv a b; "$GITD" commit -q -m two
"$GITD" reset --hard HEAD~1
eq "$(ls)" a
"$GITD" rm a
eq "$(git status --porcelain)" "D  a"
