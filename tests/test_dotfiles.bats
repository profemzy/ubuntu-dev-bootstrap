#!/usr/bin/env bats

# Test suite for dotfiles handling (install-dotfiles.sh)
# These tests verify URL parameter handling and HTTPS cloning

load 'test_helper'

@test "dotfiles: unknown option fails" {
    run ./install-dotfiles.sh --unknown-option
    [ "$status" -ne 0 ]
    [[ "$output" =~ "Unknown option" ]]
}

@test "dotfiles: --help shows usage" {
    run ./install-dotfiles.sh --help
    [ "$status" -eq 0 ]
    [[ "$output" =~ "--dotfiles-url" ]]
}

@test "dotfiles: default URL is used for clone" {
    setup_isolated_env
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    mkdir -p "$3/.git" "$3/zshrc" "$3/nvim" "$3/starship"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    assert_call_logged "git clone https://github.com/profemzy/dotfiles.git $HOME/dotfiles"
}

@test "dotfiles: custom URL is used for clone" {
    setup_isolated_env
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    mkdir -p "$3/.git" "$3/zshrc" "$3/nvim" "$3/starship"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh --dotfiles-url https://example.com/test.git

    [ "$status" -eq 0 ]
    assert_call_logged "git clone https://example.com/test.git $HOME/dotfiles"
}

@test "dotfiles: script validates URL parameter format" {
    run ./install-dotfiles.sh --dotfiles-url
    [ "$status" -eq 1 ]
    [[ "$output" =~ "requires a URL" ]]
}

@test "dotfiles: existing repo with matching remote skips clone" {
    setup_isolated_env
    mkdir -p "$HOME/dotfiles/.git" "$HOME/dotfiles/zshrc" "$HOME/dotfiles/nvim" "$HOME/dotfiles/starship"
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "-C" ] && [ "$3" = "remote" ] && [ "$4" = "get-url" ]; then
    echo "https://github.com/profemzy/dotfiles.git"
    exit 0
fi
if [ "$1" = "clone" ]; then
    exit 99
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already exists with correct remote. Skipping clone" ]]
    ! assert_call_logged "git clone"
}

@test "dotfiles: existing repo with different remote updates remote URL" {
    setup_isolated_env
    mkdir -p "$HOME/dotfiles/.git" "$HOME/dotfiles/zshrc" "$HOME/dotfiles/nvim" "$HOME/dotfiles/starship"
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "-C" ] && [ "$3" = "remote" ] && [ "$4" = "get-url" ]; then
    echo "https://example.com/old.git"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh --dotfiles-url https://example.com/new.git

    [ "$status" -eq 0 ]
    assert_call_logged "git -C $HOME/dotfiles remote set-url origin https://example.com/new.git"
}

@test "dotfiles: reports helpful error on clone failure" {
    setup_isolated_env
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    exit 1
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 1 ]
    [[ "$output" =~ "Failed to clone the dotfiles repository" ]]
    [[ "$output" =~ "If using a private repository" ]]
}

@test "dotfiles: non-git existing directory is backed up and re-cloned" {
    setup_isolated_env
    mkdir -p "$HOME/dotfiles"
    echo "preserve me" > "$HOME/dotfiles/stale-file"
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    mkdir -p "$3/.git" "$3/zshrc" "$3/nvim" "$3/starship"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [ ! -f "$HOME/dotfiles/stale-file" ]
    backup_dirs=( "$HOME"/dotfiles.pre-dotfiles.* )
    [ -d "${backup_dirs[0]}" ]
    [ -f "${backup_dirs[0]}/stale-file" ]
    grep -Fxq "preserve me" "${backup_dirs[0]}/stale-file"
    assert_call_logged "git clone https://github.com/profemzy/dotfiles.git $HOME/dotfiles"
}

@test "dotfiles: custom repo without nvim package preserves LazyVim config and caches" {
    setup_isolated_env
    mkdir -p "$HOME/.config/nvim" "$HOME/.local/share/nvim/lazy"
    echo "-- LazyVim config" > "$HOME/.config/nvim/init.lua"
    touch "$HOME/.local/share/nvim/lazy/marker"
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    mkdir -p "$3/.git" "$3/zshrc"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [ -f "$HOME/.config/nvim/init.lua" ]
    grep -q "LazyVim" "$HOME/.config/nvim/init.lua"
    [ -f "$HOME/.local/share/nvim/lazy/marker" ]
    ! compgen -G "$HOME/.config/nvim.pre-dotfiles.*" >/dev/null
}

@test "dotfiles: backs up existing non-symlink configs and creates .zprofile" {
    setup_isolated_env
    echo "# old zshrc" > "$HOME/.zshrc"
    mkdir -p "$HOME/.config/nvim"
    echo "-- old nvim" > "$HOME/.config/nvim/init.lua"
    echo "# old starship" > "$HOME/.config/starship.toml"
    make_stub stow 'exit 0'
    make_stub git '
if [ "$1" = "clone" ]; then
    mkdir -p "$3/.git" "$3/zshrc" "$3/nvim" "$3/starship"
    exit 0
fi
exit 0'

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [ -f "$HOME/.zprofile" ]
    grep -Fq '. "$HOME/.profile"' "$HOME/.zprofile"
    compgen -G "$HOME/.zshrc.pre-dotfiles.*" >/dev/null
    compgen -G "$HOME/.config/nvim.pre-dotfiles.*" >/dev/null
    compgen -G "$HOME/.config/starship.toml.pre-dotfiles.*" >/dev/null
}
