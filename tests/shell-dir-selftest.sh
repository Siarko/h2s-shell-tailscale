#!/usr/bin/env bash
# Checks which shell checkout the runners (tests/run.sh, tests/lock-bed/run.sh) accept: none
# without H2S_SHELL_DIR, never the one Quickshell runs by default, and any other checkout. The
# runners are run for real against made-up checkouts whose tests/run-modules.sh and
# tests/lock/run.sh only record that they were started; HOME and XDG_CONFIG_HOME point into a
# scratch directory, so the real ~/.config is never read and no suite runs.
#
#   tests/shell-dir-selftest.sh    prints PASS / FAIL lines; exit 0 when all passed, 1 otherwise
set -uo pipefail

REPOSITORY=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/ts-shell-dir.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
passed=0
failed=0
pass() { passed=$((passed + 1)); echo "  PASS: $1"; }
fail() { failed=$((failed + 1)); echo "  FAIL: $1"; }

# fake_checkout <dir>: a tree the runners take for an h2s-shell checkout; its runners write
# <dir>/started and exit 0
fake_checkout() {
    mkdir -p "$1/tests/lock"
    : > "$1/tests/TestCase.qml"
    printf '#!/usr/bin/env bash\n# --suite\ntouch "%s/started"\n' "$1" > "$1/tests/run-modules.sh"
    printf '#!/usr/bin/env bash\n# LOCKTEST_EXTRA_TESTS\ntouch "%s/started"\n' "$1" > "$1/tests/lock/run.sh"
    chmod +x "$1/tests/run-modules.sh" "$1/tests/lock/run.sh"
}
fake_checkout "$work/live"
fake_checkout "$work/other"
mkdir -p "$work/home/.config/quickshell" "$work/xdg/quickshell"
ln -s "$work/live" "$work/home/.config/quickshell/default"
ln -s "$work/live" "$work/link-to-live"

# attempt <runner> <H2S_SHELL_DIR or "-" for unset> [VAR=value…]: runs it in a clean
# environment; status in $status, standard error in $work/err
attempt() {
    local runner=$1 dir=$2
    shift 2
    rm -f "$work/live/started" "$work/other/started"
    local environment=(HOME="$work/home" PATH="$PATH")
    [ "$dir" = - ] || environment+=(H2S_SHELL_DIR="$dir")
    env -i "${environment[@]}" "$@" "$REPOSITORY/$runner" > /dev/null 2> "$work/err"
    status=$?
}
nothing_started() { [ ! -e "$work/live/started" ] && [ ! -e "$work/other/started" ]; }

for runner in tests/run.sh tests/lock-bed/run.sh; do
    echo "=== $runner ==="
    attempt "$runner" -
    if [ "$status" = 2 ] && grep -q 'H2S_SHELL_DIR is not set' "$work/err" && nothing_started; then
        pass "unset H2S_SHELL_DIR: status 2, the variable named, nothing run"
    else fail "unset H2S_SHELL_DIR (status $status: $(head -c 300 "$work/err"))"; fi

    attempt "$runner" ""
    if [ "$status" = 2 ] && grep -q 'H2S_SHELL_DIR is not set' "$work/err" && nothing_started; then
        pass "empty H2S_SHELL_DIR: status 2, nothing run"
    else fail "empty H2S_SHELL_DIR (status $status)"; fi

    attempt "$runner" "$work/missing"
    if [ "$status" = 2 ] && grep -q 'is not a directory' "$work/err" && nothing_started; then
        pass "a missing directory: status 2, nothing run"
    else fail "a missing directory (status $status)"; fi

    attempt "$runner" "$work/live"
    if [ "$status" = 2 ] && grep -q 'the checkout Quickshell runs by default' "$work/err" && nothing_started; then
        pass "the live checkout: refused, nothing run"
    else fail "the live checkout (status $status: $(head -c 300 "$work/err"))"; fi

    attempt "$runner" "$work/link-to-live"
    if [ "$status" = 2 ] && grep -q 'the checkout Quickshell runs by default' "$work/err" && nothing_started; then
        pass "the live checkout through a symbolic link: refused"
    else fail "the live checkout through a symbolic link (status $status)"; fi

    attempt "$runner" "$work/home/.config/quickshell/default"
    if [ "$status" = 2 ] && nothing_started; then
        pass "the default config path itself: refused"
    else fail "the default config path itself (status $status)"; fi

    ln -s "$work/live" "$work/xdg/quickshell/default"
    attempt "$runner" "$work/live" XDG_CONFIG_HOME="$work/xdg"
    rm "$work/xdg/quickshell/default"
    if [ "$status" = 2 ] && grep -q 'the checkout Quickshell runs by default' "$work/err" && nothing_started; then
        pass "the live checkout under XDG_CONFIG_HOME: refused"
    else fail "the live checkout under XDG_CONFIG_HOME (status $status)"; fi

    attempt "$runner" "$work/other"
    if [ "$status" = 0 ] && [ -e "$work/other/started" ]; then
        pass "another checkout: its runner started"
    else fail "another checkout (status $status: $(head -c 300 "$work/err"))"; fi

    rm "$work/home/.config/quickshell/default"
    attempt "$runner" "$work/live"
    ln -s "$work/live" "$work/home/.config/quickshell/default"
    if [ "$status" = 0 ] && [ -e "$work/live/started" ]; then
        pass "no default config: any checkout accepted"
    else fail "no default config (status $status)"; fi
done

echo "shell-dir-selftest: $passed passed, $failed failed"
[ "$failed" = 0 ] && [ "$passed" -gt 0 ]
