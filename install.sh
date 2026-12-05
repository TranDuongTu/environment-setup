#!/usr/bin/env bash
set -euo pipefail

# Refuse to run as root — script invokes sudo internally where needed.
# Running the whole script under sudo deploys configs to root's HOME
# and chsh-es the wrong user.
if [ "$(id -u)" -eq 0 ]; then
  echo "Error: do not run this script as root or with sudo." >&2
  echo "Run as your normal user — the script will sudo internally for apt, /etc/shells, and /usr/local/bin." >&2
  echo "  ./install.sh" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS_DIR="$SCRIPT_DIR/configs"

# ── Helpers ───────────────────────────────────────────────────────────────────

info()  { printf '\033[1;34m[INFO]\033[0m  %s\n' "$*"; }
ok()    { printf '\033[1;32m[OK]\033[0m    %s\n' "$*"; }
warn()  { printf '\033[1;33m[WARN]\033[0m  %s\n' "$*"; }

command_exists() { command -v "$1" &>/dev/null; }

usage() {
  echo "Usage: ./install.sh [nvim|shell|agents [--claude|--opencode]|all]"
  echo "  (no argument)  Full setup: packages, all configs, fonts, plugins, fish shell, agent skills"
  echo "  nvim           Only deploy the Neovim config and sync its plugins"
  echo "  shell          Only deploy the fish + Oh My Fish configs (installs OMF if missing)"
  echo "  agents         Only copy agent/AGENTS.md (global instructions) and agent/skills/* for claude/opencode"
  echo "                 (--claude or --opencode limits it to one; default is both)"
  echo "  all            Same as no argument"
}

# ── Detect OS ─────────────────────────────────────────────────────────────────

detect_os() {
  case "$(uname -s)" in
    Linux*)  OS="linux" ;;
    Darwin*) OS="macos" ;;
    *)       echo "Unsupported OS: $(uname -s)"; exit 1 ;;
  esac
  info "Detected OS: $OS"
}

# ── Package Installation ─────────────────────────────────────────────────────

