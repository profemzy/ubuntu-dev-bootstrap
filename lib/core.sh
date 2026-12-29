# shellcheck shell=bash
# The item engine behind apply.sh and the install-*.sh scripts.
# items.conf says what an item is; this file finds out whether it is there, installs it and reports the truth.

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
USER_LIB="$(cat "$LIB_DIR/backup.sh" "$LIB_DIR/user.sh")"
# shellcheck source=lib/backup.sh
. "$LIB_DIR/backup.sh"
# shellcheck source=lib/custom.sh
. "$LIB_DIR/custom.sh"

# ---------------------------------------------------------------------------- settings

MODE=install                # install, update, check or dry-run
EVENTS=false                # event lines, and never a question
QUIET_REQUIREMENTS=false    # the install-*.sh scripts only talk about their own items
NODE_VERSION=lts
NODE_VERSION_SET=false
PYTHON_VERSION=3.13
PYTHON_VERSION_SET=false
RUBY_VERSION=3.4
DOTFILES_URL=""
GIT_USER_NAME=""
GIT_USER_EMAIL=""
WSL_MODE=auto
RUN_STAMP="$(date +%Y%m%d%H%M%S)"   # one backup folder per run
MISE_BIN=""                 # set by find_mise

# Tests replace these.
FOREIGN_ROOT="${BOOTSTRAP_FOREIGN_ROOT:-/mnt/}"
MIN_FREE_MB="${BOOTSTRAP_MIN_FREE_MB:-1024}"
APT_LOCK_SECONDS="${BOOTSTRAP_APT_LOCK_SECONDS:-300}"
OS_RELEASE="${BOOTSTRAP_OS_RELEASE:-/etc/os-release}"
MOUNTS="${BOOTSTRAP_MOUNTS:-/proc/mounts}"
BINFMT="${BOOTSTRAP_BINFMT:-/proc/sys/fs/binfmt_misc}"

MISE_MINIMUM=2026.12.0
CURL_OPTIONS=(--proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 20)

if [ -t 1 ]; then
    RED=$'\033[0;31m' GREEN=$'\033[0;32m' YELLOW=$'\033[1;33m' BLUE=$'\033[0;34m' NC=$'\033[0m'
else
    RED="" GREEN="" YELLOW="" BLUE="" NC=""
fi
# Writing is how we notice that the caller is gone. The PIPE signal is not enough: some callers switch it off.
say() { printf '%s\n' "$1" 2>/dev/null || interrupted PIPE; }
log_info() { echo "${BLUE}[INFO]${NC} $1"; }
log_success() { echo "${GREEN}[OK]${NC} $1"; }
log_warning() { echo "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo "${RED}[ERROR]${NC} $1" >&2; }
die() { log_error "$1"; exit 1; }

# A line that explains the result of a step. It ends up in the message of the item.
reason() { echo "!! $1"; }

# ---------------------------------------------------------------------------- events

json_string() {
    local text
    text="$(printf '%s' "$1" | iconv -c -f UTF-8 -t UTF-8 2>/dev/null | tr -s '\000-\037\177' ' ')"
    text="${text//\\/\\\\}"
    printf '"%s"' "${text//\"/\\\"}"
}

emit() { [ "$EVENTS" = false ] || say "@@BOOTSTRAP_$1@@$2"; }

emit_plan() {
    local id list=""
    for id in "$@"; do list+="${list:+,}\"$id\""; done
    emit PLAN "{\"items\":[$list]}"
}

emit_done() { # <id> <status> <message> <version>
    local version=null
    [ -z "$4" ] || version="$(json_string "$4")"
    emit ITEM_DONE "{\"id\":\"$1\",\"status\":\"$2\",\"message\":$(json_string "$3"),\"version\":$version}"
}

# ---------------------------------------------------------------------------- items

declare -A ITEM_NAME ITEM_TEXT ITEM_METHOD ITEM_SOURCE ITEM_COMMANDS ITEM_ARGS ITEM_NEEDS ITEM_LIBRARIES
ITEM_IDS=()
UNAVAILABLE=""   # ids without a build for this architecture

load_items() {
    local arch id name text method source commands args archs needs libraries
    case "$(uname -m)" in
        x86_64|amd64) arch=x64 ;;
        aarch64|arm64) arch=arm64 ;;
        *) arch=other ;;
    esac
    ARCH="$arch"
    while IFS='|' read -r id name text method source commands args archs needs libraries; do
        case "$id" in ''|'#'*) continue ;; esac
        if [ -z "${ITEM_NAME[$id]:-}" ]; then
            ITEM_IDS+=("$id")
            ITEM_NAME[$id]="$name"
            UNAVAILABLE+=" $id "
        fi
        if [ "$archs" != all ] && [ "$archs" != "$arch" ]; then continue; fi
        UNAVAILABLE="${UNAVAILABLE// $id /}"
        ITEM_TEXT[$id]="$text" ITEM_METHOD[$id]="$method" ITEM_SOURCE[$id]="$source"
        ITEM_COMMANDS[$id]="${commands//,/ }" ITEM_ARGS[$id]="$args" ITEM_NEEDS[$id]="${needs//,/ }"
        ITEM_LIBRARIES[$id]="${libraries//,/ }"
    done < "$LIB_DIR/items.conf"
}

is_item() { [ -n "${ITEM_NAME[$1]:-}" ]; }
is_available() { [[ "$UNAVAILABLE" != *" $1 "* ]]; }

