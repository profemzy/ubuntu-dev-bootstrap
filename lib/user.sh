# shellcheck shell=bash
# Everything that touches the user's home folder. core.sh runs this text as the target user, never as root,
# after backup.sh, with a clean environment and the root folder as working directory, so no project settings are read.
#
# Lines that start with "!! " are the reason or the note that the item reports.

set -uo pipefail

fail() { echo "!! $1"; exit 1; }
note() { echo "!! $1"; }

STAMP="${RUN_STAMP:-$(date +%Y%m%d%H%M%S)}"
CURL_OPTIONS=(--proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 20)
PROFILE_SCRIPT=/etc/profile.d/ubuntu-dev-bootstrap.sh
WORK=""
NEW_FILES=()
finish() {
    local file
    [ -z "$WORK" ] || rm -rf -- "$WORK"
    for file in "${NEW_FILES[@]}"; do [ ! -e "$file" ] || say_created "$file"; done
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

# Call this before changing a file. It keeps a dated copy next to it, and one per run holds what was there before.
# A file that does not exist yet is reported at the end, if it was really created.
backup_file() {
    local target="$1.$STAMP.bak"
    if [ ! -e "$1" ]; then NEW_FILES+=("$1"); return 0; fi
    [ ! -e "$target" ] || return 0
    cp -aL -- "$1" "$target" || fail "Could not back up $1"
    say_backed_up "$1" "$target"
}

# write_file <path> <mode>: replaces a file with standard input, keeping a copy of the old one.
write_file() {
    local path="$1" mode="$2" new
    mkdir -p "$(dirname "$path")" || fail "Could not create $(dirname "$path")"
    new="$(mktemp "$path.XXXXXX")" || fail "Could not write $path"
    if ! cat > "$new" || ! chmod "$mode" "$new"; then
        rm -f "$new"
        fail "Could not write $path"
    fi
    if [ ! -L "$path" ] && cmp -s "$new" "$path"; then
        rm -f "$new"
        chmod "$mode" "$path"
        return 0
    fi
    backup_file "$path"
    mv -f "$new" "$path" || fail "Could not write $path"
}

# ---------------------------------------------------------------------------- mise

# mise_lock <folder> <key> <version> <platform>: records what mise would install, without installing it.
# In merge mode mise leaves the checksum out when nobody published one. In its default mode it would download
# the file, hash it, and record that hash as if it had been published.
mise_lock() {
    printf '[settings]\nlockfile = true\n[tools]\n"%s" = "%s"\n' "$2" "$3" > "$1/config.toml" || return 1
    MISE_CONFIG_DIR="$1" MISE_LOCKFILE_MODE=merge "$MISE_BIN" lock --global --platform "$4" "$2"
}

# lock_evidence <lock file> <platform>: signature, digest, checksum or none.
# "digest" was stored by the release host. "checksum" has no source in the file, see mise_is_honest.
lock_evidence() {
    awk -v platform="platforms.$2" '
        /^\[/                             { here = index($0, platform) > 0 }
        /^(uv|aube) = .*sha256:/          { graph = 1 }
        here && /^provenance = /          { signature = 1 }
        here && /^signer = /              { signature = 1 }
        here && /^checksum_source = /     { digest = 1 }
        here && /^checksum = "sha(256|512):/ { checksum = 1 }
        END { print signature ? "signature" : graph || digest ? "digest" : checksum ? "checksum" : "none" }
    ' "$1"
}

# mkcert 1.4.4 has no published checksum. If this mise reports one, it made it up, and its other
# plain checksums prove nothing either.
mise_is_honest() {
    local marker="$PROBE_TMP/mise-honest" folder="$WORK/canary"
    if [ ! -e "$marker" ]; then
        mkdir -p "$folder"
        mise_lock "$folder" aqua:FiloSottile/mkcert 1.4.4 "$1" >/dev/null 2>&1 || return 1
        grep -q '^version = "1.4.4"' "$folder/mise.lock" || return 1
        [ "$(lock_evidence "$folder/mise.lock" "$1")" = none ] || return 1
        : > "$marker"
    fi
}

# mise_install <key> <version> <platform>
mise_install() {
    local key="$1" spec="$2" platform="$3" lock evidence config tool python
    WORK="$(mktemp -d)" || fail "Could not create a temporary folder"
    lock="$WORK/mise.lock"
    # The temporary settings hide the user's other tools, but Python and npm packages are installed with these.
    for tool in uv node python; do
        ! tool="$("$MISE_BIN" which "$tool" 2>/dev/null)" || PATH="$(dirname "$tool"):$PATH"
    done

    mise_lock "$WORK" "$key" "$spec" "$platform" || exit 1
    [ -s "$lock" ] || fail "mise found no release for this computer"
    evidence="$(lock_evidence "$lock" "$platform")"
    case "$evidence" in
        signature|digest) ;;
        checksum) mise_is_honest "$platform" || fail "This version of mise cannot show where its checksum came from. Update ubuntu-dev-bootstrap" ;;
        *) fail "No published checksum, signature or attestation, so it was not installed" ;;
    esac
    echo "Verified by: $evidence"

    # mise builds a Python tool with a Python of its own, which must be named here too. It is added after the
    # evidence was judged, so that its checksum cannot stand in for the one of the tool.
    if [[ "$key" == pypi:* ]]; then
        python="$("$MISE_BIN" which --version python 2>/dev/null | head -1)"
        [ -n "$python" ] || fail "It needs the Python of mise. Install it with: mise use --global python"
        printf 'python = "%s"\n' "$python" >> "$WORK/config.toml"
        MISE_CONFIG_DIR="$WORK" MISE_LOCKFILE_MODE=merge "$MISE_BIN" lock --global --platform "$platform" python || exit 1
    fi

    # A locked install refuses anything that does not match the record, before it is unpacked.
    MISE_CONFIG_DIR="$WORK" MISE_LOCKFILE_MODE=merge MISE_LOCKED_REQUIRE_CHECKSUM=true \
        "$MISE_BIN" install --locked "$key" || exit 1

    # The setting holds what was asked for, such as "latest", which lets "mise upgrade" work. "mise use" is not
    # used, because it can install again, without the record.
    config="$HOME/.config/mise/config.toml"
    backup_file "$config"
    mkdir -p "$(dirname "$config")" && touch "$config" || fail "Could not write $config"
    export MISE_OFFLINE=1
    "$MISE_BIN" config set --file "$config" "tools.$key" "$spec" && "$MISE_BIN" reshim || fail "Could not write the setting to $config"
}

