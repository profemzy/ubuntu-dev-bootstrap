#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

parse_wsl_options "$@"
items=(nerd-font starship zoxide fzf)
[ "$WSL_MODE" = false ] || items+=(wsl-open chrome-link)
install_items "Shell tools" "${items[@]}"

if [ "$WSL_MODE" = true ]; then
    case "${RESULT[wsl-open]}" in
        installed) log_success "WSL xdg-open helper installed" ;;
        already-present) log_success "xdg-open is already available" ;;
    esac
    case "${RESULT[chrome-link]}" in
        installed) log_success "wsl-sync-chrome-devtools installed" ;;
        already-present) log_success "wsl-sync-chrome-devtools is already installed" ;;
    esac
fi

echo ""
echo "Next steps:"
if [ "$WSL_MODE" = true ]; then
    cat <<'STEPS'
  - On Windows (for Windows Terminal), install JetBrainsMono Nerd Font:
      winget install DEVCOM.JetBrainsMonoNerdFont
  - Set your Windows Terminal Ubuntu profile font to 'JetBrainsMono Nerd Font'
  - For agent browser automation (/browser) with Windows Chrome:
      1. Enable networkingMode=mirrored in %USERPROFILE%\.wslconfig
      2. In Chrome, open chrome://inspect/#remote-debugging and enable remote debugging
STEPS
else
    echo "  - Set your terminal font to 'JetBrainsMono Nerd Font' or 'JetBrainsMono NF'"
fi
echo "  - Restart your terminal for changes to take effect"
