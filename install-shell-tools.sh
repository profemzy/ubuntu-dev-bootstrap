#!/bin/bash

set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.local/share/mise/shims:/usr/local/go/bin:$PATH"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "[INFO] $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }
log_warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }

# Track failures
declare -a FAILED_PACKAGES=()

cleanup() {
    local exit_code=$?
    if [ ${#FAILED_PACKAGES[@]} -gt 0 ]; then
        echo ""
        log_warning "Some packages failed to install:"
        printf '  - %s\n' "${FAILED_PACKAGES[@]}"
        exit_code=1
    fi
    if [ $exit_code -ne 0 ]; then
        log_error "Shell tools installation encountered errors."
    fi
    exit $exit_code
}

trap cleanup EXIT

is_wsl_env() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] || grep -qiE 'microsoft|wsl' "${WSL_PROC_VERSION_FILE:-/proc/version}" 2>/dev/null
}

WSL_MODE=false
WSL_SET=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --wsl)
            WSL_MODE=true
            WSL_SET=true
            shift
            ;;
        --no-wsl)
            WSL_MODE=false
            WSL_SET=true
            shift
            ;;
        *)
            log_error "Unknown option: $1"
            exit 1
            ;;
    esac
done

if [ "$WSL_SET" = false ] && is_wsl_env; then
    WSL_MODE=true
fi

echo "Installing shell tools..."
echo ""

# Function to check if a command exists
command_exists() {
    command -v "$1" &>/dev/null
}

font_installed() {
    command_exists fc-list && grep -Eiq 'JetBrainsMono.*Nerd|Nerd.*JetBrainsMono' < <(fc-list 2>/dev/null)
}

detect_fzf_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) echo "" ;;
    esac
}

# ============================================================================
# JetBrainsMono Nerd Font - Required for starship prompt icons
# ============================================================================
echo "[1/4] JetBrainsMono Nerd Font"
if font_installed; then
    log_success "JetBrainsMono Nerd Font is already installed"
