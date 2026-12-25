#!/bin/sh
. "$(dirname "$0")/lib.sh"
"$GITD" init -q r && cd r
mkdir -p d/e
echo 1 > a; echo 2 > d/e/b; echo x > d.c; printf '#!/bin/sh\n' > run; chmod +x run
ln -s a link
"$GITD" add .
"$GITD" commit -q -m first
git fsck --strict
eq "$(git status --porcelain)" ""
eq "$("$GITD" write-tree)" "$(git write-tree)"
eq "$(git log --format=%s)" first