PLAN=()
declare -A REQUESTED

add_to_plan() {
    local id="$1" need planned
    for planned in "${PLAN[@]}"; do [ "$planned" != "$id" ] || return 0; done
    # Checking and updating are only about the items that were named.
    case "$MODE" in
        install|dry-run)
            if is_available "$id"; then for need in ${ITEM_NEEDS[$id]}; do add_to_plan "$need"; done; fi ;;
    esac
    PLAN+=("$id")
}

make_plan() {
    local id
    for id in "$@"; do REQUESTED[$id]=1; done
    for id in "$@"; do add_to_plan "$id"; done
}

# ---------------------------------------------------------------------------- the system

read_system() {
    [ "$ARCH" != other ] || die "This processor is not supported: $(uname -m)"
    DEB_ARCH=arm64
    [ "$ARCH" = arm64 ] || DEB_ARCH=amd64

    local id="" version="" codename=""
    [ -r "$OS_RELEASE" ] || die "Cannot tell which Linux this is: $OS_RELEASE is missing"
    # shellcheck disable=SC1090,SC2153
    id="$(. "$OS_RELEASE"; echo "${ID:-} ${ID_LIKE:-}")"
    # shellcheck disable=SC1090
    version="$(. "$OS_RELEASE"; echo "${VERSION_ID:-}")"
    # shellcheck disable=SC1090
    codename="$(. "$OS_RELEASE"; echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")"
    [[ " $id " == *" ubuntu "* ]] || die "Ubuntu 24.04 or later is needed. This is ${id%% *} $version"
    [ -n "$codename" ] || die "Cannot tell which Ubuntu release this is"
    if [ "${id%% *}" = ubuntu ]; then
        [[ "$version" =~ ^[0-9]+\.[0-9]+$ ]] && [ "$(printf '%s\n' 24.04 "$version" | sort -V | head -1)" = 24.04 ] \
            || die "Ubuntu 24.04 or later is needed. This is Ubuntu $version"
    else
        case "$codename" in
            warty|hoary|breezy|dapper|edgy|feisty|gutsy|hardy|intrepid|jaunty|karmic|lucid|maverick|natty|oneiric|precise|quantal|raring|saucy|trusty|utopic|vivid|wily|xenial|yakkety|zesty|artful|bionic|cosmic|disco|eoan|focal|groovy|hirsute|impish|jammy|kinetic|lunar|mantic)
                die "A system based on Ubuntu 24.04 or later is needed. This one is based on $codename" ;;
        esac
    fi
    CODENAME="$codename"
    id="${id%% *}"
    UBUNTU_NAME="${id^} $version"
}

is_wsl_env() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] || grep -qiE 'microsoft|wsl' "${WSL_PROC_VERSION_FILE:-/proc/version}" 2>/dev/null
}

wsl_mode() {
    case "$WSL_MODE" in
        true|false) [ "$WSL_MODE" = true ] ;;
        *) is_wsl_env ;;
    esac
}

has_systemd() { [ -d "${SYSTEMD_RUN_DIR:-/run/systemd/system}" ]; }

# set_user <name>: whose home folder the items go to.
set_user() {
    TARGET_USER="$1"
    local entry own_path=""
    if [ "$TARGET_USER" = "$(id -un)" ]; then
        TARGET_HOME="${HOME:-$(getent passwd "$TARGET_USER" | cut -d: -f6)}"
        # Windows folders on the path would make Windows programs look like Linux ones.
        own_path="$(printf '%s' "${PATH:-}" | tr ':' '\n' | grep -v "^$FOREIGN_ROOT" | paste -sd: -)"
    else
        entry="$(getent passwd "$TARGET_USER")" || die "There is no user called $TARGET_USER"
        TARGET_HOME="$(printf '%s' "$entry" | cut -d: -f6)"
    fi
    [ -n "$TARGET_HOME" ] && [ -d "$TARGET_HOME" ] || die "The home folder of $TARGET_USER does not exist"
    [ "$(stat -Lc %U "$TARGET_HOME")" = "$TARGET_USER" ] || die "The home folder of $TARGET_USER belongs to someone else"
    MISE_SHIMS="$TARGET_HOME/.local/share/mise/shims"
    USER_PATH="$TARGET_HOME/.local/bin:$TARGET_HOME/.cargo/bin:$MISE_SHIMS:$TARGET_HOME/go/bin:/usr/local/go/bin"
    USER_PATH+=":${own_path:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"
}

# Runs a command as the target user with that user's environment and nothing of ours. The environment is set here
# and not with "env NAME=value", because everybody can read the arguments of a process and a proxy address or
# token can be secret. runuser has a full path, because the path that is set belongs to the user.
user_run() (
    declare -A keep=()
    for name in http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY SSL_CERT_FILE MISE_GITHUB_TOKEN \
        WSL_DISTRO_NAME WSL_INTEROP; do
        [ -z "${!name:-}" ] || keep[$name]="${!name}"
    done
    switch=()
    [ "$TARGET_USER" = "$(id -un)" ] || switch=(/usr/sbin/runuser -u "$TARGET_USER" --)
    runtime="/run/user/$(id -u "$TARGET_USER")"
    while read -r _ _ name; do unset -f "$name"; done < <(declare -Fx)
    while read -r name; do export -n "${name?}"; done < <(compgen -e)
    for name in "${!keep[@]}"; do export "$name=${keep[$name]}"; done
    [ ! -d "$runtime" ] || export XDG_RUNTIME_DIR="$runtime"
    cd / || exit 1
    export HOME="$TARGET_HOME" USER="$TARGET_USER" LOGNAME="$TARGET_USER" SHELL=/bin/bash PATH="$USER_PATH" \
        LANG=C.UTF-8 TERM=dumb NO_COLOR=1 MISE_YES=1 GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -oBatchMode=yes" \
        PROBE_TMP TMPDIR="$PROBE_TMP" RUN_STAMP MISE_BIN
    exec "${switch[@]}" "$@"
)