# Tools from mise reach every shell through $PROFILE_SCRIPT. Interactive shells also follow project versions.
shell_block() { # <file> <shell>
    local file="$1"
    if [ -L "$file" ]; then
        echo "$file is a link, so it was left alone"
        return 0
    fi
    if grep -Eq 'mise activate|>>> ubuntu-dev-bootstrap >>>' "$file" 2>/dev/null; then return 0; fi
    backup_file "$file"
    cat >> "$file" <<BLOCK || fail "Could not write $file"

# >>> ubuntu-dev-bootstrap >>>
[ -r $PROFILE_SCRIPT ] && . $PROFILE_SCRIPT
command -v mise >/dev/null 2>&1 && eval "\$(mise activate $2)"
# <<< ubuntu-dev-bootstrap <<<
BLOCK
    echo "Added mise to $file"
}

mise_shells() {
    [ ! -f "$HOME/.bashrc" ] || shell_block "$HOME/.bashrc" bash
    [ ! -f "$HOME/.zshrc" ] || shell_block "$HOME/.zshrc" zsh
}

# Tools that do nothing until the shell starts them, in the order they need: zoxide wants to be the last.
SHELL_TOOLS=(starship direnv fzf zoxide)
TOOLS_BEGIN='# >>> ubuntu-dev-bootstrap tools >>>'
TOOLS_END='# <<< ubuntu-dev-bootstrap tools <<<'

shell_tool_pattern() { # <tool>: what its start looks like, whoever wrote it
    case "$1" in
        starship|zoxide) echo "$1 init" ;;
        direnv) echo "direnv hook" ;;
        fzf) echo 'fzf --(bash|zsh)|fzf[^ ]*/(key-bindings|completion)\.|\.fzf\.(bash|zsh)' ;;
    esac
}

shell_tool_line() { # <tool> <shell>
    local start
    case "$1" in
        starship|zoxide) start="$1 init $2" ;;
        direnv) start="direnv hook $2" ;;
        fzf) start="fzf --$2" ;;
    esac
    # shellcheck disable=SC2016  # the shell that reads the file expands it
    printf '[ "$TERM" = dumb ] || ! command -v %s >/dev/null 2>&1 || eval "$(%s)"\n' "$1" "$start"
}

# The startup files that this project may change: those that exist, and are not part of someone's dotfiles.
own_startup_files() { # prints "<shell> <file>"
    local shell
    for shell in bash zsh; do
        [ ! -f "$HOME/.${shell}rc" ] || [ -L "$HOME/.${shell}rc" ] || echo "$shell $HOME/.${shell}rc"
    done
}

