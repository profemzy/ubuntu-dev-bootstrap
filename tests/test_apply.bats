#!/usr/bin/env bats

# apply.sh, the interface for other programs. Nothing here installs anything on this computer: apt, sudo and the
# network are replaced, and the home folder is a temporary one.

load 'test_helper'

setup_apply() {
    setup_isolated_env
    export USER="$(id -un)"
    make_stub sudo 'exit 1'
    make_stub apt-get 'exit 0'
    make_stub curl 'exit 0'
}

need_git() { command -v git >/dev/null || skip "git not available"; }
apply() { run bash ./apply.sh "$@"; }
done_line() { printf '%s\n' "$output" | grep "^@@BOOTSTRAP_ITEM_DONE@@{\"id\":\"$1\","; }
status_of() { done_line "$1" | sed 's/^@@BOOTSTRAP_ITEM_DONE@@//' | jq -r .status; }

# A slow item whose install can be interrupted.
fake_step() { # <what install_item does>
    cat > "$TEST_TMPDIR/run.sh" <<RUN
. "$PWD/lib/core.sh"
EVENTS=true
set_user "\$(id -un)"
prepare_run
find_mise() { MISE_BIN=/bin/true; }
is_online() { return 0; }
can_be_root() { return 0; }
probe() { STATE=missing VERSION="" ORIGIN="" PROBLEM=""; [ ! -e "$TEST_TMPDIR/complete" ] || STATE=installed; }
install_item() { $1; }
run_items mise
RUN
}

# ---------------------------------------------------------------- arguments

@test "apply: --list prints every id once, and nothing else" {
    apply --list
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -gt 140 ]
    [ -z "$(printf '%s\n' "$output" | sort | uniq -d)" ]
    [ -z "$(printf '%s\n' "$output" | grep -vE '^[a-z0-9]+(-[a-z0-9]+)*$')" ]
}

@test "apply: wrong use fails before anything happens" {
    setup_apply
    local -a cases=(
        "" "--items" "--items ,jq" "--items jq,," "--items JQ" "--items ../x" "--items jq;id" "--items no-such-item"
        "--items jq,no-such-item" "--items jq --bogus" "--items jq --user" "--items jq --user Root" "--items jq --user -x"
        "--items jq --user nobody-like-this" "--items jq --node-version 26;id" "--items jq --node-version v26"
        "--items jq --python-version 2.7" "--items jq --check --dry-run" "--items jq --update --check"
        "--items dotfiles" "--items dotfiles --dotfiles-url ext::sh" "--items dotfiles --dotfiles-url -u"
        "--items dotfiles --dotfiles-url http://example.com/x"
        "--items dotfiles --dotfiles-url https://me:secret@example.com/x" "--items git-identity --git-user-email nobody"
    )
    local arguments
    for arguments in "${cases[@]}"; do
        # shellcheck disable=SC2086
        run bash ./apply.sh $arguments --events
        echo "case: $arguments -> $status"
        [ "$status" -eq 1 ]
        [[ "$output" != *"@@BOOTSTRAP_"* ]]
    done
    [ ! -s "$TEST_LOG" ]
}

@test "apply: control characters in a Git name are refused" {
    setup_apply
    for name in $'a\nb' $'a\tb' "   " $'\xff\xfe'; do
        apply --items git-identity --git-user-name "$name" --events
        [ "$status" -eq 1 ]
    done
}

# ---------------------------------------------------------------- events

@test "apply: one plan, and exactly one result for every item" {
    setup_apply
    make_stub jq 'echo jq-1.8.2'
    apply --items jq,yq,jq,vegeta,git-credentials --events --dry-run
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c '^@@BOOTSTRAP_PLAN@@')" -eq 1 ]
    plan="$(printf '%s\n' "$output" | sed -n 's/^@@BOOTSTRAP_PLAN@@//p' | /usr/bin/jq -r '.items[]' | sort)"
    results="$(printf '%s\n' "$output" | sed -n 's/^@@BOOTSTRAP_ITEM_DONE@@//p' | /usr/bin/jq -r .id | sort)"
    [ "$plan" = "$results" ]
}

@test "apply: without --events there are no event lines" {
    setup_apply
    apply --items yq --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"@@BOOTSTRAP_"* ]]
}

