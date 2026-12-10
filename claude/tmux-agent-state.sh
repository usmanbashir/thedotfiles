#!/bin/sh
# Claude Code hook: records what this session is doing on its tmux pane, as
# the pane option @claude_state, for the marker beside the window name (see
# tmux/tmux.conf). Wired to hook events in ~/.claude/settings.json; see
# README.md, "Claude Code state in tmux".
#
#   working    you sent a message, or Claude is using a tool
#   attention  Claude is waiting on you: a permission prompt, a question,
#              or an MCP server asking for input
#   done       the turn ended (finished, failed or interrupted); tmux clears
#              it once you have looked at the pane
#   (unset)    the session ended
#
# It runs on every tool call, so it stays small. It prints nothing (what a
# UserPromptSubmit hook prints goes to the model) and always exits 0.

[ -n "${TMUX:-}" ] && [ -n "${TMUX_PANE:-}" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

fields=$(jq -r '[.hook_event_name, .tool_name, .agent_id] | map(. // "-") | join(" ")' 2>/dev/null) || exit 0
read -r event tool agent <<EOF
$fields
EOF

case "$event" in
    UserPromptSubmit|PostToolUse|PostToolUseFailure|ElicitationResult) new=working ;;
    PreToolUse)
        if [ "$tool" = AskUserQuestion ]; then new=attention; else new=working; fi ;;
    PermissionRequest|Elicitation) new=attention ;;
    Stop|StopFailure|Interrupt) new=done ;;
    SessionEnd) new= ;;
    *) exit 0 ;;
esac

# A gone pane (the session outlived its window) fails here, and that is fine.
old=$(tmux show -pqv -t "$TMUX_PANE" @claude_state 2>/dev/null) || exit 0

if [ "$agent" != "-" ]; then
    # A subagent never ends the session's turn, and its tool calls must not
    # hide a prompt that is still waiting on you in the main conversation.
    case "$new" in
        done|"") exit 0 ;;
        working) [ "$old" = attention ] && exit 0 ;;
    esac
fi

# Each change redraws every tmux client, so skip the ones that change nothing.
[ "$new" = "$old" ] && exit 0
if [ -n "$new" ]; then
    tmux set -p -t "$TMUX_PANE" @claude_state "$new" 2>/dev/null
else
    tmux set -p -u -t "$TMUX_PANE" @claude_state 2>/dev/null
fi
exit 0
