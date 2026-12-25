#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q src && cd src
echo a > a; git add a
git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,mod
git commit -qm one
cd ..
"$GITD" clone src dst
cd dst
eq "$("$GITD" status -s)" ""
echo b >> a
"$GITD" commit -q -a -m two
eq "$(git ls-tree HEAD mod | cut -c1-6)" 160000
