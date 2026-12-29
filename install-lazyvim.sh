#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
echo "Installing LazyVim..."
install_items "LazyVim" neovim lazyvim
if [ -L "$TARGET_HOME/.config/nvim" ]; then
    log_info "Skipping LazyVim install: ~/.config/nvim is a link, managed by your dotfiles"
else
    log_info "Run 'nvim' to start LazyVim. Its plugins install themselves on the first start"
fi
