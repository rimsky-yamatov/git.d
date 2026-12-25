#!/bin/sh
. "$(dirname "$0")/lib.sh"
mkdir srv
git init -q --bare srv/repo.git
git -C srv/repo.git config http.receivepack true
python3 "$ROOT/tests/http_server.py" srv > port &
SERVER=$!
trap 'kill $SERVER 2>/dev/null; rm -rf "$TMP"' EXIT
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s port ] && break; sleep 0.3; done
URL="http://127.0.0.1:$(cat port)/repo.git"
"$GITD" clone "$URL" a
cd a
seq 1 100 > f; "$GITD" add f; "$GITD" commit -q -m one
"$GITD" push origin main
cd ..
"$GITD" clone "$URL" b
eq "$(git -C b rev-parse HEAD)" "$(git -C a rev-parse HEAD)"
echo next >> b/f
(cd b && "$GITD" commit -q -a -m two && "$GITD" push)
(cd a && "$GITD" pull)
eq "$(cat a/f | wc -l | tr -d ' ')" 101
git -C srv/repo.git fsck