# user_do <function of user.sh> [arguments]
user_do() { user_run bash -c "$USER_LIB" bash "$@"; }

as_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif [ "$EVENTS" = true ]; then
        sudo -n "$@"
    else
        sudo "$@"
    fi
}

# write_system <path> <file>: replaces a system file, keeping a dated copy next to it.
write_system() {
    local is_new=true
    ! cmp -s "$2" "$1" || return 0
    if [ -e "$1" ]; then
        is_new=false
        as_root cp -a "$1" "$1.$RUN_STAMP.bak" || { reason "Could not back up $1"; return 1; }
        say_backed_up "$1" "$1.$RUN_STAMP.bak"
    fi
    as_root install -m 644 "$2" "$1" || { reason "Could not write $1"; return 1; }
    [ "$is_new" = false ] || say_created "$1"
}

# ---------------------------------------------------------------------------- finding out what is there

# find_command <name>: sets FOUND and REAL. Programs that live on the Windows side do not count.
find_command() {
    local folder
    local -a folders
    IFS=: read -ra folders <<< "$USER_PATH"
    for folder in "${folders[@]}"; do
        [ -n "$folder" ] && [ -f "$folder/$1" ] && [ -x "$folder/$1" ] || continue
        REAL="$(readlink -f "$folder/$1")"
        [[ "$REAL" != "$FOREIGN_ROOT"* ]] || continue
        FOUND="$folder/$1"
        return 0
    done
    return 1
}

have() { local FOUND REAL; find_command "$1"; }

# mise without its own changes: caches and state go to a temporary folder.
mise_read() {
    user_run env MISE_OFFLINE=1 "MISE_CACHE_DIR=$PROBE_TMP/cache" "MISE_STATE_DIR=$PROBE_TMP/state" "$MISE_BIN" "$@" 2>/dev/null </dev/null
}

# Runs a program to see whether it works, with a temporary home so that it leaves nothing behind. Only mise and
# rustup need to know where the real one is, because their programs start through them.
probe_run() {
    # Where rustup has no settings yet, it would write them.
    local rustup_home="$TARGET_HOME/.rustup"
    [ -f "$rustup_home/settings.toml" ] || rustup_home="$PROBE_TMP/home/.rustup"
    user_run timeout 30 env "HOME=$PROBE_TMP/home" "RUSTUP_HOME=$rustup_home" "CARGO_HOME=$TARGET_HOME/.cargo" \
        RUSTUP_AUTO_INSTALL=0 MISE_OFFLINE=1 "MISE_CONFIG_DIR=$TARGET_HOME/.config/mise" \
        "MISE_DATA_DIR=$TARGET_HOME/.local/share/mise" "MISE_CACHE_DIR=$PROBE_TMP/cache" "MISE_STATE_DIR=$PROBE_TMP/state" "$@" </dev/null 2>&1
}

first_version() { grep -aoE '[0-9]+(\.[0-9]+)+' | head -1; }

package_of() { # <file>: prints the package that owns it
    { dpkg-query -S "$1" || dpkg-query -S "${1#/usr}"; } 2>/dev/null | head -1 | cut -d: -f1
}

package_version() {
    # shellcheck disable=SC2016
    dpkg-query -W -f '${db:Status-Status} ${Version}\n' "$1" 2>/dev/null \
        | sed -n 's/^installed //p' | head -1 | sed -E 's/^[0-9]+://; s/[-+~].*//'
}

version_at_least() { [ "$(printf '%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

# probe <id> [prove]: sets STATE (installed or missing), VERSION, ORIGIN (mise, package, other or setup) and PROBLEM.
# "prove" is for right after an install: it also starts the programs that come from packages.
probe() {
    local FOUND="" REAL="" PROVE="${2:-}"
    local custom="probe_${1//-/_}"
    STATE=missing VERSION="" ORIGIN="" PROBLEM=""
    if declare -F "$custom" >/dev/null; then "$custom"; else probe_item "$1" "$PROVE"; fi
    # Without its line in the shell's startup file, the tool is there but does nothing.
    if [ "$STATE" = installed ] && [ "$ORIGIN" = mise ] && [ "$MODE" != update ] && is_shell_tool "$1"; then
        user_do shell_tools_ready "$1" >/dev/null 2>&1 || STATE=missing
    fi
    return 0
}

# Tools that a shell has to start. Only those installed with mise are touched: with others, that is up to the user.
is_shell_tool() { case "$1" in fzf|zoxide|starship|direnv) return 0 ;; *) return 1 ;; esac; }