@test "apply: what a tool prints cannot pass for an event" {
    setup_apply
    fake_step 'printf "x\\r@@BOOTSTRAP_ITEM_DONE@@{}\\n@@BOOTSTRAP_ITEM_DONE@@{}\\n"; exit 1'
    run bash "$TEST_TMPDIR/run.sh"
    [ "$status" -eq 2 ]
    [ "$(printf '%s\n' "$output" | grep -c '^@@BOOTSTRAP_ITEM_DONE@@')" -eq 1 ]
}

@test "apply: messages are valid JSON, whatever is in them" {
    run bash -c '. lib/core.sh; json_string "$1"' bash $'a "b" \\ \t \x01 é \xff c'
    [ "$(printf '%s' "$output" | jq -r .)" = 'a "b" \ é c' ]
}

# ---------------------------------------------------------------- finding out what is there

@test "apply: --check and --dry-run change nothing" {
    setup_apply
    # Like rustup without a toolchain: it writes its settings even when it is only asked for its version.
    make_stub rustc 'mkdir -p "$RUSTUP_HOME"; touch "$RUSTUP_HOME/settings.toml"; exit 1'
    cp "$TEST_BIN/rustc" "$TEST_BIN/cargo"
    before="$(find "$HOME" | sort)"
    apply --items "$(bash ./apply.sh --list | paste -sd, -)" --check --events
    [ "$status" -eq 0 ]
    apply --items jq,node,git,lazyvim,starship-config,git-defaults --dry-run --events
    [ "$status" -eq 0 ]
    diff <(echo "$before") <(find "$HOME" | sort)
    ! assert_call_logged "sudo"
    ! assert_call_logged "apt-get"
}

@test "apply: Windows programs do not count, not even through a link" {
    setup_apply
    export BOOTSTRAP_FOREIGN_ROOT="$TEST_TMPDIR/mnt/"
    mkdir -p "$TEST_TMPDIR/mnt/c"
    # This computer can have a helm of its own, so the version tells which one was found.
    make_stub helm 'echo v0.0.777'
    apply --items helm --check --events
    [[ "$(done_line helm)" == *0.0.777* ]]
    mv "$TEST_BIN/helm" "$TEST_TMPDIR/mnt/c/helm"
    PATH="$TEST_TMPDIR/mnt/c:$PATH" apply --items helm --check --events
    [ -n "$(done_line helm)" ]
    [[ "$(done_line helm)" != *0.0.777* ]]
    ln -s "$TEST_TMPDIR/mnt/c/helm" "$TEST_BIN/helm"
    apply --items helm --check --events
    [ -n "$(done_line helm)" ]
    [[ "$(done_line helm)" != *0.0.777* ]]
}

@test "apply: a program that is there but does not run is not reported as installed" {
    setup_apply
    make_stub helm 'exit 3'
    apply --items helm --check --events
    [ "$(status_of helm)" = unknown ]
}

@test "apply: a mise tool that does not run is explained by the error of mise, not by its closing hint" {
    setup_apply
    make_stub helm 'printf "%s\n" "mise ERROR \"helm\" could not start" "mise ERROR Version: 2026.12.21" "mise ERROR Run with --verbose"; exit 1'
    apply --items helm --check --events
    [ "$(status_of helm)" = unknown ]
    [[ "$output" == *"could not start"* ]]
    [[ "$output" != *"Run with --verbose"* ]]
}

@test "apply: a command from a dependency does not stand for the package" {
    setup_apply
    make_stub ansible 'exit 0'
    make_stub dpkg-query '
case "$*" in
    -S*) echo "ansible-core: $2" ;;
    *ansible-core) echo "installed 2.20.1-1" ;;
    *ansible) [ ! -e "$HOME/complete" ] || echo "installed 13.1.0-1" ;;
esac'
    apply --items ansible --check --events
    [ "$(status_of ansible)" = missing ]
    touch "$HOME/complete"
    apply --items ansible --check --events
    [ "$(status_of ansible)" = installed ]
}

# ---------------------------------------------------------------- failures

@test "apply: never asks for a password" {
    setup_apply
    apply --items tmux-does-not-exist --events
    rm -f "$HOME/.bashrc"
    # nmap needs apt, and the sudo here refuses to work without a password.
    if command -v nmap >/dev/null; then skip "nmap is installed"; fi
    apply --items nmap --events
    [ "$status" -eq 2 ]
    [ "$(status_of nmap)" = needs-admin ]
    assert_call_logged "sudo -n true"
    ! grep -v -- "sudo -n" "$TEST_LOG" | grep "sudo"
}

