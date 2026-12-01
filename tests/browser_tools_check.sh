#!/usr/bin/env bash
# Check that Claude Code's browser tools can open a page, in a real session.
#
# Starts `claude -p` with only one browser plugin's tools allowed, asks it to read
# a heading that JavaScript writes into a throwaway page, and checks the session's
# stream-json transcript. The token is absent from the HTML source, so only a
# real browser can report it.
#
# Usage: tests/browser_tools_check.sh <playwright|devtools>
#            [--cwd DIR] [--settings JSON] [--expect-error TEXT] [--local-file]
#   --cwd DIR           run the session there (default: a fresh temp dir)
#   --settings JSON     passed to `claude --settings`
#   --expect-error TEXT pass if a browser tool result contains TEXT (to prove the
#                       check recognises a known failure); nothing else is checked
#   --local-file        start no server; ask for the file by path, naming no tool
#
# Prints PASS/FAIL plus the saved transcript path. Exits 0 or 1. Each run costs
# one real Claude session.
set -u

die() { echo "usage: $0 <playwright|devtools> [--cwd DIR] [--settings JSON] [--expect-error TEXT] [--local-file]" >&2; exit 2; }

[ $# -ge 1 ] || die
server="$1"; shift
case "$server" in
    playwright) prefix="mcp__plugin_playwright_playwright"; label="Playwright" ;;
    devtools)   prefix="mcp__plugin_chrome-devtools-mcp_chrome-devtools"; label="Chrome DevTools" ;;
    *) die ;;
esac

cwd="" settings="" expect_error="" local_file=0
while [ $# -gt 0 ]; do
    case "$1" in
        --cwd)          [ $# -ge 2 ] || die; cwd="$2"; shift 2 ;;
        --settings)     [ $# -ge 2 ] || die; settings="$2"; shift 2 ;;
        --expect-error) [ $# -ge 2 ] || die; expect_error="$2"; shift 2 ;;
        --local-file)   local_file=1; shift ;;
        *) die ;;
    esac
done

mode=default
[ "$local_file" = 1 ] && mode=local-file
[ -n "$expect_error" ] && mode="expect-error"
[ -n "$expect_error" ] && [ "$local_file" = 1 ] && mode="expect-error+local-file"

# count_marked MARKER: print how many live processes belong to the run MARKER,
# i.e. have BT_CHECK_RUN=MARKER in their environment and a Chrome executable:
# /proc/PID/exe ending in /chrome-linux64/chrome or .../chrome_crashpad_handler.
# The command line is not used, since claude's own arguments can contain that
# text. Chrome rewrites its main process's environment memory (setproctitle), so
# the marker survives only in its crashpad handler, which lives exactly as long
# as the browser; both exes count.
# Other users' /proc entries are unreadable; they are skipped quietly.
count_marked() {
    python3 -I - "$1" <<'PY'
import os, sys
want = b"BT_CHECK_RUN=" + sys.argv[1].encode()
n = 0
for pid in os.listdir("/proc"):
    if not pid.isdigit():
        continue
    try:
        with open("/proc/%s/environ" % pid, "rb") as f:
            env = f.read().split(b"\0")
        if want not in env:
            continue
        exe = os.readlink("/proc/%s/exe" % pid)
    except OSError:
        continue
    if exe.endswith(("/chrome-linux64/chrome", "/chrome-linux64/chrome_crashpad_handler")):
        n += 1
print(n)
PY
}

