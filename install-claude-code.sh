#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
install_items "Claude Code" claude-code
log_info "Run 'claude' inside a project directory to authenticate and start."