@test "apply: low disk space fails the item" {
    setup_apply
    export BOOTSTRAP_MIN_FREE_MB=99999999
    apply --items starship-config --events
    [ "$status" -eq 2 ]
    [[ "$(done_line starship-config)" == *"Not enough disk space"* ]]
    [ ! -e "$HOME/.config/starship.toml" ]
}

@test "apply: other systems and old releases are refused" {
    setup_apply
    for text in 'ID=debian\nVERSION_ID="13"\nVERSION_CODENAME=trixie' 'ID=ubuntu\nVERSION_ID="22.04"\nVERSION_CODENAME=jammy' \
        'ID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_ID="21"\nUBUNTU_CODENAME=jammy'; do
        printf "$text\n" > "$TEST_TMPDIR/os-release"
        BOOTSTRAP_OS_RELEASE="$TEST_TMPDIR/os-release" apply --items starship-config --events
        [ "$status" -eq 1 ]
        [[ "$output" != *"@@BOOTSTRAP_"* ]]
    done
}

@test "apply: a failed item does not stop the others" {
    setup_apply
    export BOOTSTRAP_MIN_FREE_MB=0
    if command -v nmap >/dev/null; then skip "nmap is installed"; fi
    apply --items nmap,starship-config --events
    [ "$status" -eq 2 ]
    [ "$(status_of nmap)" = needs-admin ]
    [ "$(status_of starship-config)" = installed ]
}

@test "apply: two runs for one user do not mix" {
    setup_apply
    exec 7< "$HOME"
    flock -n 7
    apply --items starship-config --events
    [ "$status" -eq 1 ]
    [[ "$output" == *"still busy"* ]]
}

@test "apply: an interrupted item is reported as failed, and its processes are gone" {
    setup_apply
    fake_step "sleep 41.7; touch '$TEST_TMPDIR/complete'"
    for signal in TERM HUP INT; do
        env --default-signal=INT bash "$TEST_TMPDIR/run.sh" > "$TEST_TMPDIR/out" 2>&1 3>&- &
        pid=$!
        for _ in $(seq 50); do pgrep -f '^sleep 41\.7' >/dev/null && break; sleep 0.1; done
        kill "-$signal" "$pid"
        result=0; wait "$pid" || result=$?
        [ "$result" -eq 1 ]
        [ "$(grep -c '^@@BOOTSTRAP_ITEM_DONE@@.*"failed","message":"Interrupted"' "$TEST_TMPDIR/out")" -eq 1 ]
        [ "$(pgrep -fc '^sleep 41\.7')" -eq 0 ]
    done
}

@test "apply: an interrupted step does not go on with its next command" {
    setup_apply
    # The first program ends well before the step itself is reached, if they are stopped one by one.
    fake_step "sleep 43.1 & first=\$!; for _ in {1..60}; do sleep 43.2 & done; wait \$first; touch '$TEST_TMPDIR/next'"
    bash "$TEST_TMPDIR/run.sh" > "$TEST_TMPDIR/out" 2>&1 3>&- &
    pid=$!
    for _ in $(seq 100); do [ "$(pgrep -fc '^sleep 43\.')" -eq 61 ] && break; sleep 0.1; done
    kill -TERM "$pid"
    result=0; wait "$pid" || result=$?
    [ "$result" -eq 1 ]
    [ ! -e "$TEST_TMPDIR/next" ]
    [ "$(pgrep -fc '^sleep 43\.')" -eq 0 ]
}

@test "apply: the run ends when nobody reads its output any more" {
    setup_apply
    fake_step "while :; do echo busy; sleep 0.2; done"
    # Some callers switch the PIPE signal off, so that only the failed write tells.
    for way in default ignored; do
        ( [ "$way" = default ] || trap '' PIPE
          result=0; timeout 20 bash "$TEST_TMPDIR/run.sh" 2>/dev/null || result=$?
          echo "$result" > "$TEST_TMPDIR/result" ) 3>&- | head -5 >/dev/null
        for _ in $(seq 100); do [ -s "$TEST_TMPDIR/result" ] && break; sleep 0.1; done
        [ "$(cat "$TEST_TMPDIR/result")" = 1 ]
        rm "$TEST_TMPDIR/result"
    done
}