# A line that the user turned into a comment counts as well, so that it stays off.
shell_tools_ready() { # <tool>
    local shell file
    while read -r shell file; do
        grep -Eq "$(shell_tool_pattern "$1")" "$file" || return 1
    done < <(own_startup_files)
}

# All tools share one block. Its lines are kept as they are, and the new one goes to its place among them.
shell_tools_add() { # <tool>...
    local shell file tool line block
    while read -r shell file; do
        block=""
        for tool in "${SHELL_TOOLS[@]}"; do
            line="$(sed -n "/^$TOOLS_BEGIN\$/,/^$TOOLS_END\$/p" "$file" | grep -E "$(shell_tool_pattern "$tool")")"
            if [ -z "$line" ] && [[ " $* " == *" $tool "* ]] && ! grep -Eq "$(shell_tool_pattern "$tool")" "$file"; then
                line="$(shell_tool_line "$tool" "$shell")"
                echo "Added $tool to $file"
            fi
            [ -z "$line" ] || block+="$line"$'\n'
        done
        [ -n "$block" ] || continue
        {
            sed "/^$TOOLS_BEGIN\$/,/^$TOOLS_END\$/d" "$file"
            printf '%s\n# Put a # in front of a line to turn it off.\n%s%s\n' "$TOOLS_BEGIN" "$block" "$TOOLS_END"
        } | write_file "$file" "$(stat -c %a "$file")"
    done < <(own_startup_files)
}

