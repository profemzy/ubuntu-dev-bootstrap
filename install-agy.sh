#!/bin/bash

set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.local/share/mise/shims:/usr/local/go/bin:$PATH"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

log_info() { echo -e "[INFO] $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }

cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        log_error "Antigravity CLI (agy) installation failed. Check the error above."
    fi
    exit $exit_code
}

trap cleanup EXIT

# Install Google Antigravity CLI (agy)
if command -v agy &>/dev/null; then
    log_success "Antigravity CLI (agy) is already installed"
    agy --version 2>/dev/null || true
    exit 0
fi

if ! command -v curl &>/dev/null; then
    log_error "curl is required but not installed"
    exit 1
fi

log_info "Installing Antigravity CLI (agy) via official installer..."
if ! curl -fsSL https://antigravity.google/cli/install.sh | bash; then
    log_error "Failed to install Antigravity CLI (agy)"
    exit 1
fi

export PATH="$HOME/.local/bin:$PATH"

if ! command -v agy &>/dev/null; then
    log_error "agy binary not found in PATH after installation"
    exit 1
fi

log_success "Antigravity CLI (agy) installed successfully"
echo ""
agy --version 2>/dev/null || true
echo ""
echo "Antigravity CLI (agy) has been installed to ~/.local/bin"
echo "Run 'agy' inside a project directory to authenticate and start."