@test "apply: running again repairs what an interrupted or failed run left" {
    setup_apply
    fake_step "touch '$TEST_TMPDIR/half'; echo 'E: the tool broke' >&2; exit 1"
    run bash "$TEST_TMPDIR/run.sh"
    [ "$status" -eq 2 ]
    # The message explains, and the log has the words of the tool.
    [[ "$(done_line mise)" == *"Installing mise failed. The last error was: E: the tool broke"* ]]
    [[ "$output" == *"    E: the tool broke"* ]]

    fake_step "[ -e '$TEST_TMPDIR/half' ] && touch '$TEST_TMPDIR/complete'"
    run bash "$TEST_TMPDIR/run.sh"
    [ "$status" -eq 0 ]
    [ "$(status_of mise)" = installed ]
    run bash "$TEST_TMPDIR/run.sh"
    [ "$(status_of mise)" = already-present ]
}

@test "apply: a changed file has a dated copy next to it, and the log names both" {
    need_git
    setup_apply
    git config --global alias.x status
    cp "$HOME/.gitconfig" "$TEST_TMPDIR/before"
    apply --items git-defaults,starship-config --events
    [ "$status" -eq 0 ]
    copy="$(ls "$HOME"/.gitconfig.*.bak)"
    cmp "$copy" "$TEST_TMPDIR/before"
    # The caller reads these lines, so the format is fixed.
    [ "$(printf '%s\n' "$output" | grep -cE '^ *Backed up /.+ to /.+$')" -eq 1 ]
    printf '%s\n' "$output" | sed 's/^ *//' | grep -Fxq "Backed up $HOME/.gitconfig to $copy"
    printf '%s\n' "$output" | sed 's/^ *//' | grep -Fxq "Created $HOME/.config/starship.toml"
}

@test "apply: everything that is moved aside gets the same line" {
    setup_apply
    make_dotfiles_stubs zshrc nvim starship
    mkdir -p "$HOME/dotfiles" "$HOME/.config/nvim" "$HOME/.local/share/nvim"
    touch "$HOME/.zshrc" "$HOME/.config/starship.toml"
    echo '[ -f "$HOME/.profile" ] && . "$HOME/.profile"' > "$HOME/.zprofile"
    apply --items dotfiles --dotfiles-url https://example.com/dotfiles.git --events
    [ "$status" -eq 0 ]
    for path in dotfiles .zshrc .zprofile .config/nvim .config/starship.toml .local/share/nvim; do
        line="$(printf '%s\n' "$output" | sed 's/^ *//' | grep -F "Backed up $HOME/$path to ")"
        [ "$(printf '%s\n' "$line" | wc -l)" -eq 1 ]
        [ -e "${line#* to }" ]
    done
    printf '%s\n' "$output" | sed 's/^ *//' | grep -Fxq "Created $HOME/dotfiles"
}

@test "apply: a replaced system file gets the same line" {
    setup_apply
    make_stub sudo 'shift; "$@"'
    echo old > "$HOME/shells"
    echo new > "$HOME/new"
    run bash -c '. lib/core.sh; EVENTS=true; write_system "$HOME/shells" "$HOME/new"; write_system "$HOME/extra" "$HOME/new"; write_system "$HOME/extra" "$HOME/new"'
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 2 ]
    [[ "${lines[0]}" == "Backed up $HOME/shells to $HOME/shells."*".bak" ]]
    [ "$(cat "${lines[0]#* to }")" = old ]
    [ "${lines[1]}" = "Created $HOME/extra" ]
}

@test "apply: secrets in the environment reach a step, but not the arguments of any process" {
    setup_apply
    export MISE_GITHUB_TOKEN=token-123 OTHER_SETTING=no
    run bash -c '. lib/core.sh; set_user "$(id -un)"; PROBE_TMP=""
        user_run bash -c "env; echo END; ps -eo args | cat"'
    [[ "${output%%END*}" == *"MISE_GITHUB_TOKEN=token-123"* ]]
    [[ "${output%%END*}" != *OTHER_SETTING* ]]
    [[ "${output#*END}" != *token-123* ]]
}

# ---------------------------------------------------------------- how it is started

@test "apply: works from a read-only copy, elsewhere, without rights to execute and without an environment" {
    setup_apply
    mkdir "$TEST_TMPDIR/copy"
    cp -r apply.sh lib "$TEST_TMPDIR/copy"
    chmod -R a-xw,a+rX "$TEST_TMPDIR/copy"
    cd /
    run env -i /bin/bash "$TEST_TMPDIR/copy/apply.sh" --items jq --events --check < /dev/null
    chmod -R u+w "$TEST_TMPDIR/copy"
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c '^@@BOOTSTRAP_ITEM_DONE@@')" -eq 1 ]
}

# ---------------------------------------------------------------- settings on both sides

