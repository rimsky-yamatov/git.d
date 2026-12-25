# Shared setup for integration tests.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
GITD="${GITD:-$ROOT/gitd}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=t@example.com
unset GIT_CONFIG_GLOBAL GITD_TOKEN || true
mkdir -p "$HOME"
git config --global init.defaultBranch main
cd "$TMP"

fail() { echo "FAIL: $*" >&2; exit 1; }
eq() { [ "$1" = "$2" ] || fail "expected '$2', got '$1'"; }
