#!/bin/bash
set -e

echo "🚀 Starting Fedora setup..."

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

# ── Pre-flight ──────────────────────────────────────────────────────
if [ ! -f /etc/fedora-release ]; then
    echo "❌ This is not Fedora. Use install_linux.sh for Debian/Ubuntu or Arch."
    exit 1
fi
if [ -e /run/ostree-booted ]; then
    echo "❌ Fedora Atomic (Silverblue, Kinoite, ...) is not supported: it can't install system packages with dnf."
    exit 1
fi

IS_WSL=false
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=true

# Ghostty, VS Code and the font only on a graphical system, not in WSL or a container
# (toolbox, distrobox; their images default to graphical.target too). Override with DESKTOP=1 or DESKTOP=0
if [ -z "$DESKTOP" ]; then
    DESKTOP=0
    if [ "$IS_WSL" = false ] && [ ! -e /run/.containerenv ] && [ ! -e /.dockerenv ] &&
        [ "$(systemctl get-default 2>/dev/null)" = graphical.target ]; then
        DESKTOP=1
    fi
fi

ARCH=$(uname -m)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# Tools below install into ~/.local/bin, so the rest of this script needs it on PATH
mkdir -p ~/.local/bin
export PATH="$HOME/.local/bin:$PATH"

# ── System packages ─────────────────────────────────────────────────
echo "📦 Updating system packages..."
sudo dnf upgrade --refresh -y

# Fedora doesn't package these; each project's docs point to its COPR
echo "📦 Enabling COPR repositories..."
sudo dnf install -y 'dnf-command(copr)'
COPRS=(atim/starship lihaohong/yazi atim/lazydocker)
[ "$DESKTOP" = 1 ] && COPRS+=(scottames/ghostty)
for repo in "${COPRS[@]}"; do
    sudo dnf copr enable -y "$repo" || echo "⚠️  Could not enable COPR $repo"
done

PACKAGES=(
    # Base
    curl wget git tar unzip xz file gcc gcc-c++ make pkg-config
    # Shell
    zsh starship
    # Dev tools
    gh python3 python3-pip pipx lazygit jq golang cmake ninja-build
    # Toolchain
    clang llvm lld ruby
    # Containers & infrastructure (Podman stands in for OrbStack)
    podman podman-docker docker-compose lazydocker opentofu
    # AI
    ollama
    # Modern CLI replacements
    yazi eza bat fd-find ripgrep zoxide fzf git-delta hyperfine tokei fastfetch
    # Network
    rsync telnet
    # Media (ffmpeg-free lacks patented codecs; the full ffmpeg is in RPM Fusion)
    ffmpeg-free ImageMagick yt-dlp
)

if [ "$DESKTOP" = 1 ]; then
    echo "🖥  Desktop detected: adding Ghostty and VS Code"
    if [ ! -f /etc/yum.repos.d/vscode.repo ]; then
        sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc
        printf '%s\n' '[code]' 'name=Visual Studio Code' \
            'baseurl=https://packages.microsoft.com/yumrepos/vscode' \
            'enabled=1' 'autorefresh=1' 'type=rpm-md' 'gpgcheck=1' \
            'gpgkey=https://packages.microsoft.com/keys/microsoft.asc' |
            sudo tee /etc/yum.repos.d/vscode.repo >/dev/null
    fi
    PACKAGES+=(ghostty code fontconfig)
fi

# One unavailable package (e.g. a COPR without a build for a new Fedora release) shouldn't stop the rest
echo "📦 Installing packages..."
sudo dnf install -y --skip-unavailable "${PACKAGES[@]}"
MISSING=()
for pkg in "${PACKAGES[@]}"; do
    rpm -q --whatprovides "$pkg" &>/dev/null || MISSING+=("$pkg")
