#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q r && cd r
echo a > a; echo b > b; echo c > c; git add .; git commit -qm one
echo more >> a; rm b; echo d > d; echo e > e; git add d
printf '*.log\n!keep.log\n' > .gitignore; touch x.log keep.log
eq "$("$GITD" status -s | sort)" "$(git status --porcelain | sort)"
