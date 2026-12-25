#!/bin/sh
# Runs every tests/t*.sh and reports failures.
cd "$(dirname "$0")"
status=0
for t in t*.sh; do
    if sh "$t" >"/tmp/gitd-$t.log" 2>&1; then
        echo "ok   $t"
    else
        echo "FAIL $t"
        cat "/tmp/gitd-$t.log"
        status=1
    fi
done
exit $status
