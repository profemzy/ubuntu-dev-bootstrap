#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
install_items "Zed configuration" zed-gpu
if [ "${RESULT[zed-gpu]}" = already-present ]; then
    log_success "ZED_ALLOW_EMULATED_GPU is already set"
else
    log_info "Log out and in, or reboot, for the change to apply everywhere"
fi
