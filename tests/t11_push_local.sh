#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q --bare remote.git
"$GITD" init -q r && cd r
echo 1 > a; "$GITD" add a; "$GITD" commit -q -m one
"$GITD" remote add origin ../remote.git
"$GITD" push -u origin main
eq "$(git -C ../remote.git rev-parse main)" "$(git rev-parse HEAD)"
"$GITD" commit -q --amend -m rewritten
if "$GITD" push; then fail "non fast-forward push must be rejected"; fi
"$GITD" push -f
"$GITD" push origin main:topic
"$GITD" push -d origin topic
git -C ../remote.git fsck
eq "$(git -C ../remote.git branch --format='%(refname:short)')" main
