#!/usr/bin/env bats

# Test suite for idempotent behavior
# These tests verify that re-running skips installed components

load 'test_helper'

@test "idempotence: dry-run marks stubbed installed zsh as already installed" {
    setup_isolated_env
    make_stub zsh 'exit 0'

    run ./install-all.sh --dry-run --profile minimal --zsh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "Zsh..." ]]
    [[ "$output" =~ "Already installed, skipping" ]]
}

@test "idempotence: dry-run summary reports zsh as skipped when installed" {
    setup_isolated_env
    make_stub zsh 'exit 0'

    run ./install-all.sh --dry-run --profile minimal --zsh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "Already installed / skipped:" ]]
    [[ "$output" =~ "  - Zsh" ]]
}

@test "idempotence: dry-run leaves nothing behind when rustup has no toolchain" {
    setup_isolated_env
    make_stub rustc 'folder="${RUSTUP_HOME:-$HOME/.rustup}"; mkdir -p "$folder"; touch "$folder/settings.toml"; exit 1'
    before="$(find "$HOME" | sort)"
    run ./install-all.sh --dry-run
    [ "$status" -eq 0 ]
    assert_call_logged "rustc --version"
    diff <(echo "$before") <(find "$HOME" | sort)
}

@test "idempotence: profile filtering prevents redundant installs" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "DevOps tools..." ]]
    [[ "$output" =~ "Not included in 'minimal' profile" ]]
}

@test "idempotence: --skip prevents installation of specified component" {
    run ./install-all.sh --skip docker --dry-run --profile full
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipped by user (--skip docker)" ]]
}

@test "idempotence: install-nodejs.sh skips without sudo when node exists" {
    setup_isolated_env
    make_stub node 'echo "v25.0.0"'
    make_stub sudo 'exit 99'

    run ./install-nodejs.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already installed" ]]
    ! assert_call_logged "sudo"
}

@test "idempotence: install-ruby.sh skips without sudo when ruby exists" {
    setup_isolated_env
    make_stub ruby 'echo "ruby 3.4.0"'
    make_stub sudo 'exit 99'

    run ./install-ruby.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already installed" ]]
    ! assert_call_logged "sudo"
}

@test "idempotence: set-shell.sh checks account database instead of \$SHELL" {
    setup_isolated_env
    make_stub zsh 'exit 0'
    make_stub getent "echo \"user:x:1000:1000::/home/user:$TEST_BIN/zsh\""
    make_stub chsh 'exit 99'
    export SHELL="/bin/bash"

    run ./set-shell.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already your default shell" ]]
    ! assert_call_logged "chsh"
}

@test "idempotence: set-shell.sh --non-interactive prints instructions without calling chsh" {
    setup_isolated_env
    make_stub zsh 'exit 0'
    make_stub getent 'echo "user:x:1000:1000::/home/user:/bin/bash"'
    make_stub sudo 'cat > /dev/null'
    make_stub chsh 'exit 99'

    run ./set-shell.sh --non-interactive

    [ "$status" -eq 0 ]
    [[ "$output" =~ "chsh -s" ]]
    ! assert_call_logged "chsh"
}

@test "idempotence: set-shell.sh falls back to manual instructions when headless under setsid" {
    command -v setsid &>/dev/null || skip "setsid not available"
    setup_isolated_env
    make_stub zsh 'exit 0'
    make_stub getent 'echo "user:x:1000:1000::/home/user:/bin/bash"'
    make_stub sudo 'cat > /dev/null'
    make_stub chsh 'exit 99'

    run bash -c 'echo | setsid ./set-shell.sh'

    [ "$status" -eq 0 ]
    [[ "$output" =~ "chsh -s" ]]
    ! assert_call_logged "chsh"
}

@test "idempotence: install-all.sh skips dotfiles when custom repo only provides zshrc" {
    setup_isolated_env
    mkdir -p "$HOME/dotfiles/.git" "$HOME/dotfiles/zshrc" "$HOME/.config/nvim"
    touch "$HOME/dotfiles/zshrc/.zshrc" "$HOME/.zprofile"
    ln -s "$HOME/dotfiles/zshrc/.zshrc" "$HOME/.zshrc"
    echo "-- LazyVim" > "$HOME/.config/nvim/init.lua"

    run ./install-all.sh --profile minimal --dry-run

    [ "$status" -eq 0 ]
    clean="$(printf '%s\n' "$output" | strip_ansi)"
    printf '%s\n' "$clean" | awk '
        index($0, "Dotfiles...") { found=1; getline; if (index($0, "Already installed, skipping")) { ok=1; exit 0 } else { exit 1 } }
        END { exit (found && ok) ? 0 : 1 }
    '
}

@test "idempotence: install-lazyvim.sh preserves symlinked ~/.config/nvim" {
    setup_isolated_env
    make_stub nvim 'echo "NVIM v0.11.0"'
    ln -s "$HOME/dotfiles/nvim/.config/nvim" "$HOME/.config/nvim"

    run ./install-lazyvim.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipping LazyVim install" ]]
}

@test "idempotence: configure-zed.sh is idempotent across repeated runs" {
    setup_isolated_env

    run ./configure-zed.sh
    [ "$status" -eq 0 ]
    grep -qx 'ZED_ALLOW_EMULATED_GPU=1' "$HOME/.config/environment.d/zed.conf"

    run ./configure-zed.sh
    [ "$status" -eq 0 ]
    [[ "$output" =~ "already set" ]]
}

@test "idempotence: install-claude-code.sh skips when claude is already installed" {
    setup_isolated_env
    make_stub claude 'echo "2.0.0 (Claude Code)"'
    make_stub curl 'exit 99'

    run ./install-claude-code.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already installed" ]]
    ! assert_call_logged "curl"
}

@test "idempotence: install-agy.sh skips when agy is already installed" {
    setup_isolated_env
    make_stub agy 'echo "agy 1.0.0"'
    make_stub curl 'exit 99'

    run ./install-agy.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already installed" ]]
    ! assert_call_logged "curl"
}

@test "idempotence: install-devops-tools.sh skips all 17 tools including glab when installed" {
    setup_isolated_env
    for cmd in kubectl kubectx kubens helm k9s stern argocd flux terraform ansible aws gcloud az gh glab yq http; do
        make_stub "$cmd" 'echo "1.0.0"'
    done
    make_stub curl 'exit 99'
    make_stub sudo 'exit 99'

    run ./install-devops-tools.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "[15/17] glab - GitLab CLI" ]]
    [[ "$output" =~ "glab is already installed" ]]
    ! assert_call_logged "curl"
    ! assert_call_logged "sudo"
}
