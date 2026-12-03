#!/bin/bash
set -e

# Fedora has its own installer
if [ -f /etc/fedora-release ]; then
    echo "🎩 Fedora detected, running install_fedora.sh..."
    exec "$(dirname "$0")/install_fedora.sh" "$@"
fi

echo "🚀 Starting Linux setup..."

# Backup existing files before overwriting (skips symlinks for idempotent re-runs)
backup_if_exists() {
    local file="$1"
    if [ -e "$file" ] && [ ! -L "$file" ]; then
        local backup
        backup="${file}.backup.$(date +%Y%m%d%H%M%S)"
        echo "📦 Backing up $file → $backup"
        mv "$file" "$backup"
    fi
}

# ── Detect package manager ──────────────────────────────────────────
if command -v apt &>/dev/null; then
    PKG_MANAGER="apt"
    pkg_update()  { sudo apt update && sudo apt upgrade -y; }
    pkg_install() { sudo apt install -y "$@"; }
elif command -v pacman &>/dev/null; then
    PKG_MANAGER="pacman"
    pkg_update()  { sudo pacman -Syu --noconfirm; }
    pkg_install() { sudo pacman -S --noconfirm --needed "$@"; }
else
    echo "❌ Unsupported package manager. Install packages manually."
    exit 1
fi

echo "📦 Detected package manager: $PKG_MANAGER"

IS_WSL=false
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=true

# Tools below install into ~/.local/bin, so the rest of this script needs it on PATH
mkdir -p ~/.local/bin
export PATH="$HOME/.local/bin:$PATH"

ARCH=$(uname -m)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# Whatever couldn't be installed, listed at the end so it isn't lost in the output
FAILED=()
failed() {
    echo "⚠️  Could not install $1"
    FAILED+=("$1")
}

# GitHub's release CDN sometimes answers with a transient error, so retry on any failure
download() {
    curl -fsSL --retry 3 --retry-all-errors -o "$2" "$1"
}

# Latest release tag, from the /releases/latest redirect (the API allows only 60 requests an hour per IP)
latest_tag() {
    local url
    url=$(curl -fsSLI --retry 3 --retry-all-errors -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest") &&
        [[ "$url" == */releases/tag/* ]] && echo "${url##*/}"
}

# Download a remote install script, then run it with the given shell (starship's refuses bash).
# With curl | sh, a failed download runs an empty script and "succeeds"; and these optional
# tools are recorded in FAILED instead of stopping the setup
run_installer() {
    local name="$1" shell="$2" url="$3"
    shift 3
    if ! { download "$url" "$TMP_DIR/install-$name.sh" && "$shell" "$TMP_DIR/install-$name.sh" "$@"; }; then
        failed "$name"
    fi
}

# ── Update system packages ──────────────────────────────────────────
echo "📦 Updating system packages..."
pkg_update

# ── Base dependencies ───────────────────────────────────────────────
echo "📦 Installing base dependencies..."
case "$PKG_MANAGER" in
    apt)
        pkg_install \
            curl wget git gnupg build-essential pkg-config \
            python3 python3-venv pipx \
            fzf bat fd-find ripgrep unzip jq
        # Symlink bat / fd if installed under alternate names
        [ ! -e ~/.local/bin/bat ] && [ -x /usr/bin/batcat ] && ln -sf /usr/bin/batcat ~/.local/bin/bat
        [ ! -e ~/.local/bin/fd ] && [ -x /usr/bin/fdfind ] && ln -sf /usr/bin/fdfind ~/.local/bin/fd
        ;;
    pacman)
        pkg_install \
            curl wget git base-devel pkg-config \
            python python-pipx \
            fzf bat fd ripgrep unzip jq
        ;;
esac

# Create necessary directories
echo "📁 Creating config directories..."
# (no yazi dir: the whole config/yazi directory is symlinked as ~/.config/yazi)
mkdir -p ~/.config/{ghostty,opencode,bat/themes}

