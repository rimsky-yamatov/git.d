#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q repo
git -C repo fsck
eq "$(git -C repo symbolic-ref HEAD)" refs/heads/main
