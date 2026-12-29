# shellcheck shell=bash
# shellcheck disable=SC2034,SC2153  # STATE, VERSION and the others are read by core.sh
# Items that need more than a line in items.conf.
# probe_<id> sets STATE, VERSION, ORIGIN and PROBLEM, and changes nothing. STATE "skip" means: does not apply here.
# install_<id> runs in a subshell. Its "!! " lines become the message of the item.

CUSTOM_AS_ROOT="agent-sandbox mise rust aws-cli aws-session-manager docker-engine docker-compose docker-buildx default-shell"

# For setup steps that are either done or not.
probe_with() { # <function of user.sh> [arguments]
    ORIGIN=setup
    ! user_do "$@" >/dev/null 2>&1 || STATE=installed
}

# Runs the generic checks for an item that also has a probe of its own.
probe_commands() { # <id>
    local name
    for name in ${ITEM_COMMANDS[$1]}; do find_command "$name" || return 1; done
    find_command "${ITEM_COMMANDS[$1]%% *}"
}

only_wsl() { is_wsl_env || [ "$WSL_MODE" = true ] || { STATE=skip PROBLEM="Only for WSL"; return 1; }; }

# ---------------------------------------------------------------------------- mise

MISE_PROFILE="${BOOTSTRAP_MISE_PROFILE:-/etc/profile.d/ubuntu-dev-bootstrap.sh}"     # tests replace it

mise_is_recent() { version_at_least "${VERSION:-0}" "$MISE_MINIMUM"; }

probe_mise() {
    find_mise || return 0
    VERSION="$(mise_read --version | first_version)"
    ORIGIN=other
    [ "$MISE_BIN" != /usr/bin/mise ] || ORIGIN=package
    if ! mise_is_recent; then
        PROBLEM="mise ${VERSION:-(unknown version)} is older than $MISE_MINIMUM"
        return 0
    fi
    # Without this file, shells do not find what mise installs.
    [ ! -e "$MISE_PROFILE" ] || STATE=installed
}

install_mise() {
    local FOUND REAL
    probe_mise
    if [ "$MODE" = update ] && [ "$ORIGIN" = other ]; then
        reason "It was installed in another way. Update it with: mise self-update"
        return 0
    fi
    if [ "$MODE" = update ] || ! mise_is_recent; then
        add_repository mise && apt_update && apt_install mise || return 1
    fi
    user_do mise_shells || return 1
    cat > "$TMP/profile" <<'PROFILE'
# Written by ubuntu-dev-bootstrap: tools installed with mise work in every login shell.
for udb_folder in "$HOME/go/bin" "$HOME/.local/share/mise/shims" "$HOME/.local/bin"; do
    case ":$PATH:" in
        *":$udb_folder:"*) ;;
        *) PATH="$udb_folder:$PATH" ;;
    esac
done
unset udb_folder
export PATH
PROFILE
    write_system "$MISE_PROFILE" "$TMP/profile" || return 1
    if find_command mise && [ "$FOUND" != /usr/bin/mise ]; then
        reason "Your own $FOUND comes first on your path. Remove it, or keep it up to date with: mise self-update"
    fi
}

# ---------------------------------------------------------------------------- Rust

probe_rust() {
    local output
    probe_commands rust || return 0
    ORIGIN=other
    [ "$(package_of "$REAL")" != rustup ] || ORIGIN=package
    # Without a complete toolchain, the programs of rustup exist but do nothing.
    probe_run cargo --version >/dev/null || return 0
    output="$(probe_run "$FOUND" --version)" || return 0
    VERSION="$(printf '%s\n' "$output" | first_version)"
    STATE=installed
}

install_rust() {
    if ! have rustup; then apt_update && apt_install rustup || return 1; fi
    user_do rust_toolchain
}

# ---------------------------------------------------------------------------- Google Cloud

# kubectl cannot sign in to Google clusters without the plugin.
probe_gcloud() {
    probe_item gcloud "$PROVE"
    [ "$STATE" = installed ] && [ "$MODE" != update ] || return 0
    ! have gke-gcloud-auth-plugin || return 0
    if [ "$ORIGIN" = package ]; then STATE=missing
    else PROBLEM="For Google clusters, kubectl also needs: gcloud components install gke-gcloud-auth-plugin"; fi
}

# ---------------------------------------------------------------------------- fzf