probe_item() { # <id> [prove]
    local id="$1" prove="${2:-}" name output line packages
    local -a args=()
    read -ra args <<< "${ITEM_ARGS[$id]}"
    for name in ${ITEM_COMMANDS[$id]}; do
        find_command "$name" || return 0
    done
    name="${ITEM_COMMANDS[$id]%% *}"
    find_command "$name"
    if [ "$(basename "$REAL")" = mise ]; then
        # The name leads to mise, which may not have the tool any more.
        ORIGIN=mise
        mise_read which "$name" >/dev/null || return 0
        VERSION="$(mise_read which --version "$name" | first_version)"
    elif name="$(package_of "$REAL")" && [ -n "$name" ]; then
        ORIGIN=package
        VERSION="$(package_version "$name")"
        # The files are there, but the package was never finished.
        [ -n "$VERSION" ] || return 0
        # The command can belong to a package that ours only needs, like "dotnet" without its SDK.
        case "${ITEM_METHOD[$id]}" in
            apt|repo)
                packages="${ITEM_SOURCE[$id]#*:}"
                if [[ " $packages " != *" $name "* ]]; then
                    for name in $packages; do [ -n "$(package_version "$name")" ] || return 0; done
                    VERSION="$(package_version "${packages%% *}")"
                fi ;;
        esac
    else
        ORIGIN=other
    fi
    # Files can be there without working. dpkg vouches for its packages, except right after an install.
    if [ "$ORIGIN" != package ] || [ "$prove" = prove ]; then
        output="$(probe_run "$FOUND" "${args[@]}")" || {
            [ "$prove" != prove ] || while IFS= read -r line; do say "    $line"; done <<< "$output"
            PROBLEM="$FOUND is there, but it does not run: $(printf '%s\n' "$output" | grep -avE '^\s*$|mise ERROR (Version:|Run with)' | tail -1 | cut -c1-200)"
            return 0
        }
        [ -n "$VERSION" ] || VERSION="$(printf '%s\n' "$output" | first_version)"
    fi
    STATE=installed
}

# A version that was asked for by number must be the one in use.
wrong_version() { # <id>
    local wanted=""
    case "$1" in
        node) [ "$NODE_VERSION_SET" = false ] || wanted="$NODE_VERSION" ;;
        python) [ "$PYTHON_VERSION_SET" = false ] || wanted="$PYTHON_VERSION" ;;
    esac
    [[ "$wanted" =~ ^[0-9] ]] || return 1
    [ "$VERSION" != "$wanted" ] && [[ "$VERSION" != "$wanted".* ]]
}

# ---------------------------------------------------------------------------- apt

