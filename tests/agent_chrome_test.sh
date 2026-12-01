#!/usr/bin/env bash
# Tests for claude/agent-chrome — launcher for the newest Chrome for Testing
# in Playwright's cache.
#
# Pure bash, no framework. Each case builds a fresh temp root of stub browsers.
# Run: tests/agent_chrome_test.sh (exits non-zero on any failure)
set -u

DIR="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCHER="$DIR/claude/agent-chrome"

pass=0
fail=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# check NAME EXPECTED GOT — records a pass or prints a failure.
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n  expected: %q\n  got:      %q\n' "$1" "$2" "$3"
    fi
}

# new_root — fresh empty root, echoed.
new_root() {
    mktemp -d "$TMP/root.XXXXXX"
}

# make_rev ROOT N [MODE] — stub chrome that reports its revision and arguments.
make_rev() {
    local dir="$1/chromium-$2/chrome-linux64"
    mkdir -p "$dir"
    cat >"$dir/chrome" <<STUB
#!/usr/bin/env bash
echo "rev=$2"
for a in "\$@"; do printf '%q\n' "\$a"; done
[ -n "\${STUB_PID_FILE:-}" ] && echo \$\$ >"\$STUB_PID_FILE"
exit 0
STUB
    chmod "${3:-755}" "$dir/chrome"
}

first_line() {
    PLAYWRIGHT_BROWSERS_PATH="$1" "$LAUNCHER" 2>/dev/null | head -n 1
}

root=$(new_root); make_rev "$root" 999; make_rev "$root" 1223; make_rev "$root" 1234
check "highest revision wins, numerically" "rev=1234" "$(first_line "$root")"

root=$(new_root); make_rev "$root" 1234; mkdir -p "$root/chromium-1300/chrome-linux64"
check "partial install skipped" "rev=1234" "$(first_line "$root")"

root=$(new_root); make_rev "$root" 1234; make_rev "$root" 1400 644
check "non-executable skipped" "rev=1234" "$(first_line "$root")"

root=$(new_root); make_rev "$root" 1234
mkdir -p "$root/chromium_headless_shell-9999/chrome-linux64"
printf '#!/bin/sh\necho rev=9999\n' >"$root/chromium_headless_shell-9999/chrome-linux64/chrome"
chmod 755 "$root/chromium_headless_shell-9999/chrome-linux64/chrome"
check "headless shell ignored" "rev=1234" "$(first_line "$root")"

root=$(new_root); make_rev "$root" 1234
got="$(PLAYWRIGHT_BROWSERS_PATH="$root" "$LAUNCHER" --x=1 'a b' '' 2>/dev/null)"
check "args pass through intact" $'rev=1234\n--x=1\na\\ b\n\'\'' "$got"

root=$(new_root)
out="$(PLAYWRIGHT_BROWSERS_PATH="$root" "$LAUNCHER" 2>"$TMP/err")"; status=$?
check "no browser fails clearly: exit" "1" "$status"
check "no browser fails clearly: stdout" "" "$out"
check "no browser fails clearly: stderr" \
    "agent-chrome: no Chrome for Testing under $root; run: npx playwright install chromium" \
    "$(cat "$TMP/err")"

root=$(new_root); make_rev "$root" 1234
PLAYWRIGHT_BROWSERS_PATH="$root" STUB_PID_FILE="$TMP/pid" "$LAUNCHER" >/dev/null 2>&1 &
bgpid=$!
wait "$bgpid"
check "exec keeps pid" "$bgpid" "$(cat "$TMP/pid" 2>/dev/null)"

home=$(new_root); make_rev "$home/.cache/ms-playwright" 5
got="$(env -u PLAYWRIGHT_BROWSERS_PATH HOME="$home" "$LAUNCHER" 2>/dev/null | head -n 1)"
check "default root" "rev=5" "$got"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