# The fzf of older Ubuntu releases does not know "fzf --zsh", which the shell setup needs.
probe_fzf() {
    probe_item fzf "$PROVE"
    [ "$STATE" != installed ] || [ "$ORIGIN" = mise ] || probe_run "$FOUND" --zsh >/dev/null || STATE=missing
}

# ---------------------------------------------------------------------------- agent sandbox

NO_SANDBOX="This system does not let normal users create sandboxes. On Ubuntu that is usually AppArmor: see https://code.claude.com/docs/en/sandbox-troubleshooting"

probe_agent_sandbox() {
    probe_item agent-sandbox
    [ "$STATE" != installed ] || user_run bwrap --ro-bind / / --unshare-user --unshare-pid true >/dev/null 2>&1 || PROBLEM="$NO_SANDBOX"
}

install_agent_sandbox() {
    apt_update && apt_install bubblewrap socat || return 1
    if ! user_run bwrap --ro-bind / / --unshare-user --unshare-pid true; then
        reason "$NO_SANDBOX"
    fi
}

# ---------------------------------------------------------------------------- AWS

# Amazon has no package repository, but signs its downloads. The public keys come from its documentation.
aws_verify() { # <key file> <fingerprint> <file> <signature>
    local home status
    home="$(mktemp -d "$TMP/gnupg.XXXXXX")"
    gpg --batch --quiet --homedir "$home" --import "$LIB_DIR/keys/$1" || return 1
    status="$(gpg --batch --homedir "$home" --status-fd 1 --verify "$4" "$3" 2>&1)"
    printf '%s\n' "$status"
    rm -rf "$home"
    if ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$status" || ! grep -Eq "^\[GNUPG:\] VALIDSIG .*$2\$" <<< "$status"; then
        reason "The signature from Amazon is not valid, or its key has expired. Nothing was installed"
        return 1
    fi
    echo "Verified by: signature"
}

install_aws_cli() {
    local arch=x86_64 folder
    [ "$ARCH" = x64 ] || arch=aarch64
    folder="$(mktemp -d "$TMP/aws.XXXXXX")"
    need_programs || return 1
    if ! command -v unzip >/dev/null 2>&1; then apt_update && apt_install unzip || return 1; fi
    curl "${CURL_OPTIONS[@]}" -o "$folder/aws.zip" "https://awscli.amazonaws.com/awscli-exe-linux-$arch.zip" \
        && curl "${CURL_OPTIONS[@]}" -o "$folder/aws.zip.sig" "https://awscli.amazonaws.com/awscli-exe-linux-$arch.zip.sig" || return 1
    aws_verify aws-cli.asc FB5DB77FD5C118B80511ADA8A6310ACC4672475C "$folder/aws.zip" "$folder/aws.zip.sig" || return 1
    unzip -q "$folder/aws.zip" -d "$folder" || return 1
    # A copy that is cut off would be taken for a complete one next time.
    uninterrupted as_root "$folder/aws/install" --update
}

install_aws_session_manager() {
    local arch=64bit folder url
    [ "$ARCH" = x64 ] || arch=arm64
    url="https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_$arch/session-manager-plugin.deb"
    folder="$(mktemp -d "$TMP/ssm.XXXXXX")"
    need_programs || return 1
    curl "${CURL_OPTIONS[@]}" -o "$folder/session-manager-plugin.deb" "$url" \
        && curl "${CURL_OPTIONS[@]}" -o "$folder/session-manager-plugin.deb.sig" "$url.sig" || return 1
    aws_verify aws-session-manager.asc 7959637124CE093AD501D47A2C4D4AFF6F6757EE \
        "$folder/session-manager-plugin.deb" "$folder/session-manager-plugin.deb.sig" || return 1
    apt_install "$folder/session-manager-plugin.deb"
}

# ---------------------------------------------------------------------------- Docker

docker_desktop() {
    local folder
    local -a folders
    IFS=: read -ra folders <<< "$USER_PATH"
    for folder in "${folders[@]}"; do
        [[ "$(readlink -f "$folder/docker" 2>/dev/null)" != *docker-desktop* ]] || return 0
    done
    return 1
}