apt_get() {
    as_root env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -y -q \
        -o "DPkg::Lock::Timeout=$APT_LOCK_SECONDS" -o Acquire::Retries=3 \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

# apt waits for the lock of an install, but not for the lock on the package lists.
apt_lists() {
    local waited=0 output status
    while :; do
        output="$(apt_get update "$@" 2>&1)"
        status=$?
        printf '%s\n' "$output"
        [ "$status" -ne 0 ] && [[ "$output" == *"Could not get lock"* ]] || return "$status"
        [ "$waited" -lt "$APT_LOCK_SECONDS" ] || { reason "Another program is using apt"; return 1; }
        sleep 5
        waited=$((waited + 5))
    done
}

# An install that was cut off, or ran out of disk space, can leave packages half installed or without the packages
# they need. That blocks every later install, so it is repaired first.
apt_repair() {
    if [ -n "$(dpkg --audit 2>/dev/null)" ]; then
        echo "Finishing an interrupted package install"
        as_root env DEBIAN_FRONTEND=noninteractive dpkg --force-confdef --force-confold --configure -a
    fi
    if ! apt_get check >/dev/null 2>&1; then
        echo "Installing packages that are missing after an interrupted install"
        apt_get install --fix-broken --no-remove || { reason "An earlier install is broken. Repair it with: sudo apt --fix-broken install"; return 1; }
    fi
}

apt_update() {
    apt_repair || return 1
    [ ! -e "$TMP/apt-updated" ] || return 0
    # One broken third-party repository must not stop the packages that do not need it.
    apt_lists || echo "The package lists could not all be updated"
    : > "$TMP/apt-updated"
}

# Never removes a package to make room for another one.
apt_install() {
    apt_get install --no-remove "$@" || { grep -qa 'Could not get lock' "$TMP/step.log" && reason "Another program is using apt"; return 1; }
}

package_exists() { grep -Eq '^  Candidate: [^(]' <<< "$(apt-cache policy "$1" 2>/dev/null)"; }

need_programs() {
    local -a packages=()
    [ -s /etc/ssl/certs/ca-certificates.crt ] || packages+=(ca-certificates)
    command -v curl >/dev/null 2>&1 || packages+=(curl)
    command -v gpg >/dev/null 2>&1 || packages+=(gnupg)
    [ ${#packages[@]} -eq 0 ] || { apt_update && apt_install "${packages[@]}"; }
}

key_fingerprints() { # <key file>: the fingerprints of its main keys
    local home status
    home="$(mktemp -d "$TMP/gnupg.XXXXXX")"
    GNUPGHOME="$home" gpg --batch --show-keys --with-colons "$1" 2>/dev/null \
        | awk -F: '$1 == "pub" { main = 1 } $1 == "fpr" && main { print $10; main = 0 }'
    status=${PIPESTATUS[0]}
    rm -rf "$home"
    return "$status"
}

# add_repository <name from repos.conf>
add_repository() {
    local name uri suite components key_url fingerprint
    IFS='|' read -r name uri suite components key_url fingerprint < <(grep "^$1|" "$LIB_DIR/repos.conf")
    [ -n "$fingerprint" ] || { reason "Unknown repository $1"; return 1; }
    uri="${uri//\{arch\}/$DEB_ARCH}"
    suite="${suite//\{codename\}/$CODENAME}"
    local list="/etc/apt/sources.list.d/ubuntu-dev-bootstrap-$name.sources"
    local key="/etc/apt/keyrings/ubuntu-dev-bootstrap-$name.gpg"
    if [ -s "$list" ] && [ -s "$key" ] && [ "$MODE" != update ]; then return 0; fi

    # The same address with two different keys makes every apt command fail, so an existing entry is used as it is.
    local file existing
    while read -r file; do
        [ "$file" != "$list" ] || continue
        existing="$(sed -nE 's/^Signed-By:[[:space:]]*(\/[^[:space:]]+).*/\1/Ip; s/.*signed-by=([^] ,]+).*/\1/Ip' "$file" | head -1)"
        if [ -z "$existing" ] || ! grep -qx "$fingerprint" <<< "$(key_fingerprints "$existing")"; then
            reason "$file already uses $uri with a different key. Remove that file and try again"
            return 1
        fi
        echo "Using $file, which has the expected key"
        return 0
    done < <(grep -lE "^[^#]*${uri//./\\.}/?([[:space:]]|$)" /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null)

    need_programs || return 1
    if ! curl "${CURL_OPTIONS[@]}" -o /dev/null "$uri/dists/$suite/InRelease"; then
        reason "$uri has nothing for $suite, or cannot be reached"
        return 1
    fi
    curl "${CURL_OPTIONS[@]}" -o "$TMP/key" "$key_url" || { reason "Could not download the key of $uri"; return 1; }
    if [ "$(key_fingerprints "$TMP/key")" != "$fingerprint" ]; then
        echo "Found: $(key_fingerprints "$TMP/key" | paste -sd' ' -)"
        reason "The key of $uri is not the expected one ($fingerprint), so it was refused"
        return 1
    fi
    if grep -q 'BEGIN PGP' "$TMP/key"; then
        gpg --batch --yes --homedir "$(mktemp -d "$TMP/gnupg.XXXXXX")" --dearmor -o "$TMP/key.gpg" "$TMP/key" || return 1
    else
        cp "$TMP/key" "$TMP/key.gpg"
    fi
    printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: %s\nArchitectures: %s\nSigned-By: %s\n' \
        "$uri" "$suite" "$components" "$DEB_ARCH" "$key" > "$TMP/list"
    as_root install -d -m 755 /etc/apt/keyrings && write_system "$key" "$TMP/key.gpg" \
        && write_system "$list" "$TMP/list" || return 1
    apt_lists -o "Dir::Etc::sourcelist=$list" -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0
}

# ---------------------------------------------------------------------------- installing

find_mise() {
    local FOUND REAL
    MISE_BIN=""
    if [ -x /usr/bin/mise ]; then
        MISE_BIN=/usr/bin/mise
    elif find_command mise; then
        MISE_BIN="$FOUND"
    fi
    [ -n "$MISE_BIN" ]
}

missing_libraries() { # <id>
    local name
    for name in ${ITEM_LIBRARIES[$1]}; do [ -n "$(package_version "$name")" ] || echo "$name"; done
}

# newest_package <name ending in *>: the newest package of that name with only a version behind it, like libicu74.
newest_package() {
    apt-cache pkgnames "${1%\*}" | grep -E "^${1%\*}[0-9]+(t64)?$" | sort -V | tail -1
}

install_item() { # <id>: runs in a subshell, with its output in the log
    local id="$1" custom="install_${1//-/_}" key version
    local -a packages
    read -ra packages <<< "$(missing_libraries "$id" | paste -sd' ' -)"
    if [ ${#packages[@]} -gt 0 ]; then
        apt_update || return 1
        for key in "${!packages[@]}"; do
            [[ "${packages[$key]}" != *\* ]] || packages[key]="$(newest_package "${packages[$key]}")"
        done
        apt_install "${packages[@]}" || return 1
    fi
    if declare -F "$custom" >/dev/null; then "$custom"; return; fi
    case "${ITEM_METHOD[$id]}" in
        apt)
            read -ra packages <<< "${ITEM_SOURCE[$id]}"
            apt_update || return 1
            apt_install "${packages[@]}"
            ;;
        repo)
            read -ra packages <<< "${ITEM_SOURCE[$id]#*:}"
            add_repository "${ITEM_SOURCE[$id]%%:*}" && apt_update && apt_install "${packages[@]}"
            ;;
        mise)
            key="${ITEM_SOURCE[$id]%@*}" version="${ITEM_SOURCE[$id]##*@}"
            version="${version/\{node\}/$NODE_VERSION}" version="${version/\{python\}/$PYTHON_VERSION}"
            version="${version/\{ruby\}/$RUBY_VERSION}"
            if is_shell_tool "$id"; then
                [ "$MODE" = update ] || probe_item "$id"
                [ "$STATE:$ORIGIN:$MODE" = installed:mise:install ] || user_do mise_install "$key" "$version" "linux-$ARCH" || return 1
                [ "$MODE" = update ] || user_do shell_tools_add "$id"
                return
            fi
            user_do mise_install "$key" "$version" "linux-$ARCH"
            ;;
    esac
}

update_item() { # <id>: only for an item that this project can update, see update_one
    local -a packages
    case "${ITEM_METHOD[$1]}" in
        apt|repo)
            read -ra packages <<< "${ITEM_SOURCE[$1]#*:}"
            if [ "${ITEM_METHOD[$1]}" = repo ]; then add_repository "${ITEM_SOURCE[$1]%%:*}" || return 1; fi
            apt_update && apt_install --only-upgrade "${packages[@]}"
            ;;
        *) install_item "$1" ;;
    esac
}

