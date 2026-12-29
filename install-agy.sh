#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
install_items "Antigravity CLI (agy)" antigravity
log_info "Run 'agy' inside a project directory to authenticate and start."
