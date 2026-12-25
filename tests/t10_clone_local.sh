#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q src && cd src
seq 1 200 > f; git add f; git commit -qm one; git tag v1; git gc -q
cd ..
"$GITD" clone src dst
git -C dst fsck
eq "$(git -C dst rev-parse HEAD)" "$(git -C src rev-parse HEAD)"
eq "$(git -C dst status --porcelain)" ""
echo more >> src/f; git -C src commit -qam two
(cd dst && "$GITD" pull)
eq "$(git -C dst rev-parse HEAD)" "$(git -C src rev-parse HEAD)"