done
[ ${#MISSING[@]} -gt 0 ] && echo "⚠️  Not installed: ${MISSING[*]}"

# Create necessary directories
echo "📁 Creating config directories..."
# (no yazi dir: the whole config/yazi directory is symlinked as ~/.config/yazi)
mkdir -p ~/.config/{ghostty,opencode,bat/themes}

# ── ZSH + Oh My ZSH ────────────────────────────────────────────────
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

# Set ZSH as default shell (usermod: Fedora doesn't always ship chsh, and sudo is already unlocked)
CURRENT_SHELL=$(getent passwd "$(id -un)" | cut -d: -f7)
if [[ "$(basename "$CURRENT_SHELL")" != "zsh" ]]; then
    echo "🐚 Setting ZSH as default shell..."
    sudo usermod --shell /usr/bin/zsh "$(id -un)"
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
    NVM_VERSION=$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest | jq -r .tag_name)
    curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash
else
    echo "✅ NVM already installed"
fi
export NVM_DIR="$HOME/.nvm"
# shellcheck source=/dev/null
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
echo "📥 Installing Node.js LTS..."
nvm install --lts

# pnpm through npm: Fedora's pnpm package pulls in the system Node.js next to NVM's.
# Its install script swaps in the native binary; npm 11.20+ skips it unless allowed
if ! command -v pnpm &>/dev/null; then
    echo "📥 Installing pnpm..."
    npm install -g --allow-scripts=pnpm pnpm
else
    echo "✅ pnpm already installed"
fi

# ── Rust (rustup) ───────────────────────────────────────────────────
# .zshrc sources ~/.cargo/env, so don't let rustup modify PATH
echo "📦 Installing Rust..."
if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    echo "📥 Installing rustup..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
else
    echo "✅ rustup already installed"
fi

# ── Podman ──────────────────────────────────────────────────────────
# podman-docker prints a notice on every docker call unless this file exists
sudo mkdir -p /etc/containers
sudo touch /etc/containers/nodocker
# docker compose, lazydocker and act use the rootless API socket (podman-docker sets DOCKER_HOST)
echo "🐳 Enabling the Podman socket..."
systemctl --user enable --now podman.socket 2>/dev/null ||
    echo "⚠️  No user systemd session: run 'systemctl --user enable --now podman.socket' after logging in"

# ── Bat theme ──────────────────────────────────────────────────────
echo "🔗 Creating Bat symlinks..."
ln -sf "$PWD/config/bat/config" ~/.config/bat/
ln -sf "$PWD/config/bat/themes"/* ~/.config/bat/themes/
bat cache --build

# ── Ghostty ─────────────────────────────────────────────────────────
echo "🔗 Creating Ghostty symlinks..."
ln -sf "$PWD/config/ghostty/config" ~/.config/ghostty/
ln -sf "$PWD/config/ghostty/themes" ~/.config/ghostty/
if [ "$DESKTOP" = 1 ]; then
    if ! fc-list | grep -qi "DepartureMono Nerd Font"; then
        echo "📥 Installing DepartureMono Nerd Font..."
        FONT_DIR="$HOME/.local/share/fonts/DepartureMonoNerdFont"
        mkdir -p "$FONT_DIR"
        curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/DepartureMono.tar.xz | tar xJ -C "$FONT_DIR"
        fc-cache -f "$FONT_DIR"
    else
        echo "✅ DepartureMono Nerd Font already installed"
    fi
elif [ "$IS_WSL" = true ]; then
    echo "📝 WSL detected: skipping Ghostty. Use a terminal on the Windows side"
    echo "   and install DepartureMono Nerd Font there."
fi

# ── Starship ────────────────────────────────────────────────────────
echo "🔗 Creating Starship symlinks..."
ln -sf "$PWD/config/starship.toml" ~/.config/

# ── Yazi ────────────────────────────────────────────────────────────
echo "🔗 Creating Yazi symlinks..."
ln -sf "$PWD/config/yazi" ~/.config/

echo "📦 Installing Yazi plugins..."
if command -v ya &>/dev/null; then
    ya pkg install
fi

# ── Tools from GitHub releases (not packaged for Fedora) ────────────
echo "📦 Installing tools from GitHub releases..."

# act runs GitHub Actions locally (Fedora's "act" package is an unrelated Autodesk tool)
if ! command -v act &>/dev/null; then
    echo "📥 Installing act..."
    curl -fsSL "https://github.com/nektos/act/releases/latest/download/act_Linux_${ARCH/aarch64/arm64}.tar.gz" |
        tar xz -C ~/.local/bin act
else
    echo "✅ act already installed"
fi

if ! command -v watchexec &>/dev/null; then
    echo "📥 Installing watchexec..."
    WATCHEXEC_VERSION=$(curl -fsSL https://api.github.com/repos/watchexec/watchexec/releases/latest | jq -r .tag_name)
    WATCHEXEC_DIR="watchexec-${WATCHEXEC_VERSION#v}-${ARCH}-unknown-linux-gnu"
    curl -fsSL "https://github.com/watchexec/watchexec/releases/download/${WATCHEXEC_VERSION}/${WATCHEXEC_DIR}.tar.xz" |
        tar xJ -C "$TMP_DIR"
    install -m 755 "$TMP_DIR/$WATCHEXEC_DIR/watchexec" ~/.local/bin/
else
    echo "✅ watchexec already installed"
fi

if ! command -v websocat &>/dev/null; then
    echo "📥 Installing websocat..."
    curl -fsSLo "$TMP_DIR/websocat" "https://github.com/vi/websocat/releases/latest/download/websocat.${ARCH}-unknown-linux-musl"
    install -m 755 "$TMP_DIR/websocat" ~/.local/bin/
else
    echo "✅ websocat already installed"
fi

if ! command -v faas-cli &>/dev/null; then
    echo "📥 Installing faas-cli..."
    FAAS_ASSET=faas-cli
    [ "$ARCH" = aarch64 ] && FAAS_ASSET=faas-cli-arm64
    curl -fsSLo "$TMP_DIR/faas-cli" "https://github.com/openfaas/faas-cli/releases/latest/download/${FAAS_ASSET}"
    install -m 755 "$TMP_DIR/faas-cli" ~/.local/bin/
else
    echo "✅ faas-cli already installed"
fi

# rustsec/rustsec releases several crates, so "latest" isn't necessarily cargo-audit
if ! command -v cargo-audit &>/dev/null; then
    echo "📥 Installing cargo-audit..."
    CARGO_AUDIT_TAG=$(curl -fsSL "https://api.github.com/repos/rustsec/rustsec/releases?per_page=50" |
        jq -r '[.[].tag_name | select(startswith("cargo-audit/"))][0]')
    curl -fsSL "https://github.com/rustsec/rustsec/releases/download/${CARGO_AUDIT_TAG}/cargo-audit-${ARCH}-unknown-linux-gnu-${CARGO_AUDIT_TAG#cargo-audit/}.tgz" |
        tar xz -C "$TMP_DIR"
    install -m 755 "$TMP_DIR"/cargo-audit-*/cargo-audit ~/.local/bin/
else
    echo "✅ cargo-audit already installed"
fi

# ── OpenCode ────────────────────────────────────────────────────────
echo "📦 Installing OpenCode..."
# (its installer puts it in ~/.opencode/bin, which is only on PATH through .zshrc)
if ! command -v opencode &>/dev/null && [ ! -x "$HOME/.opencode/bin/opencode" ]; then
    echo "📥 Installing OpenCode..."
    # ~/.zshrc is a symlink into this repo; it already adds ~/.opencode/bin to PATH
    curl -fsSL https://opencode.ai/install | bash -s -- --no-modify-path
else
    echo "✅ OpenCode already installed"
fi
echo "🔗 Creating OpenCode config symlinks..."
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

echo "✨ Installation complete! Log out and back in so ZSH becomes your login shell."
