#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

parse_wsl_options "$@"
install_items "Docker" docker-engine
if [ "${RESULT[docker-engine]}" = installed ]; then
    if [ "$WSL_MODE" = true ]; then
        log_warning "IMPORTANT (WSL): Restart WSL from Windows PowerShell ('wsl --shutdown') and reopen Ubuntu for docker group membership to take effect."
    else
        log_warning "IMPORTANT: You need to log out and log back in for docker group membership to take effect."
    fi
    log_info "After that, you can run 'docker run hello-world' to verify the installation."
fi
