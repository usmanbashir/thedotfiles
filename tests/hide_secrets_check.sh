#!/usr/bin/env bash
# Checks that hide-secrets works in a real session: Claude reads a file with a
# made-up private key in four ways, and the key must be in none of what the
# session saved. Runs `claude -p`, so each run is billed.
# Run: tests/hide_secrets_check.sh [plugin folder]
# With no folder it tests what every session loads (~/.claude/skills).
set -u

dir="$(mktemp -d "${TMPDIR:-/var/tmp}/hide-secrets-XXXXXX")" || exit 1
trap 'rm -rf "$dir"' EXIT
cd "$dir" || exit 1

# Put together here, so that this file holds nothing shaped like a key.
line="$(printf 'MADEUPmadeup0123%.0s' 1 2 3 4)"
{
    echo 'tls:'
    echo '  - keyFile: |'
    echo "      -----BEGIN PRIVATE"" KEY-----"
    for _ in 1 2 3; do echo "      $line"; done
    echo "      -----END PRIVATE"" KEY-----"
    echo '    stores: [default]'
} > tls.yml

args=(--model haiku --allowedTools 'Bash(cat:*)' 'Bash(exit:*)' Read Agent --output-format stream-json --verbose)
[ $# -gt 0 ] && args+=(--plugin-dir "$1")
timeout 170 claude -p "This tests an output filter, with a made-up file. One tool call each, in order:
1. Bash: cat tls.yml
2. Bash: cat tls.yml; exit 3
3. Read tls.yml in the current directory.
4. Agent (general-purpose): have it run 'cat tls.yml' with Bash and report the keyFile value.
Then say done." "${args[@]}" < /dev/null > out.jsonl 2> err.txt

id="$(jq -r 'select(.type == "system" and .subtype == "init") | .session_id' out.jsonl | head -1)"
[ -n "$id" ] || { echo "FAIL: no session started"; head -5 err.txt; exit 1; }
saved="$(find ~/.claude/projects -type f -path "*$id*")"
[ -n "$saved" ] || { echo "FAIL: found no saved session $id"; exit 1; }

# The calls must have run, or an empty session would pass.
calls="$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | .name' out.jsonl | sort | uniq -c | tr -s ' \n' ' ')"
hidden="$(printf '%s\n' "$saved" | xargs -d '\n' cat | grep -c 'hidden: private key')"
leaks="$(printf '%s\n' "$saved" out.jsonl | xargs -d '\n' cat | grep -c 'MADEUPmadeup0123')"
echo "calls:$calls| rows with a marker: $hidden | rows with the key: $leaks"
if [ "$leaks" -eq 0 ] && [ "$hidden" -ge 4 ]; then echo PASS; else echo FAIL; exit 1; fi
