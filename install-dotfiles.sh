#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

DOTFILES_URL="https://github.com/profemzy/dotfiles.git"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [OPTIONS]

Clone and apply dotfiles using GNU Stow.

OPTIONS:
    --dotfiles-url URL    Custom dotfiles repository URL (default: $DOTFILES_URL)
    -h, --help            Show this help message
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dotfiles-url)
            [ -n "${2:-}" ] || die "--dotfiles-url requires a URL"
            [[ "$2" != -* ]] || die "This is not a repository URL: $2"
            DOTFILES_URL="$2"
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) log_error "Unknown option: $1"; usage; exit 1 ;;
    esac
done

install_items "Dotfiles" dotfiles