else
    if [ "$WSL_MODE" = true ]; then
        missing_pkgs=()
        command_exists fc-list || missing_pkgs+=("fontconfig")
        command_exists xz || missing_pkgs+=("xz-utils")
        if [ ${#missing_pkgs[@]} -gt 0 ]; then
            log_info "Installing WSL font prerequisites: ${missing_pkgs[*]}..."
            sudo apt update && sudo apt install -y "${missing_pkgs[@]}" || log_warning "Could not install ${missing_pkgs[*]}"
        fi
    fi
    log_info "Installing JetBrainsMono Nerd Font..."
    FONT_DIR="$HOME/.local/share/fonts"
    mkdir -p "$FONT_DIR"
    FONT_TMP="$(mktemp /tmp/JetBrainsMono-XXXXXX.tar.xz)"

    if curl -fsSL -o "$FONT_TMP" "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz" && tar -xf "$FONT_TMP" -C "$FONT_DIR"; then
        rm -f "$FONT_TMP"
        if command_exists fc-cache; then
            fc-cache -f
        fi
        log_success "JetBrainsMono Nerd Font installed successfully"
        log_warning "Remember to set your terminal font to 'JetBrainsMono Nerd Font'"
    else
        rm -f "$FONT_TMP"
        log_error "Failed to install JetBrainsMono Nerd Font"
        FAILED_PACKAGES+=("JetBrainsMono Nerd Font")
    fi
fi

# ============================================================================
# starship - Cross-shell prompt
# ============================================================================
echo ""
echo "[2/4] starship - Cross-shell prompt"
if command_exists starship; then
    log_success "starship is already installed"
else
    log_info "Installing starship..."
    if curl -sS https://starship.rs/install.sh | sh -s -- -y; then
        log_success "starship installed successfully"
    else
        log_error "Failed to install starship"
        FAILED_PACKAGES+=("starship")
    fi
fi

# ============================================================================
# zoxide - Smarter cd command
# ============================================================================
echo ""
echo "[3/4] zoxide - Smarter cd command"
if command_exists zoxide; then
    log_success "zoxide is already installed"
else
    log_info "Installing zoxide..."
    if curl -sS https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | bash; then
        log_success "zoxide installed successfully"
    else
        log_error "Failed to install zoxide"
        FAILED_PACKAGES+=("zoxide")
    fi
fi

# ============================================================================
# fzf - Fuzzy finder (install from GitHub for latest version with --zsh support)
# ============================================================================
echo ""
echo "[4/4] fzf - Fuzzy finder"

# Check if fzf exists and supports --zsh flag (requires 0.48+)
fzf_needs_upgrade() {
    if ! command_exists fzf; then
        return 0  # needs install
    fi
    # Check if --zsh is supported
    if fzf --zsh &>/dev/null; then
        return 1  # no upgrade needed
    else
        return 0  # needs upgrade
    fi
}

if ! fzf_needs_upgrade; then
    log_success "fzf is already installed (with --zsh support)"
else
    if command_exists fzf; then
        log_warning "fzf installed but outdated (missing --zsh support), upgrading..."
        # Remove old apt version if present
        sudo apt remove -y fzf 2>/dev/null || true
    fi
    log_info "Installing fzf from GitHub (latest version)..."
    FZF_ARCH="$(detect_fzf_arch)"
    FZF_VERSION="$(curl -fsSL https://api.github.com/repos/junegunn/fzf/releases/latest 2>/dev/null | grep '"tag_name"' | cut -d'"' -f4 || true)"
    if [ -z "$FZF_ARCH" ]; then
        log_error "Unsupported architecture for fzf binary: $(uname -m)"
        FAILED_PACKAGES+=("fzf")
    elif [ -n "$FZF_VERSION" ]; then
        FZF_TMP_DIR="$(mktemp -d /tmp/fzf-XXXXXX)"
        FZF_TAR="fzf-${FZF_VERSION#v}-linux_${FZF_ARCH}.tar.gz"
        if curl -fsSL -o "${FZF_TMP_DIR}/${FZF_TAR}" "https://github.com/junegunn/fzf/releases/download/${FZF_VERSION}/${FZF_TAR}" \
            && tar -xzf "${FZF_TMP_DIR}/${FZF_TAR}" -C "$FZF_TMP_DIR" \
            && sudo install -m 0755 "${FZF_TMP_DIR}/fzf" /usr/local/bin/fzf; then
            log_success "fzf ${FZF_VERSION} installed successfully"
        else
            log_error "Failed to install fzf"
            FAILED_PACKAGES+=("fzf")
        fi
        rm -rf "$FZF_TMP_DIR"
    else
        log_error "Failed to get fzf version"
        FAILED_PACKAGES+=("fzf")
    fi
fi

# ============================================================================
# WSL browser opener (xdg-open) - enables browser OAuth for CLI tools on WSL
# ============================================================================
if [ "$WSL_MODE" = true ]; then
    echo ""
    echo "[WSL] xdg-open - Windows browser helper"
    if command_exists xdg-open; then
        log_success "xdg-open is already available ($(command -v xdg-open))"
    else
        log_info "Installing WSL xdg-open helper to $HOME/.local/bin/xdg-open..."
        mkdir -p "$HOME/.local/bin"
        if cat > "$HOME/.local/bin/xdg-open" <<'EOF'
#!/usr/bin/env bash
# WSL xdg-open wrapper - opens URLs and files in the Windows host browser/handler
set -euo pipefail

if [ $# -lt 1 ]; then
    echo "Usage: xdg-open <url-or-file>" >&2
    exit 1
fi

target="$1"

# Convert existing local Linux paths to Windows paths when wslpath is available
if [[ "$target" != *"://"* ]] && [ -e "$target" ] && command -v wslpath &>/dev/null; then
    target="$(wslpath -w "$target")"
fi

if command -v wslview &>/dev/null; then
    exec wslview "$target"
fi

# Prefer PowerShell Start-Process via WSLENV (/w: WSL -> Win32) to safely preserve &, ?, =, quotes, and long OAuth URLs
ps_bin=""
if command -v powershell.exe &>/dev/null; then
    ps_bin="powershell.exe"
elif [ -x /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe ]; then
    ps_bin="/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
fi

if [ -n "$ps_bin" ]; then
    WSL_OPEN_TARGET="$target" WSLENV="${WSLENV:+${WSLENV}:}WSL_OPEN_TARGET/w" \
        "$ps_bin" -NoProfile -NonInteractive -InputFormat None \
        -Command 'Start-Process -FilePath $env:WSL_OPEN_TARGET' </dev/null
    exit $?
fi

# Fallback to explorer.exe (returns exit code 1 even on success)
explorer_bin=""
if command -v explorer.exe &>/dev/null; then
    explorer_bin="explorer.exe"
elif [ -x /mnt/c/Windows/explorer.exe ]; then
    explorer_bin="/mnt/c/Windows/explorer.exe"
fi

if [ -n "$explorer_bin" ]; then
    "$explorer_bin" "$target" </dev/null || true
    exit 0
fi

echo "xdg-open (WSL): could not find wslview, powershell.exe, or explorer.exe" >&2
exit 1
EOF
        then
            chmod +x "$HOME/.local/bin/xdg-open"
            log_success "WSL xdg-open helper installed to $HOME/.local/bin/xdg-open"
        else
            log_error "Failed to install WSL xdg-open helper"
            FAILED_PACKAGES+=("xdg-open (WSL)")
        fi
    fi
fi

# ============================================================================
# WSL Chrome DevTools bridge - keeps ~/.config/google-chrome/DevToolsActivePort
# synced as a regular file for /browser (chrome-devtools-mcp uses O_NOFOLLOW)
# ============================================================================
if [ "$WSL_MODE" = true ]; then
    echo ""
    echo "[WSL] wsl-sync-chrome-devtools - Windows Chrome DevTools bridge"
    CHROME_SYNC_BIN="$HOME/.local/bin/wsl-sync-chrome-devtools"
    CHROME_SYNC_UNIT="$HOME/.config/systemd/user/wsl-chrome-devtools-sync.service"

    if [ -x "$CHROME_SYNC_BIN" ]; then
        log_success "wsl-sync-chrome-devtools is already installed ($CHROME_SYNC_BIN)"
    else
        log_info "Installing WSL Chrome DevTools sync helper to $CHROME_SYNC_BIN..."
        mkdir -p "$HOME/.local/bin"
        if cat > "$CHROME_SYNC_BIN" <<'EOF'
#!/usr/bin/env bash
# Sync Windows Chrome DevToolsActivePort to ~/.config/google-chrome/DevToolsActivePort
# as a regular file (chrome-devtools-mcp opens it with O_NOFOLLOW and rejects symlinks).
set -euo pipefail

DST_DIR="${WSL_CHROME_DEVTOOLS_DST_DIR:-$HOME/.config/google-chrome}"
DST_FILE="${DST_DIR}/DevToolsActivePort"
POLL_INTERVAL="${WSL_CHROME_DEVTOOLS_INTERVAL:-2}"

resolve_src() {
    if [ -n "${WSL_CHROME_DEVTOOLS_SRC:-}" ]; then
        printf '%s\n' "$WSL_CHROME_DEVTOOLS_SRC"
        return 0
    fi

    local win_local=""
    local cmd_bin=""
    if command -v cmd.exe &>/dev/null; then
        cmd_bin="cmd.exe"
    elif [ -x /mnt/c/Windows/System32/cmd.exe ]; then
        cmd_bin="/mnt/c/Windows/System32/cmd.exe"
    fi

    if [ -n "$cmd_bin" ] && command -v wslpath &>/dev/null; then
        local raw=""
        raw="$("$cmd_bin" /c "echo %LOCALAPPDATA%" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 || true)"
        if [ -n "$raw" ] && [[ "$raw" != *"%LOCALAPPDATA%"* ]]; then
            win_local="$(wslpath -u "$raw" 2>/dev/null || true)"
        fi
    fi

    if [ -n "$win_local" ]; then
        printf '%s/Google/Chrome/User Data/DevToolsActivePort\n' "$win_local"
        return 0
    fi

    # Fallback: pick the newest DevToolsActivePort across Windows user profiles
    local best=""
    local candidate=""
    for candidate in /mnt/c/Users/*/AppData/Local/Google/Chrome/"User Data"/DevToolsActivePort; do
        if [ -f "$candidate" ]; then
            if [ -z "$best" ] || [ "$candidate" -nt "$best" ]; then
                best="$candidate"
            fi
        fi
    done

    if [ -n "$best" ]; then
        printf '%s\n' "$best"
        return 0
    fi

    return 1
}

LAST_STATE=""

sync_once() {
    local src="$1"
    if [ ! -f "$src" ]; then
        if [ -e "$DST_FILE" ] || [ -L "$DST_FILE" ]; then
            rm -f "$DST_FILE"
            if [ "$LAST_STATE" != "absent" ]; then
                echo "Removed stale $DST_FILE (Windows Chrome remote debugging inactive)"
                LAST_STATE="absent"
            fi
        fi
        return 0
    fi

    local raw=""
    IFS= read -r -d '' raw < "$src" || true
    local content="${raw//$'\r'/}"
    if [ -z "$content" ]; then
        return 0
    fi

    # Fast path: regular file already matches source content (zero forks, zero writes)
    if [ -f "$DST_FILE" ] && [ ! -L "$DST_FILE" ]; then
        local existing=""
        IFS= read -r -d '' existing < "$DST_FILE" || true
        if [ "$content" = "$existing" ]; then
            LAST_STATE="synced"
            return 0
        fi
    fi

    mkdir -p "$DST_DIR"
    local tmp=""
    tmp="$(mktemp "${DST_DIR}/.DevToolsActivePort.XXXXXX")"
    chmod 600 "$tmp"
    printf '%s' "$content" > "$tmp"
    mv -f "$tmp" "$DST_FILE"
    LAST_STATE="synced"
    local port="${content%%$'\n'*}"
    echo "Synced $DST_FILE (port ${port})"
}

main() {
    local watch_mode=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --watch)
                watch_mode=true
                shift
                ;;
            -h|--help)
                echo "Usage: $(basename "$0") [--watch]"
                exit 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                exit 1
                ;;
        esac
    done

    local src=""
    src="$(resolve_src || true)"

    if [ "$watch_mode" = false ]; then
        if [ -n "$src" ]; then
            sync_once "$src"
        fi
        exit 0
    fi

    trap 'exit 0' TERM INT
    while true; do
        if [ -z "$src" ]; then
            src="$(resolve_src || true)"
        fi
        if [ -n "$src" ]; then
            sync_once "$src"
        fi
        sleep "$POLL_INTERVAL"
    done
}

main "$@"
EOF
        then
            chmod +x "$CHROME_SYNC_BIN"
            log_success "wsl-sync-chrome-devtools installed to $CHROME_SYNC_BIN"
        else
            log_error "Failed to install wsl-sync-chrome-devtools"
            FAILED_PACKAGES+=("wsl-sync-chrome-devtools (WSL)")
        fi
    fi

    if [ -x "$CHROME_SYNC_BIN" ]; then
        mkdir -p "$(dirname "$CHROME_SYNC_UNIT")"
        if [ ! -f "$CHROME_SYNC_UNIT" ]; then
            if cat > "$CHROME_SYNC_UNIT" <<EOF
[Unit]
Description=Sync Windows Chrome DevToolsActivePort for WSL browser automation

[Service]
Type=simple
ExecStart=${CHROME_SYNC_BIN} --watch
Restart=on-failure
RestartSec=5
Nice=10
MemoryMax=32M

[Install]
WantedBy=default.target
EOF
            then
                log_success "Installed systemd user unit $CHROME_SYNC_UNIT"
            else
                log_warning "Could not write systemd user unit $CHROME_SYNC_UNIT"
            fi
        fi

        # Run an immediate one-shot sync
        "$CHROME_SYNC_BIN" || true

        # Enable and start the background sync service when systemd user session is running
        if command_exists systemctl && systemctl --user is-system-running &>/dev/null; then
            if systemctl --user daemon-reload && systemctl --user enable --now wsl-chrome-devtools-sync.service; then
                log_success "wsl-chrome-devtools-sync.service enabled and running"
            else
                log_warning "Could not enable wsl-chrome-devtools-sync.service"
            fi
        else
            log_info "systemd user session not active; run 'wsl-sync-chrome-devtools' manually or enable systemd in /etc/wsl.conf"
        fi
    fi
fi

# ============================================================================
# Summary
# ============================================================================
echo ""
echo "==================================="
echo "Shell tools installation complete!"
echo "==================================="
echo ""
echo "Installed tools:"
command_exists starship && echo "  - starship $(starship --version 2>/dev/null | head -1 || echo '')"
command_exists zoxide && echo "  - zoxide $(zoxide --version 2>/dev/null || echo '')"
command_exists fzf && echo "  - fzf $(fzf --version 2>/dev/null || echo '')"
font_installed && echo "  - JetBrainsMono Nerd Font"
if [ "$WSL_MODE" = true ]; then
    command_exists xdg-open && echo "  - xdg-open ($(command -v xdg-open))"
    command_exists wsl-sync-chrome-devtools && echo "  - wsl-sync-chrome-devtools ($(command -v wsl-sync-chrome-devtools))"
fi
echo ""
echo "Next steps:"
if [ "$WSL_MODE" = true ]; then
    echo "  - On Windows (for Windows Terminal), install JetBrainsMono Nerd Font:"
    echo "      winget install DEVCOM.JetBrainsMonoNerdFont"
    echo "  - Set your Windows Terminal Ubuntu profile font to 'JetBrainsMono Nerd Font'"
    echo "  - For agent browser automation (/browser) with Windows Chrome:"
    echo "      1. Enable networkingMode=mirrored in %USERPROFILE%\\.wslconfig"
    echo "      2. In Chrome, open chrome://inspect/#remote-debugging and enable remote debugging"
else
    echo "  - Set your terminal font to 'JetBrainsMono Nerd Font' or 'JetBrainsMono NF'"
fi
echo "  - Restart your terminal for changes to take effect"