# Some steps must not be cut off halfway.
uninterrupted() {
    local status
    : > "$TMP/busy"
    "$@"
    status=$?
    rm -f "$TMP/busy"
    return "$status"
}

# Runs a step in the background, so that an interruption is noticed at once. The step writes to a file and never
# to our caller: a caller that goes away would otherwise kill dpkg in the middle of its work.
# Every line is indented, so nothing that a tool prints can look like one of our events.
CHILD=""
run_step() {
    local status line rest="" quiet=0 ended=false
    : > "$TMP/step.log"
    ( trap - EXIT INT TERM HUP PIPE; "$@" ) > "$TMP/step.log" 2>&1 < /dev/null 9<&- &
    CHILD=$!
    exec 8< "$TMP/step.log"
    while :; do
        kill -0 "$CHILD" 2>/dev/null || ended=true
        while IFS= read -r line <&8; do
            line="$rest$line" rest="" quiet=0
            say "    ${line//$'\r'/$'\n'    }"
        done
        rest+="$line"
        [ "$ended" = false ] || break
        sleep 0.3
        quiet=$((quiet + 1))
        if [ "$EVENTS" = true ] && [ $((quiet % 33)) -eq 0 ]; then say "    ..."; fi
    done
    [ -z "$rest" ] || say "    ${rest//$'\r'/$'\n'    }"
    exec 8<&-
    wait "$CHILD"
    status=$?
    CHILD=""
    return "$status"
}

# step_reason <id>: why the last step failed, in one sentence. Our own explanations come first. Otherwise the last
# error of the tool is quoted. The full output is in the log.
step_reason() {
    local clean why
    clean="$(sed -E 's/\x1B\[[0-9;]*[[:alpha:]]//g; s/\r/\n/g' "$TMP/step.log" | grep -av '^\s*$')"
    # The first cause hides behind the errors that follow from it. When the disk is really full, not even the log
    # could be written.
    if grep -aqi 'no space left on device' <<< "$clean" || is_full; then
        echo "Installing ${ITEM_NAME[$1]} failed, because the disk is full"
        return
    fi
    why="$(step_note)"
    if [ -z "$why" ]; then
        why="$(printf '%s\n' "$clean" | grep -aiE '(^|[^a-z])(error|fatal|E:|failed|unable|cannot|could not|refused|no space)' \
            | grep -avE 'ERROR (Version:|Run with)|Can not write log|Sub-process ' | sed -E 's/^ *mise ERROR *//' | tail -1)"
        [ -n "$why" ] || why="$(printf '%s\n' "$clean" | tail -1)"
        why="Installing ${ITEM_NAME[$1]} failed. The last error was: ${why:-(none was shown)}"
    fi
    printf '%s\n' "${why:0:400}"
}

is_full() {
    local place
    for place in / "$TARGET_HOME" "$TMP"; do [ "$(free_megabytes "$place")" -gt 5 ] || return 0; done
    return 1
}

step_note() { sed -n 's/^!! //p' "$TMP/step.log" | tail -1; }

free_megabytes() { df -Pm "$1" 2>/dev/null | awk 'NR == 2 { print $4 }'; }

enough_space() {
    local place free
    for place in / "$TARGET_HOME"; do
        free="$(free_megabytes "$place")"
        if [ -n "$free" ] && [ "$free" -lt "$MIN_FREE_MB" ]; then
            PROBLEM="Not enough disk space: $free MB free, $MIN_FREE_MB MB needed"
            return 1
        fi
    done
}

is_online() {
    if ! command -v curl >/dev/null 2>&1; then getent hosts archive.ubuntu.com >/dev/null; return; fi
    curl -sS -o /dev/null --connect-timeout 5 --max-time 10 http://connectivity-check.ubuntu.com/ 2>/dev/null \
        || curl -sS -o /dev/null --connect-timeout 5 --max-time 10 https://github.com/ 2>/dev/null
}

needs_root() { # <id>
    case "${ITEM_METHOD[$1]}" in
        apt|repo) return 0 ;;
        custom) [[ " $CUSTOM_AS_ROOT " == *" $1 "* ]] ;;
        *) [ -n "$(missing_libraries "$1")" ] ;;
    esac
}

can_be_root() {
    [ "$(id -u)" -eq 0 ] && return 0
    command -v sudo >/dev/null 2>&1 || return 1
    [ "$EVENTS" = false ] || sudo -n true 2>/dev/null
}

declare -A RESULT        # final status per item
FAILURES=0

