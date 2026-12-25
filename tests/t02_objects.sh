#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q r && cd r
echo hello > a
eq "$("$GITD" hash-object -w a)" "$(git hash-object a)"
eq "$(git cat-file -p "$(git hash-object a)")" hello
eq "$("$GITD" cat-file -t "$(git hash-object a)")" blob
