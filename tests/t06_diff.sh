#!/bin/sh
. "$(dirname "$0")/lib.sh"
git init -q r && cd r
seq 1 30 > f; printf 'no newline' > g; git add .; git commit -qm one
sed -i.bak 's/^3$/three/; s/^25$/twentyfive/' f; rm f.bak; printf 'changed' > g
"$GITD" diff > ../p
git checkout -q -- .
git apply ../p
eq "$(sed -n 3p f) $(sed -n 25p f) $(cat g)" "three twentyfive changed"