probe_docker() { # <id>
    if docker_desktop; then
        STATE=skip PROBLEM="Docker Desktop WSL integration already provides Docker here"
        return 0
    fi
    probe_commands "$1" || return 0
    ORIGIN=package
    VERSION="$(package_version "$(package_of "$REAL")")"
    [ -n "$VERSION" ] || VERSION="$(probe_run "$FOUND" --version | first_version)"
    [ -z "$VERSION" ] || STATE=installed
}

probe_docker_engine() {
    probe_docker docker-engine
    # Our own install ends with this group, so without it the install was cut off.
    if [ "$STATE" = installed ] && [ -n "$(package_version docker-ce)" ] \
        && [[ " $(id -nG "$TARGET_USER") " != *" docker "* ]]; then STATE=missing; fi
}
probe_docker_cli() { probe_docker docker-cli; }

probe_docker_plugin() { # <plugin>
    local output
    if docker_desktop; then
        STATE=skip PROBLEM="Docker Desktop WSL integration already provides Docker here"
        return 0
    fi
    find_command docker || return 0
    output="$(probe_run "$FOUND" "$1" version)" || return 0
    ORIGIN=package VERSION="$(printf '%s\n' "$output" | first_version)" STATE=installed
}

probe_docker_compose() { probe_docker_plugin compose; }
probe_docker_buildx() { probe_docker_plugin buildx; }
install_docker_compose() { add_repository docker && apt_update && apt_install docker-compose-plugin; }
install_docker_buildx() { add_repository docker && apt_update && apt_install docker-buildx-plugin; }

install_docker_engine() {
    local -a packages
    read -ra packages <<< "${ITEM_SOURCE[docker-engine]}"
    add_repository docker && apt_update && apt_install "${packages[@]}" || return 1
    as_root usermod -aG docker "$TARGET_USER" || { reason "Could not add $TARGET_USER to the docker group"; return 1; }
    echo "Added $TARGET_USER to the docker group. To undo: sudo gpasswd -d $TARGET_USER docker"
    if has_systemd; then
        as_root systemctl enable --now docker || { reason "Docker is installed, but its service does not start"; return 1; }
        reason "Sign in again (WSL: run wsl --shutdown) before using docker without sudo"
    elif as_root service docker start; then
        reason "systemd is off, so Docker must be started in every session: sudo service docker start"
    else
        reason "Installed, but not running: systemd is off and the service did not start"
    fi
}

# ---------------------------------------------------------------------------- personal setup

DELTA_SETTINGS=(core.pager delta interactive.diffFilter "delta --color-only" delta.navigate true merge.conflictStyle zdiff3)
# The same as on Windows, without core.longpaths, which only means something there.
GIT_DEFAULTS=(init.defaultBranch main fetch.prune true push.autoSetupRemote true)

# Any pager counts: the user's own choice is left alone.
probe_git_delta_pager() { have git && probe_with git_all_set core.pager; }
install_git_delta_pager() { user_do git_fill "${DELTA_SETTINGS[@]}"; }

probe_git_defaults() { have git && probe_with git_all_set init.defaultBranch fetch.prune push.autoSetupRemote; }
install_git_defaults() { user_do git_fill "${GIT_DEFAULTS[@]}"; }

git_identity() { # sets IDENTITY to the pairs that were asked for
    IDENTITY=()
    [ -z "$GIT_USER_NAME" ] || IDENTITY+=(user.name "$GIT_USER_NAME")
    [ -z "$GIT_USER_EMAIL" ] || IDENTITY+=(user.email "$GIT_USER_EMAIL")
}

