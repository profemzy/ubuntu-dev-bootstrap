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
        log_error "Claude Code installation failed. Check the error above."
    fi
    exit $exit_code
}

trap cleanup EXIT

# Install Claude Code (official native installer)
if command -v claude &>/dev/null; then
    log_success "Claude Code is already installed"
    claude --version 2>/dev/null || true
    exit 0
fi

if ! command -v curl &>/dev/null; then
    log_error "curl is required but not installed"
    exit 1
fi

log_info "Installing Claude Code via official installer..."
if ! curl -fsSL https://claude.ai/install.sh | bash; then
    log_error "Failed to install Claude Code"
    exit 1
fi

export PATH="$HOME/.local/bin:$PATH"

if ! command -v claude &>/dev/null; then
    log_error "claude binary not found in PATH after installation"
    exit 1
fi

log_success "Claude Code installed successfully"
echo ""
claude --version 2>/dev/null || true
echo ""
echo "Claude Code has been installed to ~/.local/bin"
echo "Run 'claude' inside a project directory to authenticate and start."
