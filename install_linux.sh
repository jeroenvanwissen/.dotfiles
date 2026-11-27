#!/bin/bash
set -e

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
elif command -v dnf &>/dev/null; then
    PKG_MANAGER="dnf"
    pkg_update()  { sudo dnf upgrade --refresh -y; }
    pkg_install() { sudo dnf install -y "$@"; }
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
    dnf)
        pkg_install \
            curl wget git gcc gcc-c++ make pkg-config \
            python3 python3-pip pipx \
            fzf bat fd-find ripgrep unzip jq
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
    NVM_VERSION=$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest | grep '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/')
    curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash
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
        dnf)
            sudo dnf install -y 'dnf-command(config-manager)'
            sudo dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo
            sudo dnf install -y gh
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
    curl -sS https://starship.rs/install.sh | sh -s -- -y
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
        dnf)
            sudo dnf install -y eza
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
    curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh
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
            YAZI_DIR="yazi-$(uname -m)-unknown-linux-gnu"
            curl -fsSLo /tmp/yazi.zip "https://github.com/sxyazi/yazi/releases/latest/download/${YAZI_DIR}.zip"
            unzip -qo /tmp/yazi.zip -d /tmp
            install -m 755 "/tmp/${YAZI_DIR}/yazi" "/tmp/${YAZI_DIR}/ya" ~/.local/bin/
            rm -rf /tmp/yazi.zip "/tmp/${YAZI_DIR}"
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
            DELTA_VERSION=$(curl -fsSL https://api.github.com/repos/dandavison/delta/releases/latest | grep '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/')
            DELTA_DIR="delta-${DELTA_VERSION}-$(uname -m)-unknown-linux-gnu"
            curl -fsSL "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/${DELTA_DIR}.tar.gz" | tar xz -C /tmp
            install -m 755 "/tmp/${DELTA_DIR}/delta" ~/.local/bin/
            rm -rf "/tmp/${DELTA_DIR}"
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
            LAZYGIT_VERSION=$(curl -fsSL "https://api.github.com/repos/jesseduffield/lazygit/releases/latest" | grep -Po '"tag_name": "v\K[^"]*')
            ARCH=$(uname -m)
            case "$ARCH" in
                x86_64)  LG_ARCH="x86_64" ;;
                aarch64) LG_ARCH="arm64" ;;
                *)       LG_ARCH="$ARCH" ;;
            esac
            curl -Lo /tmp/lazygit.tar.gz "https://github.com/jesseduffield/lazygit/releases/latest/download/lazygit_${LAZYGIT_VERSION}_Linux_${LG_ARCH}.tar.gz"
            tar xf /tmp/lazygit.tar.gz -C ~/.local/bin lazygit
            rm /tmp/lazygit.tar.gz
            ;;
    esac
else
    echo "✅ lazygit already installed"
fi

# ── OpenCode v2 ─────────────────────────────────────────────────────
echo "📦 Installing OpenCode v2..."
# v1 prints "1.x.y", v2 prints "opencode v2.x.y"; a v1 install is replaced in place
OPENCODE_BIN="$(command -v opencode || echo "$HOME/.opencode/bin/opencode")"
opencode_version="$("$OPENCODE_BIN" --version 2>/dev/null | awk '{print $NF}')"
opencode_version="${opencode_version#v}"
if [[ "$opencode_version" =~ ^([0-9]+)\. ]] && (( BASH_REMATCH[1] >= 2 )); then
    echo "✅ OpenCode $opencode_version already installed"
else
    echo "📥 Installing OpenCode v2${opencode_version:+ (replacing $opencode_version)}..."
    # ~/.zshrc is a symlink into this repo; it already adds ~/.opencode/bin to PATH
    curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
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
    curl -fsSL https://claude.ai/install.sh | bash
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

echo "✨ Installation complete! Please restart your terminal."
