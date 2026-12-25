#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q r && cd r
seq 1 500 > big; git add big; git commit -qm one
echo tail >> big; git commit -qam two
eq "$("$GITD" rev-parse HEAD~1)" "$(git rev-parse HEAD~1)"
eq "$("$GITD" rev-list HEAD)" "$(git rev-list HEAD)"
git gc -q
eq "$("$GITD" cat-file -p "$(git rev-parse HEAD:big)" | wc -l | tr -d ' ')" 501
eq "$("$GITD" rev-list --count HEAD)" 2
eq "$("$GITD" status -s)" ""
