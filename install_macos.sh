#!/bin/bash
set -e

echo "🚀 Starting macOS setup..."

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

# Pre-flight: Xcode Command Line Tools
if ! xcode-select -p &>/dev/null; then
    echo "📥 Installing Xcode Command Line Tools..."
    xcode-select --install
    echo "⏳ Please complete the Xcode CLT installation, then re-run this script."
    exit 1
fi

# Check for Homebrew and install if not present
if ! command -v brew &> /dev/null; then
    echo "🍺 Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

    # Add Homebrew to PATH for Apple Silicon Macs
    if [[ $(uname -m) == 'arm64' ]]; then
        echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> $HOME/.zprofile
        eval "$(/opt/homebrew/bin/brew shellenv)"
    fi
else
    echo "🍺 Homebrew already installed, updating..."
    brew update
fi

# OpenCode v2 conflicts with the v1 formula: both install an opencode binary
if brew list anomalyco/tap/opencode &>/dev/null; then
    echo "🔄 Uninstalling OpenCode v1 so the Brewfile can install v2..."
    brew uninstall anomalyco/tap/opencode
fi

# Install Homebrew packages from Brewfile
echo "📦 Installing Homebrew packages..."
# Don't abort on one failed entry (e.g. an app already installed outside Homebrew)
brew bundle --file="$PWD/Brewfile" || echo "⚠️  Some Brewfile entries failed (see above), continuing..."

# Create necessary directories
echo "📁 Creating config directories..."
# (no yazi dir: the whole config/yazi directory is symlinked as ~/.config/yazi)
mkdir -p ~/.config/{ghostty,opencode,bat/themes}
mkdir -p ~/.local/bin
# Claude Code installs into ~/.local/bin and is used later in this script
export PATH="$HOME/.local/bin:$PATH"

# Install and configure ZSH + Oh My ZSH
echo "📦 Installing Oh My ZSH..."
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
    # Ensure Homebrew zsh is in /etc/shells (required by chsh)
    if ! grep -qxF "$ZSH_PATH" /etc/shells; then
        echo "📝 Adding $ZSH_PATH to /etc/shells..."
        echo "$ZSH_PATH" | sudo tee -a /etc/shells >/dev/null
    fi
    echo "🐚 Setting ZSH as default shell..."
    chsh -s "$ZSH_PATH"
else
    echo "✅ ZSH is already the default shell"
fi

echo "🔗 Creating ZSH symlinks..."
backup_if_exists ~/.zshrc
backup_if_exists ~/.zprofile
ln -sf $PWD/config/zsh/.zshrc ~/
ln -sf $PWD/config/zsh/.zprofile ~/

# Install NVM + Node.js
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

# Install Rust via rustup (.zshrc sources ~/.cargo/env, so don't modify PATH)
echo "📦 Installing Rust..."
if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    echo "📥 Installing rustup..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
else
    echo "✅ rustup already installed"
fi

# Python, pipx and GH CLI are installed via Brewfile

# Bat is installed via Brewfile
echo "🔗 Creating Bat symlinks..."
ln -sf $PWD/config/bat/config ~/.config/bat/
ln -sf $PWD/config/bat/themes/* ~/.config/bat/themes/
bat cache --build

# Ghostty is installed via Brewfile
echo "🔗 Creating Ghostty symlinks..."
ln -sf $PWD/config/ghostty/config ~/.config/ghostty/
ln -sf $PWD/config/ghostty/themes ~/.config/ghostty/

# Starship is installed via Brewfile
echo "🔗 Creating Starship symlinks..."
ln -sf $PWD/config/starship.toml ~/.config/

# Yazi is installed via Brewfile
echo "🔗 Creating Yazi symlinks..."
ln -sf $PWD/config/yazi ~/.config/

# Install Yazi plugins
echo "📦 Installing Yazi plugins..."
if command -v ya &>/dev/null; then
    ya pkg install
fi

# OpenCode is installed via Brewfile
echo "🔗 Creating OpenCode config symlinks..."
mkdir -p ~/.config/opencode
ln -sf $PWD/config/opencode/opencode.json ~/.config/opencode/
ln -sf $PWD/config/opencode/tui.json ~/.config/opencode/

# Git config
echo "🔗 Creating Git config symlinks..."
backup_if_exists ~/.gitconfig
ln -sf $PWD/config/git/.gitconfig ~/
ln -sf $PWD/config/git/.gitignore_global ~/

# Claude Code (native installer; it keeps itself up to date)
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

# Set up custom scripts
echo "🔗 Creating script symlinks..."
ln -sf $PWD/bin/update-tools ~/.local/bin/

echo "✨ Installation complete! Please restart your terminal."
