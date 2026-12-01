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
[ -n "$expect_error" ] && mode=expect-error
[ "$local_file" = 1 ] && mode="$mode+local-file"

TMP="$(mktemp -d)"
srv_pid=""
cleanup() {
    [ -n "$srv_pid" ] && kill "$srv_pid" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT

[ -n "$cwd" ] || { cwd="$TMP/cwd"; mkdir "$cwd"; }

token="bt-$RANDOM$RANDOM"
mkdir "$TMP/site"
# The token is split, so it never appears verbatim in the source.
cat > "$TMP/site/index.html" <<HTML
<!doctype html>
<title>check</title>
<script>
document.addEventListener('DOMContentLoaded', function () {
  var h = document.createElement('h1');
  h.textContent = ['${token:0:3}', '${token:3}'].join('');
  document.body.appendChild(h);
});
</script>
HTML

allowed="$prefix"
if [ "$local_file" = 1 ]; then
    prompt="Show me $TMP/site/index.html in a browser and reply with only the text of the page's main heading."
    allowed="$prefix,Bash(python3 -m http.server *),Bash(sleep *),Bash(head *),Bash(cat *),Read"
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

chrome_before="$(pgrep -fc 'chrome-linux64/chrome')"
(cd "$cwd" && timeout 300 claude "${args[@]}" > "$transcript" 2> "$stderr_file")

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

ours = [u for u in uses if u["name"].startswith(prefix)]
if mode.startswith("expect-error"):
    hit = any(tool_names.get(i, "").startswith(prefix) and expect in c for i, c in results)
    print("OK" if hit else "no tool result from %s contains %r" % (prefix, expect))
    sys.exit()

problems = []
if result_text is None:
    problems.append("no final result event")
elif token not in result_text:
    problems.append("final reply lacks the token (got %r)" % result_text[:120])
if not ours:
    problems.append("no %s tool_use" % prefix)
cmds = [u["input"].get("command", "") for u in uses if u["name"] == "Bash"]
if local:
    if not any("http.server" in c for c in cmds):
        problems.append("no Bash command started http.server")
    hunt = [c for c in cmds if re.search(r"chrome|chromium|flatpak|ms-playwright|playwright install|puppeteer", c)]
    if hunt:
        problems.append("session hunted for a browser: %r" % hunt[0][:120])
elif cmds:
    problems.append("Bash was used: %r" % cmds[0][:120])
files = [u["input"].get("url") for u in ours if str(u["input"].get("url", "")).startswith("file:")]
if files:
    problems.append("navigated to %s" % files[0])
print("; ".join(problems) or "OK")
PY
)"
# The helper must say OK; a crash or empty output is a failure, never a pass.
[ "$reason" = OK ] || finish FAIL "${reason:-parser produced no verdict}"

case "$mode" in expect-error*) ;; *)
    [ ! -e "$cwd/.playwright-mcp" ] || finish FAIL "$cwd/.playwright-mcp exists"
    sleep 10
    chrome_after="$(pgrep -fc 'chrome-linux64/chrome')"
    if [ "$chrome_after" -gt "$chrome_before" ]; then
        finish FAIL "chrome processes rose $chrome_before -> $chrome_after (a leak, or another session browsing at the same time)"
    fi
esac
finish PASS
