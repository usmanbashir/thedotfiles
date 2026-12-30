#!/bin/bash
set -euo pipefail

echo "THE DOT FILES"
echo "============="
echo ""

SOURCE_FOLDER="$(cd "$(dirname "$0")" && pwd)"
DEST_FOLDER="$HOME/.config"

# Pre-req check (warn, don't fail)
missing=()
command -v nvim >/dev/null 2>&1 || missing+=(nvim)
command -v tmux >/dev/null 2>&1 || missing+=(tmux)
command -v fish >/dev/null 2>&1 || missing+=(fish)
if [ ${#missing[@]} -gt 0 ]; then
    echo "Warning: not on PATH: ${missing[*]}"
    echo "Linking configs anyway — install these before using them."
    echo ""
fi

mkdir -p "$DEST_FOLDER"

make_link() {
    local src=$1 dst=$2
    if [ -L "$dst" ]; then
        rm -f "$dst"
    elif [ -e "$dst" ]; then
        echo "Error: $dst exists and is not a symlink. Refusing to overwrite." >&2
        echo "Move or remove it manually, then re-run setup.sh." >&2
        exit 1
    fi
    ln -s "$src" "$dst"
}

echo "Linking NeoVim config..."
make_link "$SOURCE_FOLDER/nvim" "$DEST_FOLDER/nvim"

echo "Linking spell dictionaries..."
make_link "$SOURCE_FOLDER/dicts" "$DEST_FOLDER/dicts"

echo "Linking tmux config..."
mkdir -p "$DEST_FOLDER/tmux"
make_link "$SOURCE_FOLDER/tmux/tmux.conf" "$DEST_FOLDER/tmux/tmux.conf"

echo "Bootstrapping tpm..."
if [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
    git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
else
    echo "tpm already present"
fi

echo "Linking fish config..."
mkdir -p "$DEST_FOLDER/fish"
make_link "$SOURCE_FOLDER/fish/config.fish" "$DEST_FOLDER/fish/config.fish"
make_link "$SOURCE_FOLDER/fish/fish_plugins" "$DEST_FOLDER/fish/fish_plugins"

echo "Bootstrapping Fisher..."
if command -v fish >/dev/null 2>&1; then
    if ! fish -c 'functions -q fisher' 2>/dev/null; then
        fish -c 'curl -sL https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source && fisher install jorgebucaran/fisher'
    else
        echo "Fisher already present"
    fi
    fish -c 'fisher update'
else
    echo "fish not on PATH — skipping Fisher bootstrap"
fi

echo "Linking bin scripts..."
mkdir -p "$HOME/.local/bin"
for script in "$SOURCE_FOLDER"/bin/*; do
    # Only link executables — sourced libraries (e.g. tts-lib.sh) aren't commands
    # and shouldn't land on PATH.
    [ -f "$script" ] && [ -x "$script" ] || continue
    make_link "$script" "$HOME/.local/bin/$(basename "$script")"
done

echo "Linking Claude Code statusline..."
mkdir -p "$HOME/.claude"
make_link "$SOURCE_FOLDER/claude/statusline.sh" "$HOME/.claude/statusline-command.sh"

echo "Linking Claude Code tmux state hook..."
mkdir -p "$HOME/.claude/hooks"
make_link "$SOURCE_FOLDER/claude/tmux-agent-state.sh" "$HOME/.claude/hooks/tmux-agent-state.sh"
# Like Playwright's env keys, its hook entries live in the hand-edited settings file.
if ! grep -qs tmux-agent-state.sh "$HOME/.claude/settings.json"; then
    echo "Warning: ~/.claude/settings.json does not run tmux-agent-state.sh, so tmux windows will not show Claude Code's state. See README.md, 'Claude Code state in tmux'." >&2
fi

echo "Linking Claude Code rules..."
mkdir -p "$HOME/.claude/rules"
# The real paths stay out of this public repo, in a file git ignores.
private_rule="$SOURCE_FOLDER/claude/rules/private-folders.local.md"
if [ -f "$private_rule" ]; then
    make_link "$private_rule" "$HOME/.claude/rules/private-folders.md"
    # Codex and Antigravity each read one global AGENTS.md. It may already hold
    # other instructions, so leave any other file or link alone.
    for agents_md in "$HOME/.codex/AGENTS.md" "$HOME/.gemini/AGENTS.md"; do
        [ -d "$(dirname "$agents_md")" ] || continue
        if [ -e "$agents_md" ] && ! [ "$agents_md" -ef "$private_rule" ]; then
            echo "Warning: $agents_md already exists, so the private folders rule was not linked there. Add it by hand." >&2
        else
            make_link "$private_rule" "$agents_md"
        fi
    done
elif [ ! -e "$HOME/.claude/rules/private-folders.md" ]; then
    echo "Warning: claude/rules/private-folders.local.md is missing, so no rule keeps Claude Code out of private folders. See README.md, 'Private folders'." >&2
fi

echo "Linking the Claude Code mod that hides secrets..."
mkdir -p "$HOME/.claude/skills"
make_link "$SOURCE_FOLDER/claude/mods/hide-secrets" "$HOME/.claude/skills/hide-secrets"

if [ "$(uname -s)" = "Linux" ]; then
    echo "Linking Claude Code browser launcher and notes..."
    mkdir -p "$HOME/.local/bin"
    make_link "$SOURCE_FOLDER/claude/agent-chrome" "$HOME/.local/bin/agent-chrome"
    mkdir -p "$HOME/.claude/rules"
    make_link "$SOURCE_FOLDER/claude/rules/browser.md" "$HOME/.claude/rules/browser.md"
    # Playwright's half of the setup is env keys in a hand-edited settings file.
    if ! grep -qs PLAYWRIGHT_MCP_EXECUTABLE_PATH "$HOME/.claude/settings.json"; then
        echo "Warning: ~/.claude/settings.json lacks PLAYWRIGHT_MCP_EXECUTABLE_PATH, so the Playwright browser tool will not work. See README.md, 'Claude Code browser tools (Linux)'." >&2
    fi

    # Chrome DevTools MCP reads this file; it holds an absolute path, so it is
    # rendered rather than linked. Like make_link, never overwrite a file
    # that differs.
    echo "Writing Chrome DevTools MCP config..."
    cd4a_config="${XDG_CONFIG_HOME:-$HOME/.config}/cd4a/config.json"
    cd4a_rendered="$(sed "s|@HOME@|$HOME|g" "$SOURCE_FOLDER/claude/cd4a-config.json.in")"
    if [ ! -e "$cd4a_config" ]; then
        mkdir -p "$(dirname "$cd4a_config")"
        printf '%s\n' "$cd4a_rendered" > "$cd4a_config"
    elif printf '%s\n' "$cd4a_rendered" | cmp -s - "$cd4a_config"; then
        echo "cd4a config already current"
    else
        diff <(printf '%s\n' "$cd4a_rendered") "$cd4a_config" >&2 || true
        echo "Error: $cd4a_config differs from claude/cd4a-config.json.in. Refusing to overwrite." >&2
        echo "Reconcile it by hand, then re-run setup.sh." >&2
        exit 1
    fi
fi

echo "Configuring git delta..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list git-delta >/dev/null 2>&1; then
        brew install git-delta
    else
        echo "git-delta already installed"
    fi
else
    echo "brew not on PATH — skipping git-delta install"
fi

GIT_INCLUDE="$SOURCE_FOLDER/git/gitconfig"
git config --global --unset-all include.path 'git/(delta\.)?gitconfig$' 2>/dev/null || true
git config --global --add include.path "$GIT_INCLUDE"
echo "Set dotfiles git include in global gitconfig"

echo "Installing clock-rs..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list clock-rs >/dev/null 2>&1; then
        brew install clock-rs
    else
        echo "clock-rs already installed"
    fi
else
    echo "brew not on PATH — skipping clock-rs install"
fi

echo "Installing glow..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list glow >/dev/null 2>&1; then
        brew install glow
    else
        echo "glow already installed"
    fi
else
    echo "brew not on PATH — skipping glow install"
fi

echo "Linking glow config..."
mkdir -p "$DEST_FOLDER/glow"
make_link "$SOURCE_FOLDER/glow/glow.yml" "$DEST_FOLDER/glow/glow.yml"

echo "Installing starship..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list starship >/dev/null 2>&1; then
        brew install starship
    else
        echo "starship already installed"
    fi
else
    echo "brew not on PATH — skipping starship install"
fi

echo "Installing zoxide..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list zoxide >/dev/null 2>&1; then
        brew install zoxide
    else
        echo "zoxide already installed"
    fi
else
    echo "brew not on PATH — skipping zoxide install"
fi

echo "Installing clau..."
if command -v brew >/dev/null 2>&1; then
    if ! brew list --cask clau >/dev/null 2>&1; then
        brew install --cask usmanbashir/tap/clau
    else
        echo "clau already installed"
    fi
else
    echo "brew not on PATH — skipping clau install"
fi

echo "Configuring clau..."
if command -v clau >/dev/null 2>&1; then
    clau link
    mkdir -p "$DEST_FOLDER/fish/conf.d"
    clau completions fish > "$DEST_FOLDER/fish/conf.d/clau.fish"
else
    echo "clau not on PATH — skipping clau link/completions"
fi

# Local TTS engines for the `tts` (Piper) and `narrate` (Kokoro) bin scripts.
# Linux-only: macOS has a native `say`, and the engines are CPU/Linux-centric.
# Both run through uv-managed isolated tool envs pinned to Python 3.12
# (kokoro-tts requires <3.13).
echo "Installing TTS engines (Piper + Kokoro)..."
if [ "$(uname -s)" = "Linux" ]; then
    if command -v brew >/dev/null 2>&1; then
        if ! command -v uv >/dev/null 2>&1; then
            brew install uv
        else
            echo "uv already installed"
        fi

        # espeak-ng handles phonemization (Piper embeds it; Kokoro can use it).
        # Bluefin ships it in the base image, so only nudge if it's absent.
        command -v espeak-ng >/dev/null 2>&1 || \
            echo "Note: espeak-ng not found — layer it or 'brew install espeak-ng' for best phonemization."

        PIPER_VOICES="${XDG_DATA_HOME:-$HOME/.local/share}/piper/voices"
        KOKORO_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/kokoro"

        # Piper — fast/everyday (`tts`)
        if ! command -v piper >/dev/null 2>&1; then
            uv tool install --python 3.12 piper-tts
        else
            echo "piper already installed"
        fi
        mkdir -p "$PIPER_VOICES"
        if [ ! -f "$PIPER_VOICES/en_US-lessac-high.onnx" ]; then
            echo "Downloading Piper voice en_US-lessac-high..."
            uvx --python 3.12 --from piper-tts python -m piper.download_voices \
                en_US-lessac-high --data-dir "$PIPER_VOICES"
        else
            echo "Piper voice en_US-lessac-high already present"
        fi

        # Kokoro — quality/long-form (`narrate`)
        if ! command -v kokoro-tts >/dev/null 2>&1; then
            uv tool install --python 3.12 kokoro-tts
        else
            echo "kokoro-tts already installed"
        fi
        mkdir -p "$KOKORO_DIR"
        KOKORO_REL="https://github.com/nazdridoy/kokoro-tts/releases/download/v1.0.0"
        if [ ! -f "$KOKORO_DIR/kokoro-v1.0.onnx" ]; then
            echo "Downloading Kokoro model (~310MB)..."
            curl -fSL -o "$KOKORO_DIR/kokoro-v1.0.onnx" "$KOKORO_REL/kokoro-v1.0.onnx"
        else
            echo "Kokoro model already present"
        fi
        if [ ! -f "$KOKORO_DIR/voices-v1.0.bin" ]; then
            echo "Downloading Kokoro voices..."
            curl -fSL -o "$KOKORO_DIR/voices-v1.0.bin" "$KOKORO_REL/voices-v1.0.bin"
        else
            echo "Kokoro voices already present"
        fi
    else
        echo "brew not on PATH — skipping TTS install"
    fi
else
    echo "Not Linux — skipping TTS install (use the native 'say' on macOS)"
fi

echo ""
echo "Done."