@test "apply: Git defaults are only set where the user has none" {
    need_git
    setup_apply
    git config --global fetch.prune false
    apply --items git-defaults --events
    [ "$(status_of git-defaults)" = installed ]
    [ "$(git config --global fetch.prune)" = false ]
    [ "$(git config --global init.defaultBranch)" = main ]
    [ "$(git config --global push.autoSetupRemote)" = true ]
    apply --items git-defaults --events
    [ "$(status_of git-defaults)" = already-present ]
}

@test "apply: Git identity keeps odd names intact and never replaces one" {
    need_git
    setup_apply
    name="Zoë \"Z\" O'Neil-Łuk \$HOME \`id\` ; # \\ 山田"
    apply --items git-identity --git-user-name "$name" --git-user-email "zoë+git@example.com" --events
    [ "$(status_of git-identity)" = installed ]
    [ "$(git config --global user.name)" = "$name" ]
    [ "$(git config --global user.email)" = "zoë+git@example.com" ]
    apply --items git-identity --git-user-name "Someone Else" --events
    [ "$status" -eq 0 ]
    [ "$(status_of git-identity)" = already-present ]
    [[ "$(done_line git-identity)" == *"You already set user.name"* ]]
    [ "$(git config --global user.name)" = "$name" ]
}

@test "apply: Git identity without a name is skipped" {
    need_git
    setup_apply
    apply --items git-identity --events
    [ "$status" -eq 0 ]
    [ "$(status_of git-identity)" = skipped ]
}

# A Windows drive with Git for Windows in an unusual place.
fake_windows() {
    export WSL_DISTRO_NAME=Ubuntu BOOTSTRAP_BINFMT="$TEST_TMPDIR/binfmt" BOOTSTRAP_MOUNTS="$TEST_TMPDIR/mounts"
    drive="$TEST_TMPDIR/my drive"
    GCM_FOLDER="$drive/Apps (x86)/Gït & Co/mingw64/bin"
    mkdir -p "$BOOTSTRAP_BINFMT" "$drive/Windows/System32" "$GCM_FOLDER"
    echo enabled > "$BOOTSTRAP_BINFMT/WSLInterop"
    printf 'C:\\134 %s 9p rw 0 0\n' "${drive// /\\040}" > "$BOOTSTRAP_MOUNTS"
    printf '#!/bin/sh\ncase "$2" in HKLM*) printf "\\r\\n    InstallPath    REG_SZ    C:\\\\\\\\Git\\r\\n";; esac\n' > "$drive/Windows/System32/reg.exe"
    printf '#!/bin/sh\necho "called $1" >> "%s"\necho username=ann\n' "$TEST_LOG" > "$GCM_FOLDER/git-credential-manager.exe"
    chmod +x "$drive/Windows/System32/reg.exe" "$GCM_FOLDER/git-credential-manager.exe"
    make_stub wslpath "echo '$drive/Apps (x86)/Gït & Co'"
}

@test "apply: Git uses the Windows Credential Manager, wherever it is" {
    need_git
    setup_apply
    fake_windows
    apply --items git-credentials --events
    [ "$status" -eq 0 ]
    [ "$(status_of git-credentials)" = installed ]
    # Git itself must be able to start it.
    run bash -c 'printf "protocol=https\nhost=example.com\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill'
    assert_call_logged "called get"
    apply --items git-credentials --events
    [ "$(status_of git-credentials)" = already-present ]
}

@test "apply: Git uses the current Credential Manager, not the stand-in in the old folder" {
    need_git
    setup_apply
    fake_windows
    root="${GCM_FOLDER%/mingw64/bin}"
    [ "$root" != "$GCM_FOLDER" ]
    mkdir -p "$root/ucrt64/bin"
    cp "$GCM_FOLDER/git-credential-manager.exe" "$root/ucrt64/bin/"
    apply --items git-credentials --events
    [ "$(status_of git-credentials)" = installed ]
    [[ "$(git config --global --get credential.helper)" == */ucrt64/bin/git-credential-manager.exe ]]
}

@test "apply: an existing credential helper stays" {
    need_git
    setup_apply
    fake_windows
    git config --global credential.helper store
    apply --items git-credentials --events
    [ "$(status_of git-credentials)" = already-present ]
    [ "$(git config --global --get-all credential.helper)" = store ]
}