finish_item() { # <id> <status> [message] [version]
    local id="$1" status="$2" message="${3:-}" version="${4:-}"
    [ -z "${RESULT[$id]:-}" ] || return 0     # one result per item
    RESULT[$id]="$status"
    CURRENT=""
    [ "$status" != failed ] && [ "$status" != needs-admin ] || FAILURES=$((FAILURES + 1))
    if [ "$QUIET_REQUIREMENTS" = false ] || [ -n "${REQUESTED[$id]:-}" ] || [ "$status" = failed ]; then
        local text="${ITEM_NAME[$id]}" detail="${version:+ ($version)}${message:+: $message}"
        case "$status" in
            already-present) log_success "$text is already installed$detail" ;;
            installed) if [ "$MODE" = check ]; then log_success "$text is installed$detail"; else log_success "$text installed successfully$detail"; fi ;;
            updated) log_success "$text updated$detail" ;;
            planned) log_info "$text would be installed$detail" ;;
            missing) log_info "$text is not installed$detail" ;;
            failed) if [[ "$message" == Installing* ]]; then log_error "$message"; else log_error "Failed to install $text${message:+: $message}"; fi ;;
            *) log_warning "$text: $status$detail" ;;
        esac
    fi
    emit_done "$id" "$status" "$message" "$version"
}

is_ready() { case "${RESULT[$1]:-}" in installed|already-present|updated|planned) return 0 ;; *) return 1 ;; esac; }

# A requirement that nobody asked for is only installed when an item that needs it is missing.
is_wanted() { # <id>
    [ -z "${REQUESTED[$1]:-}" ] || return 0
    local other
    for other in "${PLAN[@]}"; do
        [[ " ${ITEM_NEEDS[$other]:-} " == *" $1 "* ]] || continue
        is_wanted "$other" || continue
        probe "$other"
        if [ "$STATE" = missing ] || wrong_version "$other"; then return 0; fi
    done
    return 1
}

install_one() { # <id>
    local id="$1" need wanted=true
    probe "$id"
    if [ "$STATE" = skip ]; then finish_item "$id" skipped "$PROBLEM"; return; fi
    if [ "$STATE" = installed ] && ! wrong_version "$id"; then
        finish_item "$id" already-present "$PROBLEM" "$VERSION"
        return
    fi
    is_wanted "$id" || wanted=false
    if [ "$wanted" = false ]; then finish_item "$id" skipped "Not needed: the items that use it are already installed"; return; fi
    for need in ${ITEM_NEEDS[$id]}; do
        is_ready "$need" || { finish_item "$id" skipped "Needs ${ITEM_NAME[$need]}, which could not be installed"; return; }
    done
    if [ "$MODE" = dry-run ]; then finish_item "$id" planned; return; fi
    if needs_root "$id" && ! can_be_root; then
        finish_item "$id" needs-admin "Administrator rights are needed. Run apply.sh as root with --user"
        return
    fi
    enough_space || { finish_item "$id" failed "$PROBLEM"; return; }
    if [ "${OFFLINE:-false}" = true ] && ! is_online; then finish_item "$id" failed "No network connection"; return; fi

    case "${ITEM_METHOD[$id]}" in
        apt)
            # Not every release has every package.
            if ! package_exists "${ITEM_SOURCE[$id]%% *}"; then
                run_step apt_update
                if ! package_exists "${ITEM_SOURCE[$id]%% *}"; then
                    if ! is_online; then
                        OFFLINE=true
                        finish_item "$id" failed "No network connection"
                        return
                    elif grep -q "^$id|" "$LIB_DIR/repos.conf"; then
                        ITEM_METHOD[$id]=repo ITEM_SOURCE[$id]="$id:${ITEM_SOURCE[$id]}"
                    else
                        finish_item "$id" skipped "$UBUNTU_NAME has no package for it"
                        return
                    fi
                fi
            fi
            ;;
        mise) find_mise || { finish_item "$id" failed "mise is not installed"; return; } ;;
    esac

    if ! run_step install_item "$id"; then
        local why
        why="$(step_reason "$id")"
        if ! is_online; then OFFLINE=true; why="No network connection"; fi
        finish_item "$id" failed "$why"
        return
    fi
    find_mise
    probe "$id" prove
    if [ "$STATE" = installed ]; then
        finish_item "$id" installed "$(step_note)" "$VERSION"
    else
        finish_item "$id" failed "${PROBLEM:-The install finished, but ${ITEM_NAME[$id]} was not found afterwards}"
    fi
}

update_one() { # <id>
    local id="$1" before owner
    probe "$id"
    if [ "$STATE" = skip ]; then finish_item "$id" skipped "$PROBLEM"; return; fi
    if [ "$STATE" != installed ]; then finish_item "$id" skipped "Not installed"; return; fi
    before="$VERSION"
    case "$ORIGIN:${ITEM_METHOD[$id]}" in
        setup:*) finish_item "$id" already-present "" "$VERSION"; return ;;
        mise:mise)
            owner="$(mise_read which --plugin "${ITEM_COMMANDS[$id]%% *}")"
            if [ "$owner" != "${ITEM_SOURCE[$id]%@*}" ]; then
                finish_item "$id" already-present "It comes from your own mise setting \"$owner\". Update it with: mise upgrade $owner" "$VERSION"
                return
            fi ;;
        package:apt|package:repo|*:custom) ;;
        *) finish_item "$id" already-present "It was installed in another way, so it was left alone" "$VERSION"; return ;;
    esac
    if needs_root "$id" && ! can_be_root; then
        finish_item "$id" needs-admin "Administrator rights are needed. Run apply.sh as root with --user"
        return
    fi
    enough_space || { finish_item "$id" failed "$PROBLEM" "$before"; return; }
    if ! run_step update_item "$id"; then
        local why
        why="$(step_reason "$id")"
        is_online || why="No network connection"
        finish_item "$id" failed "$why" "$before"
        return
    fi
    probe "$id" prove
    if [ "$STATE" != installed ]; then
        finish_item "$id" failed "${PROBLEM:-It was not found after the update}"
    elif [ "$VERSION" = "$before" ]; then
        finish_item "$id" already-present "" "$VERSION"
    else
        finish_item "$id" updated "$before -> $VERSION" "$VERSION"
    fi
}