probe_git_identity() {
    local differs
    local -a IDENTITY=() names=(user.name user.email)
    ORIGIN=setup
    git_identity
    if [ ${#IDENTITY[@]} -eq 0 ] && [ "$MODE" != check ]; then
        STATE=skip PROBLEM="No Git name or email was given, so yours was left alone"
        return 0
    fi
    have git || return 0
    [ ${#IDENTITY[@]} -ne 2 ] || names=("${IDENTITY[0]}")
    probe_with git_all_set "${names[@]}"
    if [ "$STATE" = installed ] && [ ${#IDENTITY[@]} -gt 0 ]; then
        differs="$(user_do git_differs "${IDENTITY[@]}" | paste -sd, - | sed 's/,/ and /')"
        [ -z "$differs" ] || PROBLEM="You already set $differs to something else, and that was kept"
    fi
}
install_git_identity() {
    local -a IDENTITY=()
    git_identity
    user_do git_fill "${IDENTITY[@]}"
}

# windows_drive: sets WINDOWS to where the Windows drive is mounted, or PROBLEM to the reason why not.
windows_drive() {
    local mount
    WINDOWS=""
    if ! grep -qsx enabled "$BINFMT"/WSLInterop "$BINFMT"/WSLInterop-late; then
        PROBLEM="Linux cannot start Windows programs here, because WSL interop is off"
        return 1
    fi
    while read -r _ mount _; do
        mount="$(printf '%b' "$mount")"     # spaces are written as \040
        if [ -f "$mount/Windows/System32/reg.exe" ]; then WINDOWS="$mount"; return 0; fi
    done < "$MOUNTS"
    PROBLEM="The Windows drive is not mounted here"
    return 1
}

# registry_text <key> [value]: prints a text value of the Windows registry. Without a name, the default one.
registry_text() {
    local -a value=(/ve)
    [ $# -lt 2 ] || value=(/v "$2")
    user_run timeout 20 "$WINDOWS/Windows/System32/reg.exe" query "$1" "${value[@]}" 2>/dev/null </dev/null \
        | tr -d '\r' | sed -nE 's/^ .* REG_(EXPAND_)?SZ +//p' | head -1
}

linux_path() { [ -z "$1" ] || user_run wslpath -u "$1" 2>/dev/null </dev/null; }

# windows_credential_manager: sets GCM to the program of Git for Windows, or PROBLEM to the reason why not.
windows_credential_manager() {
    local WINDOWS key folder
    local -a folders=()
    GCM=""
    windows_drive || return 1

    # Git for Windows records where it is, for this person or for everyone.
    for key in HKCU HKLM; do
        folder="$(linux_path "$(registry_text "$key\\SOFTWARE\\GitForWindows" InstallPath)")"
        [ -z "$folder" ] || folders+=("$folder")
    done
    folders+=("$WINDOWS/Program Files/Git" "$WINDOWS/Program Files (x86)/Git Credential Manager")
    for folder in "${folders[@]}"; do
        [ -d "$folder" ] || continue
        # The place inside that folder depends on the version and the processor. Since version 2.56, Git for Windows
        # keeps only a stand-in under mingw64, so that one comes last.
        GCM="$(find "$folder" -maxdepth 4 -type f \( -name git-credential-manager.exe -o -name git-credential-manager-core.exe \) 2>/dev/null | sort \
            | awk '!/\/mingw(32|64)\// { print; found = 1; exit } old == "" { old = $0 } END { if (!found && old != "") print old }')"
        [ -z "$GCM" ] || return 0
    done
    PROBLEM="Git for Windows, with its Credential Manager, was not found on this PC"
    return 1
}

probe_git_credentials() {
    local GCM
    ORIGIN=setup
    only_wsl || return 0
    if have git; then probe_with git_all_set credential.helper; fi
    if [ "$STATE" = installed ]; then
        [[ "$(user_run git config --global --includes --get-all credential.helper)" == *git-credential-manager* ]] \
            || PROBLEM="You already use another credential helper, and that was kept"
        return 0
    fi
    windows_credential_manager || STATE=skip
}
install_git_credentials() {
    local GCM PROBLEM=""
    windows_credential_manager || { reason "$PROBLEM"; return 1; }
    user_do git_credentials_install "$GCM"
}

probe_starship_config() { probe_with starship_probe; }
install_starship_config() { user_do write_file "$TARGET_HOME/.config/starship.toml" 644 < "$LIB_DIR/assets/starship.toml"; }

probe_nerd_font() { probe_with font_probe; }
install_nerd_font() {
    local -a packages=()
    command -v fc-cache >/dev/null 2>&1 || packages+=(fontconfig)
    command -v xz >/dev/null 2>&1 || packages+=(xz-utils)
    need_programs || return 1
    if [ ${#packages[@]} -gt 0 ]; then apt_update && apt_install "${packages[@]}" || return 1; fi
    user_do font_install
}

probe_lazyvim() { probe_with lazyvim_probe; }
install_lazyvim() { user_do lazyvim_install; }

probe_dotfiles() { have git && probe_with dotfiles_probe "$DOTFILES_URL"; }
install_dotfiles() { user_do dotfiles_install "$DOTFILES_URL"; }

probe_zed_gpu() { probe_with zed_probe; }
install_zed_gpu() { user_do zed_install; }

probe_default_shell() {
    local FOUND REAL
    ORIGIN=setup
    find_command zsh || return 0
    [ "$(readlink -f "$(getent passwd "$TARGET_USER" | cut -d: -f7)")" != "$REAL" ] || STATE=installed
}

install_default_shell() {
    local FOUND REAL old shell=/usr/bin/zsh
    if [ ! -x "$shell" ]; then find_command zsh && shell="$FOUND"; fi
    if ! grep -Fxq "$shell" /etc/shells; then
        { cat /etc/shells; echo "$shell"; } > "$TMP/shells"
        write_system /etc/shells "$TMP/shells" || return 1
    fi
    old="$(getent passwd "$TARGET_USER" | cut -d: -f7)"
    user_do zsh_startup && as_root usermod -s "$shell" "$TARGET_USER" || return 1
    echo "The login shell was $old. To go back: chsh -s $old"
}

# ---------------------------------------------------------------------------- WSL

probe_wsl_open() {
    ORIGIN=setup
    only_wsl || return 0
    ! have xdg-open || STATE=installed
}
install_wsl_open() { user_do write_file "$TARGET_HOME/.local/bin/xdg-open" 755 < "$LIB_DIR/assets/xdg-open"; }

# windows_vscode: sets CODE to the command of VS Code on Windows, or PROBLEM to the reason why not.
windows_vscode() {
    local WINDOWS key program file
    local -a files=()
    CODE=""
    windows_drive || return 1

    # VS Code records how to open a file with it, for this person or for everyone: "C:\...\Code.exe" "%1"
    for key in HKCU HKLM; do
        program="$(registry_text "$key\\Software\\Classes\\Applications\\Code.exe\\shell\\open\\command")"
        program="${program#\"}"
        program="$(linux_path "${program%%\"*}")"
        [ -z "$program" ] || files+=("$(dirname "$program")/bin/code")
    done
    files+=("$WINDOWS/Program Files/Microsoft VS Code/bin/code")
    for file in "${files[@]}"; do
        if [ -f "$file" ]; then CODE="$file"; return 0; fi
    done
    PROBLEM="VS Code was not found on Windows"
    return 1
}

VSCODE_COMMAND=.local/bin/code

# A VS Code for Linux is left alone. Its command has the same name.
probe_vscode_command() {
    local CODE target
    ORIGIN=setup
    only_wsl || return 0
    target="$(user_run sed -n 's/^# Opens: //p' "$TARGET_HOME/$VSCODE_COMMAND" 2>/dev/null)"
    if [ -n "$target" ]; then
        [ ! -f "$target" ] || { STATE=installed; return 0; }
    elif have code; then
        STATE=installed
        return 0
    fi
    windows_vscode || STATE=skip
}
install_vscode_command() {
    local CODE PROBLEM=""
    windows_vscode || { reason "$PROBLEM"; return 1; }
    {
        printf '#!/usr/bin/env bash\n# Written by ubuntu-dev-bootstrap: starts VS Code on Windows from Linux.\n# Opens: %s\n' "$CODE"
        printf 'windows=%q\n' "$CODE"
        cat "$LIB_DIR/assets/code"
    } | user_do write_file "$TARGET_HOME/$VSCODE_COMMAND" 755 || return 1
    # VS Code needs its own extension to work inside Linux. It belongs to VS Code on Windows.
    user_run timeout 120 "$CODE" --install-extension ms-vscode-remote.remote-wsl </dev/null \
        || reason "The WSL extension of VS Code could not be installed. Install it in VS Code, under Extensions"
}

probe_chrome_link() {
    ORIGIN=setup
    only_wsl || return 0
    if have google-chrome || have google-chrome-stable; then
        STATE=skip PROBLEM="Chrome for Linux is installed here, and the link would overwrite its files"
        return 0
    fi
    local units="$TARGET_HOME/.config/systemd/user" name=wsl-chrome-devtools-sync.service
    ! have wsl-sync-chrome-devtools || [ ! -f "$units/$name" ] || [ ! -L "$units/default.target.wants/$name" ] || STATE=installed
}
install_chrome_link() {
    user_do write_file "$TARGET_HOME/.local/bin/wsl-sync-chrome-devtools" 755 < "$LIB_DIR/assets/wsl-sync-chrome-devtools" \
        && user_do chrome_unit
}
