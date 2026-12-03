# Dotfiles

My personal dotfiles for macOS and Linux development environments.

## What's Inside

- **ZSH**: Shell configuration with Oh My ZSH and Starship prompt
- **Ghostty**: Terminal emulator (Catppuccin Mocha theme)
- **Starship**: Cross-shell prompt configuration
- **Yazi**: Terminal file manager
- **NVM**: Node.js version management with auto-switching
- **rustup**: Rust toolchain management
- **lazygit**: Terminal UI for git
- **git-delta**: Syntax-highlighted, side-by-side diffs
- **bat**: Syntax-highlighted `cat` (Catppuccin Mocha theme)
- **OpenCode v2**: Open source AI coding agent (Catppuccin theme). macOS installs
  the `anomalyco/tap/opencode-v2` formula, Linux uses the v2 install script
- **Claude Code**: Settings, plugins and own skills (see below)

Git uses VS Code (`code --wait`) as its editor.

## CLI Tools

| Tool        | Replaces / Purpose           |
| ----------- | ---------------------------- |
| `eza`       | `ls` with git status & icons |
| `bat`       | `cat` with syntax highlight  |
| `fd`        | `find` (faster)              |
| `ripgrep`   | `grep` (faster)              |
| `fzf`       | Fuzzy finder                 |
| `zoxide`    | `cd` with frecency           |
| `git-delta` | Git diff pager               |
| `jq`        | JSON processor               |
| `lazygit`   | Terminal git UI              |
| `hyperfine` | Benchmarking                 |
| `tokei`     | Code statistics              |
| `watchexec` | File watcher                 |
| `xcbeautify`| Xcode build output (macOS)   |
| `opencode`  | AI coding agent (terminal)   |

## Installation

Clone the repository and run the installer:

```bash
git clone https://github.com/jeroenvanwissen/.dotfiles.git
cd .dotfiles

# macOS
./install_macos.sh

# Fedora Workstation / Server (dnf; not Atomic editions)
./install_fedora.sh

# Linux (Debian/Ubuntu, Arch; hands off to install_fedora.sh on Fedora)
./install_linux.sh
```

The Fedora installer mirrors the Brewfile with native packages, adding COPR
repos for starship, yazi, lazydocker and Ghostty and taking act, watchexec,
websocat, faas-cli and cargo-audit from GitHub releases. Podman with
`podman-docker` stands in for OrbStack. Ghostty, VS Code and the
DepartureMono Nerd Font are installed only on a graphical system; force this
with `DESKTOP=1 ./install_fedora.sh` or skip it with `DESKTOP=0`.

## Updating

Keep all tools up to date with a single command:

```bash
update-tools
```

## Claude Code

The installers install Claude Code and link its config from `config/claude/`:

- `settings.json` → `~/.claude/settings.json`. Plugins and their marketplaces
  are declared here (`enabledPlugins`, `extraKnownMarketplaces`) and installed
  by the installer, so a new machine gets the same plugins.
- `skills/<name>/` → `~/.claude/skills/<name>/`. opencode reads these too.

Only the files above are versioned. Credentials, `~/.claude.json`, history,
project transcripts and plugin caches stay local. A skill created directly in
`~/.claude/skills/` is not versioned until it is moved into
`config/claude/skills/` and linked back.

Check the skill pack with:

```bash
python3 config/claude/scripts/validate_pack.py
```

## Cleaning Up Old Tools

Machines set up from older versions of these dotfiles may still have Kitty,
Helix, tmux, Fish, fnm, Midnight Commander or OpenCode v1 installed. Remove them
and their leftover configs with:

```bash
./cleanup_old_tools.sh
```

## Custom Scripts

Scripts in `bin/` are symlinked to `~/.local/bin/`:

- `update-tools` — Update all installed tools

## Shell Aliases

The shell config includes aliases for common workflows:

- **Git**: `gs`, `ga`, `gc`, `gp`, `gd`, `gco`, `gsw`, `gpr`, ...
- **Node.js**: `ni` (install), `nr` (run), `nd` (dev), `nb` (build), `nt` (test)
- **pnpm**: `pi`, `pr`, `pd`, `pb`, `pt` (when available)
- **Cargo**: `cr` (run), `cb` (build), `ct` (test), `cc` (check), `ccl` (clippy)
- **Swift**: `sb` (build), `sr` (run), `st` (test)
- **Docker**: `dc`, `dcu`, `dcd`, `dcl`
- **OpenCode**: `oc` (opencode)
- **Utilities**: `lg` (lazygit), `ports`, `myip`