check_one() { # <id>
    probe "$1"
    case "$STATE" in
        installed) finish_item "$1" installed "$PROBLEM" "$VERSION" ;;
        missing) if [ -z "$PROBLEM" ]; then finish_item "$1" missing; else finish_item "$1" unknown "$PROBLEM"; fi ;;
        *) finish_item "$1" unknown "$PROBLEM" ;;
    esac
}

# ---------------------------------------------------------------------------- the run

CURRENT=""

clean_up() {
    [ -z "${PROBE_TMP:-}" ] || user_run rm -rf -- "$PROBE_TMP" 2>/dev/null
    [ -z "${TMP:-}" ] || rm -rf -- "$TMP"
}

family_of() { # <process>: the process and everything it started, children first
    local child
    for child in $(pgrep -P "$1" 2>/dev/null); do family_of "$child"; done
    echo "$1"
}

is_busy() { # dpkg at work, or a step that must not be cut off
    local process
    [ ! -e "$TMP/busy" ] || return 0
    for process in $(family_of "$CHILD"); do
        [ "$(cat "/proc/$process/comm" 2>/dev/null)" != dpkg ] || return 0
    done
    return 1
}

send() { # <signal> <process>
    kill "-$1" "$2" 2>/dev/null || as_root kill "-$1" "$2" 2>/dev/null
}

freeze() { # <process>: stops it and everything below it, from the top, so that nothing new starts. Prints them all
    local child
    send STOP "$1"
    echo "$1"
    for child in $(pgrep -P "$1" 2>/dev/null); do freeze "$child"; done
}

# The step is frozen first. When only the program it waits for ends, it goes on with its next command.
stop_child() {
    local process busy i
    local -a family
    while kill -0 "$CHILD" 2>/dev/null; do
        if ! is_busy; then
            mapfile -t family < <(freeze "$CHILD")
            # Work that must not be cut off can have started just before.
            busy=false
            ! is_busy || busy=true
            for process in "${family[@]}"; do
                [ "$busy" = true ] || send TERM "$process"
            done
            # From the bottom up: sudo stops our whole group when it wakes up and finds its command stopped.
            for ((i = ${#family[@]} - 1; i >= 0; i--)); do send CONT "${family[i]}"; done
        fi
        sleep 0.2
    done
    wait "$CHILD" 2>/dev/null
    # Between two runs of dpkg, packages can be unpacked but not set up.
    if [ -n "$(dpkg --audit 2>/dev/null)" ] && can_be_root; then
        as_root env DEBIAN_FRONTEND=noninteractive dpkg --force-confdef --force-confold --configure -a >/dev/null 2>&1 </dev/null
    fi
}

interrupted() { # <signal>
    trap '' INT TERM HUP PIPE
    # When the caller is gone there is nobody to tell, and trying would stop the clean-up.
    [ "$1" != PIPE ] || exec >/dev/null 2>&1
    [ -z "$CHILD" ] || stop_child
    CHILD=""
    [ -z "$CURRENT" ] || finish_item "$CURRENT" failed "Interrupted"
    log_error "Interrupted. Run the same command again to continue"
    exit 1
}

prepare_run() {
    read_system
    TMP="$(mktemp -d)" || die "Could not create a temporary folder"
    trap clean_up EXIT
    local name
    for name in INT TERM HUP PIPE; do
        # shellcheck disable=SC2064
        trap "interrupted $name" "$name"
    done
    PROBE_TMP="$(PROBE_TMP="" user_run mktemp -d)" || die "Could not run a command as $TARGET_USER"
    user_run mkdir -p "$PROBE_TMP/home"
    find_mise
    # Two runs for one user would get in each other's way.
    if [ "$MODE" = install ] || [ "$MODE" = update ]; then
        exec 9< "$TARGET_HOME"
        flock -n -E 75 9
        [ $? -ne 75 ] || die "Another run for $TARGET_USER is still busy"
    fi
}

# run_items <id>...: returns 2 when an item failed.
run_items() {
    local id position=0
    make_plan "$@"
    emit_plan "${PLAN[@]}"
    for id in "${PLAN[@]}"; do
        if [ -n "${REQUESTED[$id]:-}" ]; then
            position=$((position + 1))
            echo ""
            echo "[$position/$#] ${ITEM_NAME[$id]}${ITEM_TEXT[$id]:+ - ${ITEM_TEXT[$id]}}"
        elif [ "$QUIET_REQUIREMENTS" = false ]; then
            echo ""
            echo "[needed] ${ITEM_NAME[$id]}"
        fi
        CURRENT="$id"
        emit ITEM_START "{\"id\":\"$id\"}"
        if ! is_available "$id"; then
            if [ "$MODE" = check ]; then finish_item "$id" unknown "There is no Linux build for $ARCH"
            else finish_item "$id" skipped "There is no Linux build for $ARCH"; fi
            continue
        fi
        case "$MODE" in
            install|dry-run) install_one "$id" ;;
            update) update_one "$id" ;;
            check) check_one "$id" ;;
        esac
    done
    [ "$FAILURES" -eq 0 ] || return 2
}

load_items