# ── ZSH + Oh My ZSH ────────────────────────────────────────────────
echo "📦 Installing ZSH..."
if ! command -v zsh &>/dev/null; then
    pkg_install zsh
fi

if [ ! -d "$HOME/.oh-my-zsh" ]; then
    echo "📥 Installing Oh My ZSH..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
else
    echo "✅ Oh My ZSH already installed"
fi

# Install ZSH plugins
echo "📦 Installing ZSH plugins..."
ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"
if [ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]; then
    git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
else
    echo "✅ zsh-autosuggestions already installed"
fi
if [ ! -d "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting" ]; then
    git clone https://github.com/zsh-users/zsh-syntax-highlighting "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
else
    echo "✅ zsh-syntax-highlighting already installed"
fi

# Set ZSH as default shell
if [[ "$(basename "$SHELL")" != "zsh" ]]; then
    ZSH_PATH=$(which zsh)
    echo "🐚 Setting ZSH as default shell..."
    chsh -s "$ZSH_PATH"
else
    echo "✅ ZSH is already the default shell"
fi

echo "🔗 Creating ZSH symlinks..."
backup_if_exists ~/.zshrc
backup_if_exists ~/.zprofile
ln -sf "$PWD/config/zsh/.zshrc" ~/
ln -sf "$PWD/config/zsh/.zprofile" ~/

# ── NVM + Node.js ──────────────────────────────────────────────────
echo "📦 Installing NVM..."
if [ ! -d "$HOME/.nvm" ]; then
    echo "📥 Installing NVM (latest)..."
    # Node.js needs it, so stop here if it fails
    if ! { NVM_VERSION=$(latest_tag nvm-sh/nvm) &&
        download "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" "$TMP_DIR/nvm-install.sh" &&
        bash "$TMP_DIR/nvm-install.sh"; }; then
        echo "❌ Could not install NVM. Re-run ./install_linux.sh to retry."
        exit 1
    fi
else
    echo "✅ NVM already installed"
fi
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
echo "📥 Installing Node.js LTS..."
nvm install --lts

# ── Rust (rustup) ───────────────────────────────────────────────────
# .zshrc sources ~/.cargo/env, so don't let rustup modify PATH
echo "📦 Installing Rust..."
if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    echo "📥 Installing rustup..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
else
    echo "✅ rustup already installed"
fi

# ── GH CLI ──────────────────────────────────────────────────────────
echo "📦 Installing GH CLI..."
if ! command -v gh &>/dev/null; then
    echo "📥 Installing GH CLI..."
    case "$PKG_MANAGER" in
        apt)
            curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
            sudo chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg
            echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
                | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
            sudo apt update && sudo apt install -y gh
            ;;
        pacman)
            pkg_install github-cli
            ;;
    esac
else
    echo "✅ GH CLI already installed"
fi

