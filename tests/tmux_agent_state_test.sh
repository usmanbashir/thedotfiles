#!/usr/bin/env bash
# Tests for claude/tmux-agent-state.sh — the Claude Code hook that records a
# session's state on its tmux pane.
#
# Pure bash, no framework. Runs a private tmux server (its own socket, no
# config) so the real one is never touched. Needs tmux and jq.
# Run: tests/tmux_agent_state_test.sh (exits non-zero on any failure)
set -u

DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$DIR/claude/tmux-agent-state.sh"

pass=0
fail=0
SOCK="agent-state-test-$$"
trap 'tmux -L "$SOCK" kill-server 2>/dev/null' EXIT

tmux -L "$SOCK" -f /dev/null new-session -d -s t 'sleep 600'
PANE="$(tmux -L "$SOCK" display -p -t t '#{pane_id}')"
# The hook finds its server the way it does inside tmux: through $TMUX.
TEST_TMUX="$(tmux -L "$SOCK" display -p '#{socket_path}'),0,0"

# check NAME EXPECTED GOT — records a pass or prints a failure.
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n  expected: %q\n  got:      %q\n' "$1" "$2" "$3"
    fi
}

state() {
    tmux -L "$SOCK" show -p -v -t "$PANE" @claude_state 2>/dev/null
}

set_state() {
    if [ -n "$1" ]; then
        tmux -L "$SOCK" set -p -t "$PANE" @claude_state "$1"
    else
        tmux -L "$SOCK" set -p -u -t "$PANE" @claude_state
    fi
}

# fire JSON — runs the hook as Claude Code would inside the test pane and
# checks that it printed nothing (UserPromptSubmit output reaches the model)
# and exited 0.
fire() {
    local out code
    out="$(printf '%s' "$1" | TMUX="$TEST_TMUX" TMUX_PANE="$PANE" "$HOOK")"
    code=$?
    check "exit 0 for $1" 0 "$code"
    check "no output for $1" "" "$out"
}

# case_ NAME START JSON EXPECTED — from state START, fire JSON, expect state.
case_() {
    set_state "$2"
    fire "$3"
    check "$1" "$4" "$(state)"
}

case_ "prompt starts work"          ""          '{"hook_event_name":"UserPromptSubmit","prompt":"hi"}' working
case_ "prompt after done"           done        '{"hook_event_name":"UserPromptSubmit","prompt":"hi"}' working
case_ "tool use is work"            done        '{"hook_event_name":"PreToolUse","tool_name":"Bash"}' working
case_ "question needs you"          working     '{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion"}' attention
case_ "permission needs you"        working     '{"hook_event_name":"PermissionRequest","tool_name":"Bash"}' attention
case_ "MCP input needs you"         working     '{"hook_event_name":"Elicitation"}' attention
case_ "MCP input answered"          attention   '{"hook_event_name":"ElicitationResult"}' working
case_ "tool finished after approval" attention  '{"hook_event_name":"PostToolUse","tool_name":"Bash"}' working
case_ "tool failed after approval"  attention   '{"hook_event_name":"PostToolUseFailure","tool_name":"Bash"}' working
case_ "subagent keeps needs-you"    attention   '{"hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"a1"}' attention
case_ "subagent pre-tool keeps it"  attention   '{"hook_event_name":"PreToolUse","tool_name":"Read","agent_id":"a1"}' attention
case_ "subagent asks permission"    working     '{"hook_event_name":"PermissionRequest","tool_name":"Bash","agent_id":"a1"}' attention
case_ "subagent work shows"         done        '{"hook_event_name":"PreToolUse","tool_name":"Read","agent_id":"a1"}' working
case_ "subagent end is not done"    working     '{"hook_event_name":"StopFailure","agent_id":"a1"}' working
case_ "subagent end keeps state"    working     '{"hook_event_name":"SessionEnd","agent_id":"a1"}' working
case_ "turn finished"               working     '{"hook_event_name":"Stop"}' done
case_ "turn ended by an error"      working     '{"hook_event_name":"StopFailure"}' done
case_ "turn interrupted"            attention   '{"hook_event_name":"Interrupt"}' done
case_ "session end clears"          done        '{"hook_event_name":"SessionEnd","reason":"exit"}' ""
case_ "unknown event ignored"       working     '{"hook_event_name":"PreCompact"}' working
case_ "bad input ignored"           working     'not json' working
case_ "empty input ignored"         working     '' working

# Outside tmux the hook does nothing and still succeeds.
set_state working
out="$(printf '%s' '{"hook_event_name":"Stop"}' | env -u TMUX -u TMUX_PANE "$HOOK")"
check "outside tmux exits 0" 0 "$?"
check "outside tmux no output" "" "$out"
check "outside tmux leaves state" working "$(state)"

# A pane that no longer exists (session outlived its window) is not an error.
out="$(printf '%s' '{"hook_event_name":"Stop"}' | TMUX="$TEST_TMUX" TMUX_PANE="%99999" "$HOOK" 2>&1)"
check "gone pane exits 0" 0 "$?"
check "gone pane is silent" "" "$out"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
