#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
install_items "Rust" rust
log_info "Restart your terminal, then try: cargo new hello"
