#!/bin/bash
# Installs, updates or checks single items. Made to be driven by another program: see docs/INTERFACE.md.

set -uo pipefail

# The caller may start this without any environment. Texts of other programs are read below, so they must be English.
system_path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
if [ "$(/usr/bin/id -u)" -eq 0 ]; then PATH="$system_path"; else PATH="${PATH:+$PATH:}$system_path"; fi
export PATH LC_ALL=C.UTF-8
umask 022

# shellcheck source=lib/core.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/core.sh"

usage() {
    cat <<'USAGE'
Usage: apply.sh --items ID[,ID...] [OPTIONS]
       apply.sh --list

    --items ID[,ID...]      Items to install
    --user NAME             Whose home folder to use. Needed when run as root
    --node-version V        lts (default), latest, or a number such as 26 or 26.15.1
    --python-version V      latest, or a number such as 3.13 (default) or 3.13.2
    --dotfiles-url URL      Where the item "dotfiles" comes from. There is no default
    --git-user-name NAME    For the item "git-identity"
    --git-user-email EMAIL  For the item "git-identity"
    --events                Print event lines for a calling program, and never ask for anything
    --dry-run               Show what would be installed
    --check                 Show what is installed
    --update                Update the items that are installed
    --list                  Print the known item ids
    -h, --help              Show this help

Exit codes: 0 success, 1 wrong use or fatal error, 2 finished with at least one failed item
USAGE
}

# Any name in any language, but nothing that could break out of a line or a settings file.
is_plain_text() {
    [ "${#1}" -le 200 ] && [[ "$1" != *[[:cntrl:]]* ]] && [[ "$1" == *[![:space:]]* ]] \
        && printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1
}

wrong() { log_error "$1"; echo "See: apply.sh --help" >&2; exit 1; }

set_mode() {
    [ -z "$chosen_mode" ] || wrong "Use only one of --dry-run, --check and --update"
    chosen_mode="$1"
}

user="" items="" chosen_mode="" list=false

while [ $# -gt 0 ]; do
    case "$1" in
        --user|--items|--node-version|--python-version|--dotfiles-url|--git-user-name|--git-user-email)
            [ $# -ge 2 ] && [ -n "$2" ] || wrong "$1 needs a value"
            case "$1" in
                --user)
                    [[ "$2" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || wrong "This is not a valid user name"
                    user="$2" ;;
                --items)
                    [[ "$2" =~ ^[a-z0-9]+(-[a-z0-9]+)*(,[a-z0-9]+(-[a-z0-9]+)*)*$ ]] || wrong "--items needs ids separated by commas"
                    items="$2" ;;
                --node-version)
                    [[ "$2" =~ ^(lts|latest|[0-9]{1,3}(\.[0-9]{1,4}){0,2})$ ]] || wrong "This is not a valid Node.js version"
                    NODE_VERSION="$2" NODE_VERSION_SET=true ;;
                --python-version)
                    [[ "$2" =~ ^(latest|3\.[0-9]{1,2}(\.[0-9]{1,2})?)$ ]] || wrong "This is not a valid Python version"
                    PYTHON_VERSION="$2" PYTHON_VERSION_SET=true ;;
                --dotfiles-url)
                    [[ "$2" =~ ^(https://|ssh://|git@)[A-Za-z0-9][A-Za-z0-9._~:/@%+-]*$ ]] || wrong "--dotfiles-url needs an https or ssh address"
                    [[ "$2" != https://*@* ]] || wrong "--dotfiles-url must not hold a user name or password"
                    DOTFILES_URL="$2" ;;
                --git-user-name)
                    is_plain_text "$2" || wrong "This is not a usable Git name"
                    GIT_USER_NAME="$2" ;;
                --git-user-email)
                    is_plain_text "$2" && [[ "$2" =~ ^[^[:space:]\<\>]+@[^[:space:]\<\>]+$ ]] || wrong "This is not a valid email address"
                    GIT_USER_EMAIL="$2" ;;
            esac
            shift 2 ;;
        --events) EVENTS=true; shift ;;
        --dry-run|--check|--update) set_mode "${1#--}"; shift ;;
        --list) list=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) wrong "Unknown option: $(printf '%q' "$1")" ;;
    esac
done

if [ "$list" = true ]; then
    printf '%s\n' "${ITEM_IDS[@]}"
    exit 0
fi

[ -n "$items" ] || wrong "--items is needed"
MODE="${chosen_mode:-install}"

declare -A seen=()
selected=()
IFS=, read -ra ids <<< "$items"
for id in "${ids[@]}"; do
    is_item "$id" || wrong "Unknown item: $id"
    [ -z "${seen[$id]:-}" ] || continue
    seen[$id]=1
    selected+=("$id")
done
if [ -n "${seen[dotfiles]:-}" ] && [ -z "$DOTFILES_URL" ] && [ "$MODE" != check ]; then
    wrong "The item dotfiles needs --dotfiles-url"
fi

if [ "$(id -u)" -eq 0 ]; then
    [ -n "$user" ] || wrong "--user is needed when apply.sh runs as root"
    getent passwd "$user" >/dev/null || wrong "There is no user called $user"
elif [ -n "$user" ] && [ "$user" != "$(id -un)" ]; then
    wrong "Only root can set up another user"
fi
set_user "${user:-$(id -un)}"

[ "$EVENTS" = false ] || exec </dev/null
prepare_run
run_items "${selected[@]}"
result=$?

echo ""
if [ "$result" -eq 0 ]; then log_success "Finished"; else log_warning "Finished, but not every item succeeded"; fi
exit "$result"
