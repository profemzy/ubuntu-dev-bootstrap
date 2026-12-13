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

cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        log_error "Lazygit installation failed. Check the error above."
    fi
    exit $exit_code
}

trap cleanup EXIT

command_exists() {
    command -v "$1" &>/dev/null
}

echo "Installing Lazygit..."
echo ""

if command_exists lazygit; then
    log_success "Lazygit is already installed"
else
    case "$(uname -m)" in
        x86_64|amd64) LAZYGIT_ARCH="x86_64" ;;
        aarch64|arm64) LAZYGIT_ARCH="arm64" ;;
        *)
            log_error "Unsupported architecture for Lazygit binary: $(uname -m)"
            exit 1
            ;;
    esac

    log_info "Fetching latest Lazygit version..."
    LAZYGIT_VERSION="$(curl -fsSL https://api.github.com/repos/jesseduffield/lazygit/releases/latest 2>/dev/null | grep '"tag_name"' | cut -d'"' -f4 || true)"
    if [ -z "$LAZYGIT_VERSION" ]; then
        log_error "Failed to get Lazygit version"
        exit 1
    fi

    LAZYGIT_TMP_DIR="$(mktemp -d /tmp/lazygit-XXXXXX)"
    LAZYGIT_TAR="lazygit_${LAZYGIT_VERSION#v}_Linux_${LAZYGIT_ARCH}.tar.gz"
    log_info "Downloading Lazygit ${LAZYGIT_VERSION} (${LAZYGIT_ARCH})..."
    if curl -fsSL -o "${LAZYGIT_TMP_DIR}/${LAZYGIT_TAR}" "https://github.com/jesseduffield/lazygit/releases/download/${LAZYGIT_VERSION}/${LAZYGIT_TAR}" \
        && tar -xzf "${LAZYGIT_TMP_DIR}/${LAZYGIT_TAR}" -C "$LAZYGIT_TMP_DIR" \
        && sudo install -m 0755 "${LAZYGIT_TMP_DIR}/lazygit" /usr/local/bin/lazygit; then
        rm -rf "$LAZYGIT_TMP_DIR"
        log_success "Lazygit ${LAZYGIT_VERSION} installed successfully"
    else
        rm -rf "$LAZYGIT_TMP_DIR"
        log_error "Failed to install Lazygit"
        exit 1
    fi
fi

echo ""
echo "Lazygit installation complete!"
command_exists lazygit && log_info "Lazygit $(lazygit --version 2>/dev/null | head -1 || echo '')"