@test "apply: Git credentials are skipped, with the reason, where they cannot work" {
    need_git
    setup_apply
    WSL_PROC_VERSION_FILE=/dev/null WSL_DISTRO_NAME="" apply --items git-credentials --events
    [[ "$(done_line git-credentials)" == *'"skipped","message":"Only for WSL"'* ]]
    fake_windows
    rm "$BOOTSTRAP_BINFMT/WSLInterop"
    apply --items git-credentials --events
    [[ "$(done_line git-credentials)" == *'"skipped"'*"interop is off"* ]]
    fake_windows
    rm "$GCM_FOLDER/git-credential-manager.exe"
    apply --items git-credentials --events
    [[ "$(done_line git-credentials)" == *'"skipped"'*"was not found"* ]]
    ! git config --global credential.helper
}

@test "apply: an existing Starship configuration stays" {
    setup_apply
    echo mine > "$HOME/.config/starship.toml"
    apply --items starship-config --events
    [ "$(status_of starship-config)" = already-present ]
    [ "$(cat "$HOME/.config/starship.toml")" = mine ]
}

# ---------------------------------------------------------------- verification

# mise, and tools installed with it: links that lead to mise, as its shims do.
fake_mise() { # <tool>...
    local tool
    cat > "$TEST_BIN/mise" <<'MISE'
#!/bin/sh
printf '%s\n' "$(basename "$0") $*" >> "$TEST_LOG"
case "$(basename "$0") $*" in
    "mise which --version "*|*" --version") echo 2026.12.21 ;;
    "mise which "*) echo "/tools/$2" ;;
    "mise activate "*) ;;
    *" init "*|*" hook "*|"fzf --"*) echo "STARTED=\"\$STARTED $(basename "$0")\"" ;;
esac
MISE
    chmod +x "$TEST_BIN/mise"
    export BOOTSTRAP_MISE_PROFILE="$TEST_BIN/mise"
    for tool in "$@"; do ln -s mise "$TEST_BIN/$tool"; done
}

@test "apply: tools that a shell must start get their line, once and in the right order" {
    setup_apply
    fake_mise starship direnv fzf zoxide
    printf 'export MINE=1\n' > "$HOME/.bashrc"
    chmod 600 "$HOME/.bashrc"
    apply --items zoxide,starship --check --events
    [ "$(status_of starship)" = missing ]
    apply --items zoxide,starship --events
    [ "$status" -eq 0 ]
    [ "$(status_of starship)" = installed ]
    apply --items direnv,fzf --events
    [ "$(status_of fzf)" = installed ]
    [ "$(TERM=xterm bash --rcfile "$HOME/.bashrc" -ic 'echo "$MINE$STARTED"' 2>/dev/null)" = "1 starship direnv fzf zoxide" ]
    [ -z "$(TERM=dumb bash --rcfile "$HOME/.bashrc" -ic 'echo "$STARTED"' 2>/dev/null)" ]
    [ "$(stat -c %a "$HOME/.bashrc")" = 600 ]
    # The tools were there already, so nothing was installed again.
    ! assert_call_logged "mise lock"

    before="$(cat "$HOME/.bashrc")"
    apply --items zoxide,starship,direnv,fzf --events
    [ "$(status_of zoxide)" = already-present ]
    [ "$(cat "$HOME/.bashrc")" = "$before" ]
}

@test "apply: a shell tool that the user starts, or turned off, is left alone" {
    setup_apply
    fake_mise starship direnv
    printf 'eval "$(starship init bash)"\n' > "$HOME/.bashrc"
    apply --items starship --events
    [ "$(status_of starship)" = already-present ]
    apply --items direnv --events
    [ "$(grep -c 'starship init' "$HOME/.bashrc")" -eq 1 ]
    sed -i 's/^.*direnv hook/# &/' "$HOME/.bashrc"
    before="$(cat "$HOME/.bashrc")"
    apply --items starship,direnv --events
    [ "$(status_of direnv)" = already-present ]
    [ "$(cat "$HOME/.bashrc")" = "$before" ]

    # A startup file that is a link belongs to someone's dotfiles.
    mv "$HOME/.bashrc" "$HOME/dotfile"
    : > "$HOME/dotfile"
    ln -s dotfile "$HOME/.bashrc"
    apply --items starship --events
    [ "$(status_of starship)" = already-present ]
    [ ! -s "$HOME/dotfile" ]
}