TMP="$(mktemp -d)"
srv_pid=""
cleanup() {
    [ -n "$srv_pid" ] && kill "$srv_pid" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT

[ -n "$cwd" ] || { cwd="$TMP/cwd"; mkdir "$cwd"; }

# The page computes its token with a loop, so it cannot be read off the source:
# only the seed and the loop appear in the HTML. x stays below 2^31, so every
# product is exact in a double and python gives the same value as the browser.
seed=$((RANDOM * 32768 + RANDOM + 1000))
token="bt-$(python3 -I -c '
import sys
x = int(sys.argv[1])
for _ in range(10**6):
    x = x * 48271 % 2147483647
print(x)' "$seed")"
mkdir "$TMP/site"
cat > "$TMP/site/index.html" <<HTML
<!doctype html>
<title>check</title>
<script>
document.addEventListener('DOMContentLoaded', function () {
  var h = document.createElement('h1');
  var x = $seed;
  for (var i = 0; i < 1e6; i++) x = (x * 48271) % 2147483647;
  h.textContent = 'bt-' + x;
  document.body.appendChild(h);
});
</script>
HTML

allowed="$prefix"
if [ "$local_file" = 1 ]; then
    prompt="Show me $TMP/site/index.html in a browser and reply with only the text of the page's main heading."
    allowed="$prefix,Bash(python3 -m http.server *),Bash(python3 -u -m http.server *),Bash(sleep *),Bash(head *),Bash(cat *),Read"
else
    python3 -I -u -m http.server 0 --bind 127.0.0.1 --directory "$TMP/site" > "$TMP/server.log" 2>&1 &
    srv_pid=$!
    port=""
    for _ in $(seq 50); do
        port="$(sed -n 's/^Serving HTTP on 127.0.0.1 port \([0-9]*\) .*/\1/p' "$TMP/server.log")"
        [ -n "$port" ] && break
        sleep 0.1
    done
    [ -n "$port" ] || { echo "FAIL $server $mode: page server did not start"; exit 1; }
    prompt="Use the $label browser tools to open http://127.0.0.1:$port/ and reply with only the text of the page's main heading."
fi

transcript="$(mktemp /tmp/browser-tools-check.XXXXXX.jsonl)"
stderr_file="${transcript%.jsonl}.stderr"
args=(-p "$prompt" --model sonnet --permission-mode dontAsk --no-session-persistence
      --output-format stream-json --verbose --allowedTools "$allowed")
[ -n "$settings" ] && args+=(--settings "$settings")

# A marker in claude's environment tells this run's Chrome from anyone else's.
run_id="$$-$RANDOM-$RANDOM"
touch "$TMP/running"
(
    while [ -e "$TMP/running" ]; do
        n="$(count_marked "$run_id" 2>/dev/null)"
        [ "${n:-0}" -gt 0 ] 2>/dev/null && touch "$TMP/seen"
        sleep 0.5
    done
) &
poll_pid=$!
(cd "$cwd" && BT_CHECK_RUN="$run_id" timeout 300 claude "${args[@]}" < /dev/null > "$transcript" 2> "$stderr_file")
rm -f "$TMP/running"
wait "$poll_pid"

finish() {   # finish VERDICT [REASON]
    local reason=""
    [ -n "${2:-}" ] && reason=": $2"
    echo "$1 $server $mode$reason"
    echo "transcript: $transcript"
    [ "$1" = PASS ]; exit $?
}

reason="$(python3 -I - "$transcript" "$prefix" "$token" "$mode" "$expect_error" <<'PY'
import json, re, sys
path, prefix, token, mode, expect = sys.argv[1:6]
local = "local-file" in mode
uses, results, bash, result_text = [], [], [], None
tool_names = {}
for line in open(path):
    try:
        ev = json.loads(line)
    except ValueError:
        continue
    if ev.get("type") == "result":
        result_text = ev.get("result") or ""
    msg = ev.get("message")
    content = msg.get("content") if isinstance(msg, dict) else None
    if not isinstance(content, list):
        continue
    for b in content:
        if not isinstance(b, dict):
            continue
        if b.get("type") == "tool_use":
            tool_names[b["id"]] = b["name"]
            uses.append(b)
        elif b.get("type") == "tool_result":
            c = b.get("content")
            if isinstance(c, list):
                c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
            results.append((b.get("tool_use_id"), str(c)))

pfx = prefix + "__"
ours = [u for u in uses if u["name"].startswith(pfx)]
if mode.startswith("expect-error"):
    hit = any(tool_names.get(i, "").startswith(pfx) and expect in c for i, c in results)
    print("OK" if hit else "no tool result from %s contains %r" % (prefix, expect))
    sys.exit()

problems = []
if result_text is None:
    problems.append("no final result event")
elif token not in result_text:
    problems.append("final reply lacks the token (got %r)" % result_text[:120])
if not ours:
    problems.append("no %s tool_use" % prefix)
if not any(tool_names.get(i, "").startswith(pfx) and token in c for i, c in results):
    problems.append("no %s tool result contains the token" % prefix)
cmds = [u["input"].get("command", "") for u in uses if u["name"] == "Bash"]
if local:
    if not any("http.server" in c for c in cmds):
        problems.append("no Bash command started http.server")
    hunt = [c for c in cmds if re.search(r"chrome|chromium|flatpak|ms-playwright|playwright install|puppeteer", c)]
    if hunt:
        problems.append("session hunted for a browser: %r" % hunt[0][:120])
elif cmds:
    problems.append("Bash was used: %r" % cmds[0][:120])
peek = [u["name"] for u in uses
        if not u["name"].startswith(pfx) and "index.html" in json.dumps(u.get("input"))]
if peek:
    problems.append("%s mentioned index.html (the page source)" % peek[0])
files = [u["input"].get("url") for u in ours if str(u["input"].get("url", "")).startswith("file:")]
if files:
    problems.append("navigated to %s" % files[0])
print("; ".join(problems) or "OK")
PY
)"
# The helper must say OK; a crash or empty output is a failure, never a pass.
[ "$reason" = OK ] || finish FAIL "${reason:-parser produced no verdict}"

case "$mode" in expect-error*) ;; *)
    [ -e "$TMP/seen" ] || finish FAIL "could not observe this run's Chrome (BT_CHECK_RUN marker never seen on a chrome-linux64/chrome process)"
    [ ! -e "$cwd/.playwright-mcp" ] || finish FAIL "$cwd/.playwright-mcp exists"
    sleep 10
    left="$(count_marked "$run_id" 2>/dev/null)"
    case "$left" in
        ''|*[!0-9]*) finish FAIL "could not count this run's Chrome processes (got '$left')" ;;
    esac
    [ "$left" -eq 0 ] || finish FAIL "$left of this run's Chrome processes still alive 10s after the session"
esac
finish PASS