# Zsh does not read /etc/profile.d, so a new Zsh user needs a file that does.
zsh_startup() {
    local tool started
    local -a tools=()
    shell_block "$HOME/.zshrc" zsh
    started="$(sed -n "/^$TOOLS_BEGIN\$/,/^$TOOLS_END\$/p" "$HOME/.bashrc" 2>/dev/null)"
    for tool in "${SHELL_TOOLS[@]}"; do
        ! grep -Eq "$(shell_tool_pattern "$tool")" <<< "$started" || tools+=("$tool")
    done
    [ ${#tools[@]} -eq 0 ] || shell_tools_add "${tools[@]}"
}

rust_toolchain() {
    rustup default stable || exit 1
}

# ---------------------------------------------------------------------------- Git

git_has() { git config --global --includes --get-all "$1" >/dev/null 2>&1; }

git_file() {
    if [ ! -e "$HOME/.gitconfig" ] && [ -e "$HOME/.config/git/config" ]; then echo "$HOME/.config/git/config"
    else echo "$HOME/.gitconfig"; fi
}

# git_fill <name> <value> [<name> <value>...]: sets what the user has not set. A value the user chose stays.
git_fill() {
    backup_file "$(git_file)"
    while [ $# -ge 2 ]; do
        if ! git_has "$1"; then
            git config --global "$1" "$2" || fail "Could not change the Git settings"
            echo "Set $1"
        fi
        shift 2
    done
}

git_all_set() {
    local name
    for name in "$@"; do git_has "$name" || exit 1; done
}

# Tells whether what Git uses differs from what was asked for. Prints the names that do.
git_differs() { # <name> <value>...
    while [ $# -ge 2 ]; do
        ! git_has "$1" || [ "$(git config --global --includes --get "$1")" = "$2" ] || echo "$1"
        shift 2
    done
}

git_credentials_install() { # <path of the Windows program>
    # Git hands an absolute path to a shell, so everything unusual in it needs a backslash.
    local escaped
    escaped="$(printf '%s' "$1" | sed 's/[^A-Za-z0-9_/.:-]/\\&/g')"
    # The second setting is what Microsoft documents for Azure DevOps, where the account is part of the address.
    git_fill credential.helper "$escaped" credential.https://dev.azure.com.useHttpPath true
}

# ---------------------------------------------------------------------------- personal setup

font_probe() {
    [ -f "$HOME/.local/share/fonts/JetBrainsMonoNerdFont-Regular.ttf" ] && return 0
    command -v fc-list >/dev/null 2>&1 && grep -Eq '/JetBrains ?Mono(NerdFont-Regular| Regular Nerd Font Complete)\.' < <(fc-list 2>/dev/null)
}

font_install() {
    local base=https://github.com/ryanoasis/nerd-fonts/releases/latest/download fonts="$HOME/.local/share/fonts"
    WORK="$(mktemp -d)" || fail "Could not create a temporary folder"
    curl "${CURL_OPTIONS[@]}" -o "$WORK/SHA-256.txt" "$base/SHA-256.txt" || fail "Could not download the font checksums"
    curl "${CURL_OPTIONS[@]}" -o "$WORK/JetBrainsMono.tar.xz" "$base/JetBrainsMono.tar.xz" || fail "Could not download the font"
    grep -E '^[0-9a-f]{64}  JetBrainsMono\.tar\.xz$' "$WORK/SHA-256.txt" > "$WORK/expected" || fail "No published checksum for the font"
    (cd "$WORK" && sha256sum -c expected) || fail "The font does not match its published checksum"
    mkdir -p "$fonts" "$WORK/fonts" && tar -xJf "$WORK/JetBrainsMono.tar.xz" -C "$WORK/fonts" --wildcards '*.ttf' || fail "Could not unpack the font"
    # The file that font_probe looks for comes last, so that a half finished copy is not taken for a font.
    mv "$WORK/fonts/JetBrainsMonoNerdFont-Regular.ttf" "$WORK/" || fail "The font is not in the download"
    cp "$WORK"/fonts/*.ttf "$fonts/" && cp "$WORK/JetBrainsMonoNerdFont-Regular.ttf" "$fonts/.regular.tmp" \
        && mv "$fonts/.regular.tmp" "$fonts/JetBrainsMonoNerdFont-Regular.ttf" || fail "Could not write to $fonts"
    ! command -v fc-cache >/dev/null 2>&1 || fc-cache -f "$fonts"
}

starship_probe() { [ -e "$HOME/.config/starship.toml" ] || [ -L "$HOME/.config/starship.toml" ]; }

is_lazyvim() { grep -qs LazyVim "$HOME/.config/nvim/init.lua"; }

lazyvim_probe() { [ -L "$HOME/.config/nvim" ] || is_lazyvim; }

# The starter is pinned to a commit: Git checks that the files match it.
LAZYVIM_REPO=https://github.com/LazyVim/starter
LAZYVIM_COMMIT=803bc181d7c0d6d5eeba9274d9be49b287294d99

lazyvim_install() {
    local dir="$HOME/.config/nvim"
    # Next to its final place, so that moving it there is one step.
    mkdir -p "$HOME/.config" && WORK="$(mktemp -d "$HOME/.config/.lazyvim.XXXXXX")" || fail "Could not create a temporary folder"
    git init -q "$WORK/nvim" && git -C "$WORK/nvim" fetch -q --depth 1 "$LAZYVIM_REPO" "$LAZYVIM_COMMIT" \
        && git -C "$WORK/nvim" checkout -q "$LAZYVIM_COMMIT" || fail "Could not download the LazyVim starter"
    rm -rf "$WORK/nvim/.git"
    if [ -e "$dir" ]; then
        mv "$dir" "$dir.backup.$STAMP" || fail "Could not back up $dir"
        say_backed_up "$dir" "$dir.backup.$STAMP"
    else
        NEW_FILES+=("$dir")
    fi
    mv "$WORK/nvim" "$dir" || fail "Could not write $dir"
}

ZED_FILE="$HOME/.config/environment.d/zed.conf"
zed_probe() { grep -qsx 'ZED_ALLOW_EMULATED_GPU=1' "$ZED_FILE"; }
zed_install() {
    { [ ! -f "$ZED_FILE" ] || grep -v '^ZED_ALLOW_EMULATED_GPU=' "$ZED_FILE"; echo 'ZED_ALLOW_EMULATED_GPU=1'; } | write_file "$ZED_FILE" 644
}

# The same repository can be written as https://host/a/b.git, git@host:a/b or ssh://git@host/a/b.
repository_name() {
    printf '%s\n' "$1" | sed -E 's#^[a-z+]+://##; s#^[^@/]*@##; s#:#/#; s#/+$##; s#\.git$##'
}

DOTFILES="$HOME/dotfiles"
# shellcheck disable=SC2016  # the line is written as it stands
ZPROFILE_LINE='[ -f "$HOME/.profile" ] && . "$HOME/.profile"'

dotfiles_probe() { # [address]
    [ -d "$DOTFILES/.git" ] && [ -f "$HOME/.zprofile" ] || return 1
    if [ -n "${1:-}" ]; then
        [ "$(repository_name "$(git -C "$DOTFILES" remote get-url origin 2>/dev/null)")" = "$(repository_name "$1")" ] || return 1
    fi
    [ ! -d "$DOTFILES/zshrc" ] || [ -L "$HOME/.zshrc" ] || return 1
    [ ! -d "$DOTFILES/nvim" ] || [ -L "$HOME/.config/nvim" ] || return 1
    [ ! -d "$DOTFILES/starship" ] || [ -L "$HOME/.config/starship.toml" ] || return 1
}

set_aside() { # <path>: moves something of the user's out of the way
    [ -e "$1" ] && [ ! -L "$1" ] || return 0
    mv "$1" "$1.pre-dotfiles.$STAMP" || fail "Could not back up $1"
    say_backed_up "$1" "$1.pre-dotfiles.$STAMP"
}

dotfiles_install() { # <address>
    local url="$1" current package
    cd "$HOME" || fail "Could not open $HOME"

    if [ -d "$DOTFILES/.git" ]; then
        current="$(git -C "$DOTFILES" remote get-url origin 2>/dev/null || true)"
        if [ "$(repository_name "$current")" = "$(repository_name "$url")" ]; then
            echo "Repository 'dotfiles' already exists with correct remote. Skipping clone"
        else
            echo "Repository 'dotfiles' came from another address"
            set_aside "$DOTFILES"
        fi
    elif [ -e "$DOTFILES" ]; then
        echo "'dotfiles' exists but is not a git repository"
        set_aside "$DOTFILES"
    fi
    if [ ! -d "$DOTFILES" ]; then
        if ! git clone "$url" "$DOTFILES"; then
            echo "If using a private repository, ensure you have access credentials configured"
            fail "Failed to clone the dotfiles repository"
        fi
        say_created "$DOTFILES"
    fi

    # Without this, stow would link the whole folder.
    mkdir -p "$HOME/.config"
    if ! grep -Fqsx "$ZPROFILE_LINE" "$HOME/.zprofile"; then
        backup_file "$HOME/.zprofile"
        printf '%s\n' "$ZPROFILE_LINE" >> "$HOME/.zprofile"
    fi
    # The .zshrc now belongs to the dotfiles, so this is where Zsh learns about the tools installed with mise.
    if ! grep -Fqs "$PROFILE_SCRIPT" "$HOME/.zprofile"; then
        backup_file "$HOME/.zprofile"
        printf '%s\n' "[ -r $PROFILE_SCRIPT ] && . $PROFILE_SCRIPT" >> "$HOME/.zprofile"
    fi

    [ ! -d "$DOTFILES/zshrc" ] || set_aside "$HOME/.zshrc"
    [ ! -d "$DOTFILES/starship" ] || set_aside "$HOME/.config/starship.toml"
    if [ -d "$DOTFILES/nvim" ] && [ ! -L "$HOME/.config/nvim" ]; then
        # Plugins of the old configuration would clash with the new one. They are kept, not deleted.
        set_aside "$HOME/.config/nvim"
        set_aside "$HOME/.local/share/nvim"
        set_aside "$HOME/.cache/nvim"
    fi

    cd "$DOTFILES" || fail "Could not open $DOTFILES"
    for package in zshrc nvim starship; do
        [ -d "$package" ] || continue
        stow --restow "$package" || fail "Failed to stow: $package"
        echo "Applied: $package"
    done
}

# ---------------------------------------------------------------------------- WSL

CHROME_BIN="$HOME/.local/bin/wsl-sync-chrome-devtools"
CHROME_UNIT="$HOME/.config/systemd/user/wsl-chrome-devtools-sync.service"

chrome_unit() {
    write_file "$CHROME_UNIT" 644 <<UNIT
[Unit]
Description=Sync Windows Chrome DevToolsActivePort for WSL browser automation

[Service]
Type=simple
ExecStart=$CHROME_BIN --watch
Restart=on-failure
RestartSec=5
Nice=10
MemoryMax=32M

[Install]
WantedBy=default.target
UNIT
    "$CHROME_BIN" || true

    local state=""
    if command -v systemctl >/dev/null 2>&1; then
        # "degraded" only means that some other service failed.
        state="$(systemctl --user is-system-running 2>/dev/null)" && state="${state:-running}"
    fi
    case "$state" in
        running|degraded|starting)
            systemctl --user daemon-reload && systemctl --user enable --now wsl-chrome-devtools-sync.service \
                || fail "Could not start wsl-chrome-devtools-sync.service"
            ;;
        *)
            # What "systemctl --user enable" does. It starts with the next session, if systemd is on.
            mkdir -p "$(dirname "$CHROME_UNIT")/default.target.wants"
            ln -sfn "$CHROME_UNIT" "$(dirname "$CHROME_UNIT")/default.target.wants/$(basename "$CHROME_UNIT")"
            ;;
    esac
    # Written last: it is what makes the link count as installed.
    note "Works while a WSL window is open. Needs mirrored networking in .wslconfig and remote debugging turned on in Chrome (chrome://inspect/#remote-debugging)"
}

"$@"