# ── Bat theme ──────────────────────────────────────────────────────
echo "🔗 Creating Bat symlinks..."
ln -sf "$PWD/config/bat/config" ~/.config/bat/
ln -sf "$PWD/config/bat/themes"/* ~/.config/bat/themes/
bat cache --build

# ── Ghostty ─────────────────────────────────────────────────────────────────
if [ "$IS_WSL" = true ]; then
    echo "📝 WSL detected: skipping Ghostty. Use a terminal on the Windows side"
    echo "   and install DepartureMono Nerd Font there."
else
    echo "📦 Installing Ghostty..."
    if ! command -v ghostty &>/dev/null; then
        echo "📝 Ghostty must be installed manually on Linux."
        echo "   See: https://ghostty.org/docs/install/binary"
    else
        echo "✅ Ghostty already installed"
    fi
    echo "🔗 Creating Ghostty symlinks..."
    ln -sf "$PWD/config/ghostty/config" ~/.config/ghostty/
    ln -sf "$PWD/config/ghostty/themes" ~/.config/ghostty/
fi

# ── Starship ────────────────────────────────────────────────────────
echo "📦 Installing Starship..."
if ! command -v starship &>/dev/null; then
    echo "📥 Installing Starship..."
    run_installer starship sh https://starship.rs/install.sh -y
else
    echo "✅ Starship already installed"
fi
echo "🔗 Creating Starship symlinks..."
ln -sf "$PWD/config/starship.toml" ~/.config/

# ── Modern CLI tools ───────────────────────────────────────────────
echo "📦 Installing modern CLI tools..."

# eza
if ! command -v eza &>/dev/null; then
    echo "📥 Installing eza..."
    case "$PKG_MANAGER" in
        apt)
            sudo mkdir -p /etc/apt/keyrings
            wget -qO- https://raw.githubusercontent.com/eza-community/eza/main/deb.asc | sudo gpg --dearmor -o /etc/apt/keyrings/gierens.gpg
            echo "deb [signed-by=/etc/apt/keyrings/gierens.gpg] http://deb.gierens.de stable main" | sudo tee /etc/apt/sources.list.d/gierens.list
            sudo apt update && sudo apt install -y eza
            ;;
        pacman)
            pkg_install eza
            ;;
    esac
else
    echo "✅ eza already installed"
fi

# zoxide
if ! command -v zoxide &>/dev/null; then
    echo "📥 Installing zoxide..."
    run_installer zoxide sh https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh
else
    echo "✅ zoxide already installed"
fi

# ── Yazi ────────────────────────────────────────────────────────────
echo "📦 Installing Yazi..."
if ! command -v yazi &>/dev/null; then
    echo "📥 Installing Yazi..."
    case "$PKG_MANAGER" in
        pacman)
            pkg_install yazi
            ;;
        *)
            YAZI_DIR="yazi-${ARCH}-unknown-linux-gnu"
            if ! { download "https://github.com/sxyazi/yazi/releases/latest/download/${YAZI_DIR}.zip" "$TMP_DIR/yazi.zip" &&
                unzip -qo "$TMP_DIR/yazi.zip" -d "$TMP_DIR" &&
                install -m 755 "$TMP_DIR/$YAZI_DIR/yazi" "$TMP_DIR/$YAZI_DIR/ya" ~/.local/bin/; }; then
                failed yazi
            fi
            ;;
    esac
else
    echo "✅ Yazi already installed"
fi
echo "🔗 Creating Yazi symlinks..."
ln -sf "$PWD/config/yazi" ~/.config/

# Install Yazi plugins
echo "📦 Installing Yazi plugins..."
if command -v ya &>/dev/null; then
    ya pkg install
fi

# ── git-delta ───────────────────────────────────────────────────────
echo "📦 Installing git-delta..."
if ! command -v delta &>/dev/null; then
    echo "📥 Installing git-delta..."
    case "$PKG_MANAGER" in
        pacman)
            pkg_install git-delta
            ;;
        *)
            if ! { DELTA_VERSION=$(latest_tag dandavison/delta) &&
                DELTA_DIR="delta-${DELTA_VERSION}-${ARCH}-unknown-linux-gnu" &&
                download "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/${DELTA_DIR}.tar.gz" "$TMP_DIR/delta.tar.gz" &&
                tar xzf "$TMP_DIR/delta.tar.gz" -C "$TMP_DIR" &&
                install -m 755 "$TMP_DIR/$DELTA_DIR/delta" ~/.local/bin/; }; then
                failed git-delta
            fi
            ;;
    esac
else
    echo "✅ git-delta already installed"
fi

# ── lazygit ─────────────────────────────────────────────────────────
echo "📦 Installing lazygit..."
if ! command -v lazygit &>/dev/null; then
    echo "📥 Installing lazygit..."
    case "$PKG_MANAGER" in
        pacman)
            pkg_install lazygit
            ;;
        *)
            if ! { LAZYGIT_VERSION=$(latest_tag jesseduffield/lazygit) &&
                download "https://github.com/jesseduffield/lazygit/releases/download/${LAZYGIT_VERSION}/lazygit_${LAZYGIT_VERSION#v}_linux_${ARCH/aarch64/arm64}.tar.gz" "$TMP_DIR/lazygit.tar.gz" &&
                tar xzf "$TMP_DIR/lazygit.tar.gz" -C ~/.local/bin lazygit; }; then
                failed lazygit
            fi
            ;;
    esac
else
    echo "✅ lazygit already installed"
fi

# ── OpenCode v2 ─────────────────────────────────────────────────────
echo "📦 Installing OpenCode v2..."
# Its installer puts it in ~/.opencode/bin, which is only on PATH through .zshrc.
# v1 prints "1.x.y", v2 prints "opencode v2.x.y"; a v1 install is replaced in place
OPENCODE_BIN="$(command -v opencode || echo "$HOME/.opencode/bin/opencode")"
opencode_version="$("$OPENCODE_BIN" --version 2>/dev/null | awk '{print $NF}')"
opencode_version="${opencode_version#v}"
if [[ "$opencode_version" =~ ^([0-9]+)\. ]] && (( BASH_REMATCH[1] >= 2 )); then
    echo "✅ OpenCode $opencode_version already installed"
else
    echo "📥 Installing OpenCode v2${opencode_version:+ (replacing $opencode_version)}..."
    # ~/.zshrc is a symlink into this repo; it already adds ~/.opencode/bin to PATH
    run_installer opencode bash https://opencode.ai/v2/install --no-modify-path
fi
echo "🔗 Creating OpenCode config symlinks..."
mkdir -p ~/.config/opencode
ln -sf "$PWD/config/opencode/opencode.json" ~/.config/opencode/
ln -sf "$PWD/config/opencode/tui.json" ~/.config/opencode/

# ── Git config ──────────────────────────────────────────────────────
echo "🔗 Creating Git config symlinks..."
backup_if_exists ~/.gitconfig
ln -sf "$PWD/config/git/.gitconfig" ~/
ln -sf "$PWD/config/git/.gitignore_global" ~/

# ── Claude Code ─────────────────────────────────────────────────────
echo "📦 Installing Claude Code..."
if ! command -v claude &>/dev/null; then
    echo "📥 Installing Claude Code..."
    run_installer claude bash https://claude.ai/install.sh
else
    echo "✅ Claude Code already installed"
fi

# settings.json and our own skills; credentials, history and plugin data stay in ~/.claude
echo "🔗 Creating Claude Code symlinks..."
mkdir -p ~/.claude/skills
backup_if_exists ~/.claude/settings.json
ln -sf "$PWD/config/claude/settings.json" ~/.claude/
for skill in "$PWD"/config/claude/skills/*/; do
    target="$HOME/.claude/skills/$(basename "$skill")"
    if [ -e "$target" ] && [ ! -L "$target" ]; then
        echo "⚠️  Skipping $target: it exists and is not a symlink"
        continue
    fi
    ln -sfn "${skill%/}" "$target"
done

# Plugins and their marketplaces are declared in settings.json
# (claude reads stdin, so it gets /dev/null inside the read loops)
echo "📦 Installing Claude Code plugins..."
jq -r '.extraKnownMarketplaces[] | select(.source.source == "github") | .source.repo' "$PWD/config/claude/settings.json" |
    while read -r repo; do
        claude plugin marketplace add "$repo" </dev/null || echo "⚠️  Could not add marketplace $repo"
    done
jq -r '.enabledPlugins | to_entries[] | select(.value) | .key' "$PWD/config/claude/settings.json" |
    while read -r plugin; do
        claude plugin install "$plugin" </dev/null || echo "⚠️  Could not install plugin $plugin"
    done

# ── Custom scripts ──────────────────────────────────────────────────
echo "🔗 Creating script symlinks..."
ln -sf "$PWD/bin/update-tools" ~/.local/bin/

if [ ${#FAILED[@]} -gt 0 ]; then
    echo "⚠️  Not installed: ${FAILED[*]}"
    echo "   Re-run ./install_linux.sh to retry; it skips everything that's already installed."
fi
echo "✨ Installation complete! Please restart your terminal."
