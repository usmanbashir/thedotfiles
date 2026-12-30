# THE DOT FILES

My personal dotfiles: the shell, editor, terminal multiplexer, and handful of
small CLI tools I carry between machines. Built to stay portable across
Bluefin/Fedora, macOS (Apple Silicon + Intel), and WSL/Windows Terminal, with
[Homebrew](https://brew.sh) as the common package manager.

> These are tuned to my taste: fish with vi mode everywhere, a `Ctrl-A` tmux
> prefix, Tokyo Night colours. You're welcome to run the whole thing, but you'll
> probably get more out of forking it and lifting the parts you like.

## What's inside

| Path | Configures |
|------|------------|
| `fish/` | Fish shell: aliases, git helper functions, vi mode, [starship](https://starship.rs) prompt, [zoxide](https://github.com/ajeetdsouza/zoxide), fzf, eza/bat. Plugins via Fisher. |
| `nvim/` | Neovim: lazy.nvim, Mason LSP, Telescope, completion, gitsigns, Tokyo Night. |
| `tmux/` | tmux: `Ctrl-A` prefix, vim-style panes and copy mode, a custom status bar that names Claude Code windows after their conversation and shows their state, tpm + tmux-resurrect, a fullscreen clock popup. |
| `git/` | delta pager, `zdiff3` conflict style, fast-forward-only pulls (merged into your global git config). |
| `bin/` | Small CLI tools (below). |
| `claude/` | Claude Code status line, a hook that reports each session's state to tmux, a mod that hides secrets from Claude, and a template for a rule that keeps agents out of private folders; on Linux also the `agent-chrome` browser launcher, a Chrome DevTools MCP config and a browser note in `~/.claude/rules/`. |
| `glow/`, `dicts/` | glow (markdown viewer) config and spell dictionaries. |

### bin tools

- **`tts` / `narrate`**: speak text aloud with local neural TTS (Piper for
  speed, Kokoro for quality); `unmd` strips Markdown so it reads cleanly.
- **`domainis` / `domainhunt`**: check domain availability over RDAP.
- **`cht.sh`**: [cheat.sh](https://cheat.sh) in your shell.

## Requirements

- **[Homebrew](https://brew.sh)**: installs most of the tooling. Set it up first.
- **fish**, **neovim**, **tmux**, **git**, **curl**: what the configs target.
  `setup.sh` warns if fish/nvim/tmux are missing but links the configs anyway.
- Everything else (git-delta, starship, zoxide, glow, clock-rs, and my
  [`clau`](https://github.com/usmanbashir/clau) Claude Code launcher) is
  installed by `setup.sh` via Homebrew.

## Setup

```sh
git clone https://github.com/usmanbashir/thedotfiles.git
cd thedotfiles
./setup.sh
```

Keep the clone around afterwards. The configs are **symlinked back to it**, so
deleting the repo breaks them.

`setup.sh` is idempotent and safe to re-run. It:

- symlinks the configs into `~/.config` (plus the Claude status line and tmux
  state hook into `~/.claude` and the `bin/` scripts into `~/.local/bin`);
- bootstraps tmux's plugin manager (tpm) and fish's (Fisher);
- **adds an include line to your global `~/.gitconfig`** so the git settings apply;
- **installs tools via Homebrew**, including
  [`clau`](https://github.com/usmanbashir/clau) from my own tap
  (`usmanbashir/tap/clau`);
- on **Linux only**, sets up the Piper/Kokoro TTS engines and **downloads
  ~300 MB of voice models**.

It won't clobber anything: if a target already exists and isn't a symlink it
stops and asks you to move it yourself, and if Homebrew is missing the install
steps are skipped (you get the symlinks, not the tools).

Afterwards, start a fresh fish session (`exec fish`) and, inside tmux, press
`Ctrl-A I` once to let tpm fetch its plugins.

### Claude Code browser tools (Linux)

`setup.sh` links `agent-chrome` into `~/.local/bin`, renders the Chrome
DevTools MCP config and links the browser note into `~/.claude/rules/`. The
Playwright plugin is configured by hand: add these keys to the `env` object in
`~/.claude/settings.json` (paths shown relative to `$HOME`):

| Key | Value |
|-----|-------|
| `PLAYWRIGHT_MCP_EXECUTABLE_PATH` | `$HOME/.local/bin/agent-chrome` |
| `PLAYWRIGHT_MCP_HEADLESS` | `true` |
| `PLAYWRIGHT_MCP_ISOLATED` | `true` |
| `PLAYWRIGHT_MCP_OUTPUT_DIR` | `$HOME/.cache/playwright-mcp` |
| `PLAYWRIGHT_MCP_OUTPUT_MAX_SIZE` | `104857600` |
| `CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS` | `1` |

Use absolute paths in the file itself; JSON does not expand `$HOME`. Tests:
`tests/agent_chrome_test.sh` (free, unit tests of the launcher) and
`tests/browser_tools_check.sh <playwright|devtools>` (drives a real
`claude -p` session, so each run is billed).

### Private folders

To tell Claude Code to stay out of certain folders, copy
`claude/rules/private-folders.example.md` to `private-folders.local.md` beside
it, put your own paths in and run `setup.sh`, which links it into
`~/.claude/rules/`. Git ignores `*.local.md` there, so the paths never reach
this repo; copy the file to each machine by hand. A rule is an instruction, not
a lock: `permissions.deny` in `~/.claude/settings.json` is the enforced version.

If `~/.codex` or `~/.gemini` exists, `setup.sh` also links the rule there as
`AGENTS.md`, for Codex and Antigravity, unless you already have one. For
OpenCode, add `"instructions": ["~/.claude/rules/private-folders.md"]` to
`~/.config/opencode/opencode.jsonc`. Each has its own enforced version too:
`[permissions]` in Codex's `config.toml`, `permissions` in the other two.

### Claude Code state in tmux

A tmux window running Claude Code is named after its conversation, and its tab
shows what Claude is doing: `⋯` working, `●` needs you (a permission prompt, a
question, or an MCP server asking for input), `✓` finished, cleared once you
have been in the window. `setup.sh` links `claude/tmux-agent-state.sh` into
`~/.claude/hooks/`; the hooks that run it are added by hand to
`~/.claude/settings.json`. Append this group to the array of each of
`UserPromptSubmit`, `Elicitation`, `ElicitationResult`, `Stop`, `StopFailure`,
`Interrupt` and `SessionEnd`, keeping any groups already there:

```json
{ "hooks": [ { "type": "command", "command": "sh \"$HOME/.claude/hooks/tmux-agent-state.sh\"", "timeout": 5 } ] }
```

and the same group with `"matcher": "*"` added to `PreToolUse`, `PostToolUse`,
`PostToolUseFailure` and `PermissionRequest`. A hook command runs in a shell,
so `$HOME` works here. The script needs `jq` and does nothing outside tmux.
Tests: `tests/tmux_agent_state_test.sh` (free; uses a private tmux server).

### Secrets hidden from Claude

`claude/mods/hide-secrets` is a Claude Code mod. It hides private keys, tokens
and passwords in what tools print, before Claude reads it and before the
session is saved, and leaves `[hidden: …]` in their place. It covers commands
that fail, file reads and subagents, and it refuses a Write or an Edit that
would put a marker over the real value. `setup.sh` links it into
`~/.claude/skills/`, where every new session loads it.

It knows private keys by their first or last line, tokens by their shape
(GitHub, Anthropic, OpenAI, Tailscale, AWS-style named keys and others), and
the rest by name: `DB_PASSWORD=…`, `api_key: …`, `user:password@host`. It's a
safety net, and these get through:

- the middle of a key, with neither its first nor its last line;
- a secret with no known shape and no telling name, such as a bare password;
- what is on disk already: a long output that Claude Code saved to a file, and
  its record of queued messages.

If it hides something ordinary, the rules are in `hooks/hide.ts`. To turn it
off, delete the link. After a Claude Code update, run the check, because a mod
that no longer loads says nothing:

- `claude plugin test claude/mods/hide-secrets`: free.
- `tests/hide_secrets_check.sh`: a real `claude -p` session with a made-up key,
  so each run is billed.

## License

Copyright (C) 2024-2026 Usman Bashir. Licensed under [GPL-3.0-or-later](LICENSE).

## Feedback

Suggestions and improvements are
[welcome](https://github.com/usmanbashir/thedotfiles/issues)!
