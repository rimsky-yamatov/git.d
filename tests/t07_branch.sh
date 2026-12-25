#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q r && cd r
echo 1 > a; "$GITD" add a; "$GITD" commit -q -m one
"$GITD" switch -c topic
mkdir sub; echo 2 > sub/b; "$GITD" add sub; "$GITD" commit -q -m two
"$GITD" tag -a -m release v1
"$GITD" switch main
[ ! -e sub ] || fail "sub should be gone"
"$GITD" checkout topic
eq "$(cat sub/b)" 2
eq "$(git describe)" v1
git fsck --strict