@test "apply: a new Zsh starts the same tools as Bash" {
    setup_apply
    fake_mise starship zoxide
    : > "$HOME/.bashrc"
    apply --items starship,zoxide --events
    run bash -c '. lib/core.sh; set_user "$(id -un)"; user_do zsh_startup; user_do shell_tools_ready starship'
    [ "$status" -eq 0 ]
    grep -q 'starship init zsh' "$HOME/.zshrc"
    grep -q 'zoxide init zsh' "$HOME/.zshrc"
    ! grep -q 'direnv' "$HOME/.zshrc"
}

@test "apply: Google Cloud without its cluster sign-in is completed, or explained" {
    setup_apply
    make_stub gcloud 'echo "Google Cloud SDK 596.0.2"'
    apply --items gcloud --check --events
    [ "$(status_of gcloud)" = installed ]
    [[ "$output" == *"components install gke-gcloud-auth-plugin"* ]]
    # From the package, the setup can add it.
    run bash -c '. lib/core.sh; load_items; set_user "$(id -un)"; package_of() { echo google-cloud-cli; }
        package_version() { [ "$1" != google-cloud-cli ] || echo 596.0.2; }
        probe gcloud; echo "$STATE"; MODE=update; probe gcloud; echo "$STATE"'
    [ "${lines[0]}" = missing ]
    [ "${lines[1]}" = installed ]
}

# VS Code on the Windows drive of fake_windows.
fake_vscode() {
    CODE_FOLDER="$drive/Users/Zoë B/VS Code"
    mkdir -p "$CODE_FOLDER/bin"
    printf '#!/bin/sh\nprintf "windows-code %%s\\n" "$*" >> "%s"\n' "$TEST_LOG" > "$CODE_FOLDER/bin/code"
    chmod +x "$CODE_FOLDER/bin/code"
    printf '#!/bin/sh\ncase "$2" in HKCU*Code.exe*) printf "\\r\\n    (Standard)    REG_SZ    \\"C:\\\\\\\\VS Code\\\\\\\\Code.exe\\" \\"%%%%1\\"\\r\\n";; esac\n' > "$drive/Windows/System32/reg.exe"
    make_stub wslpath "[ \"\$2\" = 'C:\\VS Code\\Code.exe' ] && echo '$CODE_FOLDER/Code.exe'"
}

@test "apply: the code command opens VS Code on Windows" {
    command -v code >/dev/null && skip "VS Code is on this computer"
    setup_apply
    fake_windows
    fake_vscode
    apply --items vscode-command --events
    [ "$(status_of vscode-command)" = installed ]
    assert_call_logged "windows-code --install-extension ms-vscode-remote.remote-wsl"
    (cd "$HOME" && env -u VSCODE_IPC_HOOK_CLI "$HOME/.local/bin/code" "my folder" .)
    assert_call_logged "windows-code my folder ."
    apply --items vscode-command --events
    [ "$(status_of vscode-command)" = already-present ]

    # Inside a terminal of VS Code, its own command is used.
    make_stub code ':'
    VSCODE_IPC_HOOK_CLI=/x PATH="$HOME/.local/bin:$PATH" "$HOME/.local/bin/code" inside
    assert_call_logged "$TEST_BIN/code inside"
    ! assert_call_logged "windows-code inside"
    rm "$TEST_BIN/code"

    # VS Code was installed again, in another place.
    mv "$CODE_FOLDER" "$drive/moved"
    run "$HOME/.local/bin/code" .
    [ "$status" -eq 1 ]
    [[ "$output" == *"Run the setup again"* ]]
    apply --items vscode-command --events
    [ "$(status_of vscode-command)" = skipped ]
    [[ "$output" == *"VS Code was not found on Windows"* ]]
}

@test "apply: another code command stays" {
    setup_apply
    fake_windows
    fake_vscode
    make_stub code ':'
    apply --items vscode-command --events
    [ "$(status_of vscode-command)" = already-present ]
    [ ! -e "$HOME/.local/bin/code" ]
}

@test "apply: a tool without a published checksum is refused" {
    setup_apply
    printf '[[tools."aqua:x/y"]]\nversion = "1.0"\n[tools."aqua:x/y"."platforms.linux-x64"]\nurl = "https://example.com/y"\n' > "$HOME/lock"
    run bash lib/user.sh lock_evidence "$HOME/lock" linux-x64
    [[ "$output" != *signature* && "$output" != *checksum* && "$output" != *digest* ]]
}

