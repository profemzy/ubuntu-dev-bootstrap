# shellcheck shell=bash
# The start of every install-*.sh: one part of the standalone setup, made of items from items.conf.

# shellcheck source=lib/core.sh
. "$(dirname "${BASH_SOURCE[0]}")/core.sh"

# shellcheck disable=SC2034  # read by core.sh
QUIET_REQUIREMENTS=true
# The version that the standalone profiles pin.
NODE_VERSION=25

no_options() {
    [ $# -eq 0 ] || die "Unknown option: $1"
}

# The options of the parts that behave differently under WSL.
parse_wsl_options() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --wsl) WSL_MODE=true ;;
            --no-wsl) WSL_MODE=false ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
    if wsl_mode; then WSL_MODE=true; else WSL_MODE=false; fi
}

# install_items <title> <id>...: ends the script when an item fails.
install_items() {
    local title="$1"
    shift
    set_user "$(id -un)"
    prepare_run
    if ! run_items "$@"; then
        echo ""
        die "$title installation failed. Check the error above."
    fi
    echo ""
}