install_packages_linux() {
  local packages=(
    git curl wget unzip
    build-essential cmake
    ripgrep fzf xclip
    python3 python3-pip python3-venv
    tmux fish
  )

  local missing=()
  for pkg in "${packages[@]}"; do
    if ! dpkg -s "$pkg" &>/dev/null; then
      missing+=("$pkg")
    fi
  done

  if [ ${#missing[@]} -gt 0 ]; then
    info "Installing missing apt packages: ${missing[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y -qq "${missing[@]}"
  else
    ok "All apt packages already installed"
  fi

  # Neovim — use PPA for latest stable
  if ! command_exists nvim; then
    info "Installing Neovim via PPA..."
    sudo add-apt-repository -y ppa:neovim-ppa/unstable
    sudo apt-get update -qq
    sudo apt-get install -y -qq neovim
  else
    ok "Neovim already installed"
  fi

  # GitHub CLI
  if ! command_exists gh; then
    info "Installing GitHub CLI..."
    (type -p wget >/dev/null || sudo apt-get install wget -y) \
      && sudo mkdir -p -m 755 /etc/apt/keyrings \
      && out=$(mktemp) \
      && wget -nv -O "$out" https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      && cat "$out" | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null \
      && sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
      && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null \
      && sudo apt-get update -qq \
      && sudo apt-get install -y -qq gh
  else
    ok "GitHub CLI already installed"
  fi

  # Lazygit
  if ! command_exists lazygit; then
    info "Installing lazygit..."
    LAZYGIT_VERSION=$(curl -s "https://api.github.com/repos/jesseduffield/lazygit/releases/latest" | grep -Po '"tag_name": *"v\K[^"]*')
    curl -Lo /tmp/lazygit.tar.gz "https://github.com/jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/lazygit_${LAZYGIT_VERSION}_Linux_x86_64.tar.gz"
    tar xf /tmp/lazygit.tar.gz -C /tmp lazygit
    sudo install /tmp/lazygit /usr/local/bin/lazygit
    rm -f /tmp/lazygit /tmp/lazygit.tar.gz
  else
    ok "lazygit already installed"
  fi

  # Lazydocker
  if ! command_exists lazydocker; then
    info "Installing lazydocker..."
    LAZYDOCKER_VERSION=$(curl -s "https://api.github.com/repos/jesseduffield/lazydocker/releases/latest" | grep -Po '"tag_name": *"v\K[^"]*')
    curl -Lo /tmp/lazydocker.tar.gz "https://github.com/jesseduffield/lazydocker/releases/download/v${LAZYDOCKER_VERSION}/lazydocker_${LAZYDOCKER_VERSION}_Linux_x86_64.tar.gz"
    tar xf /tmp/lazydocker.tar.gz -C /tmp lazydocker
    sudo install /tmp/lazydocker /usr/local/bin/lazydocker
    rm -f /tmp/lazydocker /tmp/lazydocker.tar.gz
  else
    ok "lazydocker already installed"
  fi

  # Node.js (via NodeSource)
  if ! command_exists node; then
    info "Installing Node.js..."
    curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
    sudo apt-get install -y -qq nodejs
  else
    ok "Node.js already installed"
  fi

  # Ruby (required for tmuxinator)
  if ! command_exists ruby; then
    info "Installing Ruby..."
    sudo apt-get install -y -qq ruby-full
  else
    ok "Ruby already installed"
  fi

  # kubectl
  if ! command_exists kubectl; then
    info "Installing kubectl..."
    KUBECTL_VERSION=$(curl -sL https://dl.k8s.io/release/stable.txt)
    curl -sLo /tmp/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
    sudo install -o root -g root -m 0755 /tmp/kubectl /usr/local/bin/kubectl
    rm -f /tmp/kubectl
  else
    ok "kubectl already installed"
  fi

  # k9s
  if ! command_exists k9s; then
    info "Installing k9s..."
    K9S_VERSION=$(curl -s "https://api.github.com/repos/derailed/k9s/releases/latest" | grep -Po '"tag_name": *"\K[^"]*')
    curl -sLo /tmp/k9s.tar.gz "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/k9s_Linux_amd64.tar.gz"
    tar xf /tmp/k9s.tar.gz -C /tmp k9s
    sudo install /tmp/k9s /usr/local/bin/k9s
    rm -f /tmp/k9s /tmp/k9s.tar.gz
  else
    ok "k9s already installed"
  fi

  # Go
  if ! command_exists go; then
    info "Installing Go..."
    GO_VERSION=$(curl -s https://go.dev/VERSION?m=text | head -1)
    curl -Lo /tmp/go.tar.gz "https://go.dev/dl/${GO_VERSION}.linux-amd64.tar.gz"
    sudo rm -rf /usr/local/go
    sudo tar -C /usr/local -xzf /tmp/go.tar.gz
    rm -f /tmp/go.tar.gz
    export PATH="/usr/local/go/bin:$PATH"
  else
    ok "Go already installed"
  fi
}

install_packages_macos() {
  # Install Homebrew if missing
  if ! command_exists brew; then
    info "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  else
    ok "Homebrew already installed"
  fi

  local packages=(
    neovim tmux fish git gh lazygit lazydocker
    ripgrep fzf
    node go python3
    cmake
    kubectl k9s herdr
    ruby tmuxinator
  )

  info "Installing Homebrew packages..."
  for pkg in "${packages[@]}"; do
    if brew list "$pkg" &>/dev/null; then
      ok "$pkg already installed"
    else
      brew install "$pkg"
    fi
  done
}

# ── NPM Global Tools ─────────────────────────────────────────────────────────

install_npm_globals() {
  if npm list -g tree-sitter-cli &>/dev/null; then
    ok "tree-sitter-cli already installed"
  else
    info "Installing tree-sitter-cli..."
    npm install -g tree-sitter-cli
    ok "tree-sitter-cli installed"
  fi
}

# ── Copy Configs ─────────────────────────────────────────────────────────────

copy_file() {
  local src="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  # Remove a dangling symlink so cp can write a real file
  if [ -L "$dest" ] && [ ! -e "$dest" ]; then
    warn "Removing dangling symlink: $dest"
    rm "$dest"
  fi
  # Break any symlink or hardlink to the repo so writes never bleed back
  if [ -L "$dest" ] || { [ -e "$dest" ] && [ "$(ls -i "$src" | awk '{print $1}')" = "$(ls -i "$dest" | awk '{print $1}')" ]; }; then
    warn "Breaking link to repo: $dest"
    rm -f "$dest"
  fi
  if [ -f "$dest" ] && diff -q "$src" "$dest" &>/dev/null; then
    ok "Already up-to-date: $dest"
    return
  fi
  if [ -f "$dest" ]; then
    warn "Backing up: $dest -> ${dest}.bak"
    cp "$dest" "${dest}.bak"
  fi
  rm -f "$dest" && cp "$src" "$dest"
  ok "Copied: $dest"
}

copy_dir() {
  local src="$1" dest="$2"
  # Remove a dangling symlink so mkdir -p can create a real directory
  if [ -L "$dest" ] && [ ! -e "$dest" ]; then
    warn "Removing dangling symlink: $dest"
    rm "$dest"
  fi
  # If dest itself is a symlink to repo, break it
  if [ -L "$dest" ]; then
    warn "Breaking symlink dir to repo: $dest"
    rm -f "$dest"
  fi
  mkdir -p "$dest"
  # Break per-file hardlinks back to repo before any diff/copy
  local f rel destf
  while IFS= read -r -d '' f; do
    rel="${f#"$src"/}"
    destf="$dest/$rel"
    if [ -e "$destf" ] && [ ! -L "$destf" ] && [ "$(ls -i "$f" | awk '{print $1}')" = "$(ls -i "$destf" | awk '{print $1}')" ]; then
      warn "Breaking hardlink to repo: $destf"
      rm -f "$destf"
    fi
  done < <(find "$src" -type f -print0)
  if diff -rq "$src" "$dest" &>/dev/null; then
    ok "Already up-to-date: $dest"
    return
  fi
  cp -rf "$src/." "$dest/"
  ok "Copied: $src -> $dest"
}

deploy_fish_config() {
  # Fish
  copy_dir "$CONFIGS_DIR/fish" "$HOME/.config/fish"
  # Remove stale fish functions renamed in earlier versions
  for stale in _ws_big_setup.fish; do
    if [ -f "$HOME/.config/fish/functions/$stale" ]; then
      warn "Removing stale fish function: $stale"
      rm -f "$HOME/.config/fish/functions/$stale"
    fi
  done

  # Oh My Fish config
  copy_dir "$CONFIGS_DIR/omf" "$HOME/.config/omf"
}

deploy_configs() {
  info "Deploying config files..."

  # Neovim
  copy_dir "$CONFIGS_DIR/nvim" "$HOME/.config/nvim"

  # Tmux
  copy_file "$CONFIGS_DIR/tmux/.tmux.conf" "$HOME/.tmux.conf"
  # Tmux helper scripts (file-search popup, etc.)
  copy_dir "$CONFIGS_DIR/tmux/scripts" "$HOME/.config/tmux/scripts"

  # Tmuxinator workspace presets
  copy_dir "$CONFIGS_DIR/tmuxinator" "$HOME/.config/tmuxinator"
  # Remove stale presets renamed in earlier versions
  for stale in workspace.yml workspace-big-screen.yml; do
    if [ -f "$HOME/.config/tmuxinator/$stale" ]; then
      warn "Removing stale tmuxinator preset: $stale"
      rm -f "$HOME/.config/tmuxinator/$stale"
    fi
  done

  deploy_fish_config

  # WezTerm
  copy_dir "$CONFIGS_DIR/wezterm" "$HOME/.config/wezterm"

  # Ghostty
  copy_file "$CONFIGS_DIR/ghostty/config" "$HOME/.config/ghostty/config"
}

# ── tmuxinator ───────────────────────────────────────────────────────────────

install_tmuxinator() {
  if command_exists tmuxinator; then
    ok "tmuxinator already installed"
    return
  fi
  info "Installing tmuxinator..."
  if [ "$OS" = "macos" ]; then
    brew install tmuxinator
  else
    sudo gem install tmuxinator --no-document
  fi
  ok "tmuxinator installed"
}

# ── WezTerm ──────────────────────────────────────────────────────────────────

install_wezterm() {
  if [ "$OS" = "macos" ]; then
    # macOS: use the official Homebrew cask `wezterm@nightly` (per upstream
    # docs at wezterm.org/install/macos). The cask was renamed from
    # `wezterm-nightly`, so migrate if the old name is installed.
    # `wezterm` is NOT a brew formula — it only ships as a cask, which is
    # why it was removed from the packages array above.

    # 1. Migrate old cask name → new cask name if needed.
    if brew list --cask wezterm-nightly &>/dev/null; then
      info "Migrating old 'wezterm-nightly' cask → 'wezterm@nightly'..."
      brew uninstall --cask wezterm-nightly
      ok "Old cask uninstalled"
    fi

    # 2. Install the cask if missing, else upgrade. Regular `brew upgrade`
    #    will not upgrade casks that auto-update, so --greedy-latest is
    #    required to actually pull a new nightly on re-runs. Quarantine
    #    approval is inherited from the previous version automatically in
    #    Homebrew 7+ (the --no-quarantine flag was removed).
    if brew list --cask wezterm@nightly &>/dev/null; then
      info "Upgrading wezterm@nightly cask..."
      brew upgrade --cask wezterm@nightly --greedy-latest \
        && ok "wezterm@nightly upgraded" \
        || ok "wezterm@nightly already up-to-date"
    else
      info "Installing wezterm@nightly cask..."
      brew install --cask wezterm@nightly
      ok "wezterm@nightly installed"
    fi
    return
  fi

  # Linux: use the official wezterm APT nightly repo (apt.fury.io/wez).
  # Nightly builds include Wayland fixes that the last stable release
  # (Feb 2024) lacks — e.g. mutter dropping maximize state on borderless
  # windows after focus changes. Flathub only carries stable and runs in
  # a sandbox, so it is not suitable for power users (per upstream docs).
  local keyring="/usr/share/keyrings/wezterm-fury.gpg"
  local list_file="/etc/apt/sources.list.d/wezterm.list"

  # 1. Configure the APT repo (idempotent)
  if [ ! -f "$keyring" ] || [ ! -f "$list_file" ]; then
    info "Configuring wezterm APT nightly repo..."
    curl -fsSL https://apt.fury.io/wez/gpg.key \
      | sudo gpg --yes --dearmor -o "$keyring"
    echo "deb [signed-by=$keyring] https://apt.fury.io/wez/ * *" \
      | sudo tee "$list_file" >/dev/null
    sudo chmod 644 "$keyring"
    sudo apt-get update -qq
    ok "wezterm APT nightly repo configured"
  else
    ok "wezterm APT nightly repo already configured"
  fi

  # 2. Migrate away from the old standalone .deb (which installs a
  #    `wezterm` package that conflicts with `wezterm-nightly`).
  if dpkg -s wezterm &>/dev/null && ! dpkg -s wezterm-nightly &>/dev/null; then
    info "Removing old standalone wezterm package (migrating to nightly)..."
    sudo apt-get remove -y -qq wezterm
    ok "Old wezterm package removed"
  fi

  # 3. Install or upgrade wezterm-nightly. `apt-get install` is idempotent:
  #    it installs if absent, upgrades if a newer nightly is available, or
  #    no-ops (with "already the newest version") if current.
  info "Ensuring wezterm-nightly is installed and up-to-date..."
  sudo apt-get install -y -qq wezterm-nightly
  ok "wezterm-nightly installed ($(wezterm --version 2>/dev/null || echo 'version unknown'))"
}

# ── Ghostty ──────────────────────────────────────────────────────────────────

install_ghostty() {
  if [ "$OS" = "macos" ]; then
    # macOS: official Homebrew cask (`ghostty`) — repackages the signed
    # upstream .dmg (per ghostty.org/docs/install/binary).
    if brew list --cask ghostty &>/dev/null; then
      info "Upgrading ghostty cask..."
      brew upgrade --cask ghostty \
        && ok "ghostty upgraded" \
        || ok "ghostty already up-to-date"
    else
      info "Installing ghostty cask..."
      brew install --cask ghostty
      ok "ghostty installed"
    fi
    return
  fi

  # Linux: no official apt package until Ubuntu 26.04, so use the
  # community PPA (mkasberg/ghostty-ubuntu) — supports Ubuntu 24.04+ and
  # tracks the latest release (per ghostty.org/docs/install/binary).
  if ! command_exists ghostty; then
    info "Configuring ghostty PPA (mkasberg/ghostty-ubuntu)..."
    sudo add-apt-repository -y ppa:mkasberg/ghostty-ubuntu
    sudo apt-get update -qq
    ok "ghostty APT PPA configured"
  fi

  # Install/upgrade in one idempotent call (no-ops when already newest).
  info "Ensuring ghostty is installed and up-to-date..."
  sudo apt-get install -y -qq ghostty
  ok "ghostty installed ($(ghostty --version 2>/dev/null | head -1 || echo 'version unknown'))"
}

# ── Herdr ────────────────────────────────────────────────────────────────────

install_herdr() {
  if command_exists herdr; then
    ok "herdr already installed ($(herdr --version 2>/dev/null || echo 'version unknown'))"
    return
  fi
  info "Installing herdr (agent multiplexer)..."
  curl -fsSL https://herdr.dev/install.sh | sh
  ok "herdr installed"
}

# ── Plugin Managers ──────────────────────────────────────────────────────────

install_tpm() {
  local tpm_dir="$HOME/.tmux/plugins/tpm"
  if [ -d "$tpm_dir" ]; then
    ok "TPM already installed"
  else
    info "Installing TPM (Tmux Plugin Manager)..."
    git clone https://github.com/tmux-plugins/tpm "$tpm_dir"
    ok "TPM installed"
  fi
}

install_omf() {
  if [ -d "$HOME/.local/share/omf" ]; then
    ok "Oh My Fish already installed"
  else
    info "Installing Oh My Fish..."
    curl -L https://raw.githubusercontent.com/oh-my-fish/oh-my-fish/master/bin/install > /tmp/omf-install.fish
    fish /tmp/omf-install.fish --noninteractive --yes
    rm -f /tmp/omf-install.fish
    ok "Oh My Fish installed"
  fi
}

# ── Fonts ────────────────────────────────────────────────────────────────────

install_fonts() {
  local font_dir
  if [ "$OS" = "macos" ]; then
    font_dir="$HOME/Library/Fonts/JetBrainsMono"
  else
    font_dir="$HOME/.local/share/fonts/JetBrainsMono"
  fi

  if [ -d "$font_dir" ] && [ -n "$(ls -A "$font_dir" 2>/dev/null)" ]; then
    ok "JetBrainsMono Nerd Font already installed"
    return
  fi

  info "Installing JetBrainsMono Nerd Font..."
  mkdir -p "$font_dir"
  curl -Lo /tmp/JetBrainsMono.zip "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
  unzip -q /tmp/JetBrainsMono.zip -d "$font_dir"
  rm -f /tmp/JetBrainsMono.zip
  if [ "$OS" != "macos" ]; then
    fc-cache -fv >/dev/null
  fi
  ok "JetBrainsMono Nerd Font installed"
}

# ── Neovim Bootstrap ─────────────────────────────────────────────────────────

setup_nvim() {
  local lazy_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"

  if [ -d "$lazy_dir/lazy.nvim" ]; then
    # lazy.nvim exists; check if lock file changed since last sync
    local lock_file="$HOME/.config/nvim/lazy-lock.json"
    local stamp_file="$lazy_dir/.last-sync-stamp"
    if [ -f "$stamp_file" ] && [ -f "$lock_file" ] && [ "$stamp_file" -nt "$lock_file" ]; then
      ok "Neovim plugins already synced"
    else
      info "Syncing Neovim plugins..."
      nvim --headless "+Lazy! sync" +qa 2>/dev/null || true
      touch "$stamp_file"
      ok "Neovim plugins synced"
    fi
  else
    info "Bootstrapping Neovim plugins (lazy.nvim sync)..."
    nvim --headless "+Lazy! sync" +qa 2>/dev/null || true
    mkdir -p "$lazy_dir"
    touch "$lazy_dir/.last-sync-stamp"
    ok "Neovim plugins installed"
  fi

  # Tree-sitter parsers (nvim-treesitter main branch installs to site/parser)
  local data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
  if [ -f "$data/site/parser/markdown.so" ] && [ -f "$data/site/parser/markdown_inline.so" ]; then
    ok "Tree-sitter parsers already installed"
  else
    info "Installing tree-sitter parsers..."
    nvim --headless "+lua require('nvim-treesitter').install({'markdown','markdown_inline'}):wait(300000)" +qa 2>/dev/null || true
    ok "Tree-sitter parsers installed"
  fi

  # Fallback TypeScript 5 for ts_ls when a project has no local typescript
  # (mason's bundled typescript 7 has no tsserver.js)
  local ts_dir="$data/ts-fallback"
  if [ -f "$ts_dir/node_modules/typescript/lib/tsserver.js" ]; then
    ok "Fallback typescript already installed"
  elif command_exists npm; then
    info "Installing fallback typescript@5..."
    mkdir -p "$ts_dir" && npm install --prefix "$ts_dir" typescript@5 --silent || true
  fi
}

# ── Set Default Shell ────────────────────────────────────────────────────────

set_fish_default() {
  local fish_path
  fish_path="$(which fish)"

  if [ "$SHELL" = "$fish_path" ]; then
    ok "Fish is already the default shell"
    return
  fi

  # Ensure fish is in /etc/shells
  if ! grep -qx "$fish_path" /etc/shells; then
    info "Adding fish to /etc/shells..."
    echo "$fish_path" | sudo tee -a /etc/shells >/dev/null
  fi

  info "Setting fish as default shell..."
  chsh -s "$fish_path"
  ok "Default shell set to fish (will take effect on next login)"
}

# ── Agent skills ─────────────────────────────────────────────────────────────

install_agent_skills() {
  local do_claude="$1" do_opencode="$2" skill oc_dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
  # Global instructions: claude reads ~/.claude/CLAUDE.md, opencode reads ~/.config/opencode/AGENTS.md
  if [ "$do_claude" = 1 ]; then
    mkdir -p "$HOME/.claude"
    cp -f "$SCRIPT_DIR/agent/AGENTS.md" "$HOME/.claude/CLAUDE.md"
    ok "Installed ~/.claude/CLAUDE.md"
  fi
  if [ "$do_opencode" = 1 ]; then
    mkdir -p "$oc_dir"
    cp -f "$SCRIPT_DIR/agent/AGENTS.md" "$oc_dir/AGENTS.md"
    ok "Installed $oc_dir/AGENTS.md"
  fi
  for skill in "$SCRIPT_DIR"/agent/skills/*/; do
    [ -f "$skill/SKILL.md" ] || continue
    skill="${skill%/}"
    if [ "$do_claude" = 1 ]; then
      copy_dir "$skill" "$HOME/.claude/skills/$(basename "$skill")"
    fi
    if [ "$do_opencode" = 1 ]; then
      copy_dir "$skill" "$oc_dir/skills/$(basename "$skill")"
    fi
  done
}

# ── Main ─────────────────────────────────────────────────────────────────────

main() {
  local target agent_claude=0 agent_opencode=0 arg

  target="${1:-all}"
  [ "$#" -gt 0 ] && shift

  if [ "$target" = "agents" ]; then
    for arg in "$@"; do
      case "$arg" in
        --claude)   agent_claude=1 ;;
        --opencode) agent_opencode=1 ;;
        *) echo "Error: unknown option '$arg'." >&2; usage; exit 1 ;;
      esac
    done
  elif [ "$#" -gt 0 ]; then
    echo "Error: unexpected extra arguments." >&2
    usage
    exit 1
  fi
  if [ "$agent_claude" = 0 ] && [ "$agent_opencode" = 0 ]; then
    agent_claude=1
    agent_opencode=1
  fi

  case "$target" in
    all|nvim|shell|agents) ;;
    *)
      echo "Error: unknown target '$target'." >&2
      usage
      exit 1
      ;;
  esac

  echo ""
  echo "=========================================="
  echo "  Environment Setup"
  echo "=========================================="
  echo ""

  detect_os

  if [ "$target" = "agents" ]; then
    info "Mode: agents (copy agent skills only)"
    install_agent_skills "$agent_claude" "$agent_opencode"
    return
  fi

  if [ "$target" = "shell" ]; then
    info "Mode: shell (deploy fish + OMF configs only)"

    if ! command_exists fish; then
      echo "Error: fish is not installed. Run the full install first: ./install.sh" >&2
      exit 1
    fi

    deploy_fish_config
    install_omf

    echo ""
    echo "Shell setup complete — restart fish (or run: exec fish) to reload configs."
    return
  fi

  if [ "$target" = "nvim" ]; then
    info "Mode: nvim (deploy Neovim config + sync plugins only)"

    if ! command_exists nvim; then
      echo "Error: nvim is not installed. Run the full install first: ./install.sh" >&2
      exit 1
    fi

    copy_dir "$CONFIGS_DIR/nvim" "$HOME/.config/nvim"
    setup_nvim

    echo ""
    echo "Neovim setup complete — restart nvim (or run :Lazy sync) to reload configs."
    return
  fi

  info "Mode: full (packages + all configs + plugins + shell)"

  # Install packages
  if [ "$OS" = "linux" ]; then
    install_packages_linux
  else
    install_packages_macos
  fi

  # NPM global tools
  install_npm_globals

  # Deploy configs
  deploy_configs

  # Fonts
  install_fonts

  # Plugin managers
  install_tpm
  install_omf
  install_tmuxinator
  install_wezterm
  install_ghostty
  install_herdr

  # Neovim bootstrap
  setup_nvim

  # Agent skills (claude + opencode)
  install_agent_skills 1 1

  # Default shell
  set_fish_default

  echo ""
  echo "=========================================="
  echo "  Setup Complete!"
  echo "=========================================="
  echo ""
  echo "Next steps:"
  echo "  1. Set your terminal font to 'JetBrainsMono Nerd Font'"
  echo "  2. Open a new terminal (fish shell will be active)"
  echo "  3. Run: tmux"
  echo "     Then press C-b I to install tmux plugins via TPM"
  echo "  4. Run: nvim"
  echo "     lazy.nvim will auto-install all plugins on first launch"
  echo "  5. bobthefish prompt: rounded pills for git/status, unboxed path text, repo-name-only git dir, empty right prompt (see configs/fish/conf.d/theme_bobthefish.fish + configs/fish/functions overrides)"
  echo "  6. Run: ghostty (borderless + blurred, per the ghostty config)"
  echo "     or: wezterm (borderless terminal — try Ctrl+Shift+T for a new tab)"
  echo ""
}

main "$@"