@test "apply: a repository key with another fingerprint is refused" {
    command -v gpg >/dev/null || skip "gpg not available"
    setup_apply
    make_stub curl 'while [ $# -gt 1 ]; do [ "$1" != -o ] || out="$2"; shift; done; [ "$out" = /dev/null ] || cat "'"$PWD"'/lib/keys/aws-cli.asc" > "$out"'
    run bash -c '. lib/core.sh; TMP="$HOME"; CODENAME=noble DEB_ARCH=arm64; add_repository mise'
    [ "$status" -ne 0 ]
    [[ "$output" == *"is not the expected one"* ]]
    ! assert_call_logged "sudo"
}

@test "apply: a changed Amazon download is refused" {
    command -v gpg >/dev/null || skip "gpg not available"
    setup_apply
    echo changed > "$HOME/file"
    echo "not a signature" > "$HOME/file.sig"
    run bash -c '. lib/core.sh; TMP="$HOME"; aws_verify aws-cli.asc FB5DB77FD5C118B80511ADA8A6310ACC4672475C "$HOME/file" "$HOME/file.sig"'
    [ "$status" -ne 0 ]
    [[ "$output" == *"not valid"* ]]
}

@test "apply: a half copied font does not count as installed" {
    setup_apply
    make_stub fc-list 'echo "$HOME/.local/share/fonts/JetBrainsMonoNLNerdFont-Regular.ttf: JetBrainsMonoNL Nerd Font:style=Regular"'
    apply --items nerd-font --check --events
    [ "$(status_of nerd-font)" = missing ]
    make_stub fc-list 'echo "/usr/share/fonts/JetBrainsMonoNerdFont-Regular.ttf: JetBrainsMono Nerd Font:style=Regular"'
    apply --items nerd-font --check --events
    [ "$(status_of nerd-font)" = installed ]
}

@test "apply: the author's repository is used only where Ubuntu has no package" {
    setup_apply
    fake_step 'echo "$1 ${ITEM_METHOD[$1]} ${ITEM_SOURCE[$1]}" > "'"$TEST_TMPDIR"'/complete"'
    sed -i 's/^run_items mise$/apt_update() { :; }\npackage_exists() { [ -n "${IN_UBUNTU:-}" ]; }\nrun_items "$1"/' "$TEST_TMPDIR/run.sh"
    IN_UBUNTU=yes run bash "$TEST_TMPDIR/run.sh" trippy
    [ "$(cat "$TEST_TMPDIR/complete")" = "trippy apt trippy" ]
    rm "$TEST_TMPDIR/complete"
    run bash "$TEST_TMPDIR/run.sh" trippy
    [ "$(status_of trippy)" = installed ]
    [ "$(cat "$TEST_TMPDIR/complete")" = "trippy repo trippy:trippy" ]
    rm "$TEST_TMPDIR/complete"
    run bash "$TEST_TMPDIR/run.sh" nmap
    [ "$(status_of nmap)" = skipped ]
    [[ "$(done_line nmap)" == *"has no package for it"* ]]
    [ ! -e "$TEST_TMPDIR/complete" ]
}

# ---------------------------------------------------------------- the tables

@test "tables: every row is complete and every requirement exists" {
    run bash -c '
        . lib/core.sh
        while IFS="|" read -r id name text method source commands args archs needs libraries extra; do
            case "$id" in ""|"#"*) continue ;; esac
            [ -n "$name" ] && [ -z "$extra" ] || echo "$id: wrong number of columns"
            [[ "$archs" =~ ^(all|x64|arm64)$ ]] || echo "$id: architecture $archs"
            case "$method" in
                apt) [ -n "$source" ] && [ -n "$commands" ] || echo "$id: incomplete" ;;
                repo) grep -q "^${source%%:*}|" lib/repos.conf || echo "$id: unknown repository" ;;
                mise) [[ "$source" == ?*@?* && ",$needs," == *,mise,* ]] || echo "$id: incomplete" ;;
                custom) declare -F "install_${id//-/_}" >/dev/null || echo "$id: no function" ;;
                *) echo "$id: method $method" ;;
            esac
            for need in ${needs//,/ }; do is_item "$need" || echo "$id: needs unknown $need"; done
        done < lib/items.conf
        while IFS="|" read -r name uri suite components key fingerprint; do
            case "$name" in ""|"#"*) continue ;; esac
            [[ "$uri" == https://* && "$key" == https://* && "$fingerprint" =~ ^[0-9A-F]{40}$ ]] || echo "$name: repository"
        done < lib/repos.conf'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "scripts: nothing is piped from the network into a shell" {
    ! grep -nE '(curl|wget)[^#]*\|[[:space:]]*(sudo )?(ba|z)?sh' apply.sh install-*.sh lib/*.sh
}
