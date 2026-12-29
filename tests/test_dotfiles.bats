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
    make_dotfiles_stubs zshrc nvim starship

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    assert_call_logged "git clone https://github.com/profemzy/dotfiles.git $HOME/dotfiles"
}

@test "dotfiles: custom URL is used for clone" {
    setup_isolated_env
    make_dotfiles_stubs zshrc nvim starship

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
    make_dotfiles_stubs zshrc nvim starship
    mkdir -p "$HOME/dotfiles/.git" "$HOME/dotfiles/zshrc" "$HOME/dotfiles/nvim" "$HOME/dotfiles/starship"
    # The same repository, written in another way.
    echo "git@github.com:profemzy/dotfiles.git" > "$HOME/dotfiles/.git/address"

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [[ "$output" =~ "already exists with correct remote. Skipping clone" ]]
    ! assert_call_logged "git clone"
}

@test "dotfiles: another address replaces the old checkout, which is kept as a backup" {
    command -v git &>/dev/null || skip "git not available"
    setup_isolated_env
    make_dotfiles_stubs zshrc
    rm "$TEST_BIN/git"
    for name in old new; do
        mkdir -p "$TEST_TMPDIR/$name/zshrc"
        echo "# $name" > "$TEST_TMPDIR/$name/zshrc/.zshrc"
        git -C "$TEST_TMPDIR/$name" init -q
        git -C "$TEST_TMPDIR/$name" add .
        git -C "$TEST_TMPDIR/$name" -c user.name=t -c user.email=t@example.com commit -q -m "$name"
    done

    run ./install-dotfiles.sh --dotfiles-url "file://$TEST_TMPDIR/old"
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/.zshrc")" = "# old" ]

    run ./install-dotfiles.sh --dotfiles-url "file://$TEST_TMPDIR/new"
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/.zshrc")" = "# new" ]
    [ "$(cat "$HOME"/dotfiles.pre-dotfiles.*/zshrc/.zshrc)" = "# old" ]
}

@test "dotfiles: Neovim plugins survive, both the first time and when run again" {
    setup_isolated_env
    make_dotfiles_stubs nvim
    mkdir -p "$HOME/.config/nvim" "$HOME/.local/share/nvim"
    echo mine > "$HOME/.local/share/nvim/plugin"

    run ./install-dotfiles.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME"/.local/share/nvim.pre-dotfiles.*/plugin)" = mine ]

    mkdir -p "$HOME/.local/share/nvim"
    echo new > "$HOME/.local/share/nvim/plugin"
    rm "$HOME/.zprofile"   # so that the item is applied again
    run ./install-dotfiles.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/.local/share/nvim/plugin")" = new ]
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
    make_dotfiles_stubs zshrc nvim starship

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
    make_dotfiles_stubs zshrc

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
    make_dotfiles_stubs zshrc nvim starship

    run ./install-dotfiles.sh

    [ "$status" -eq 0 ]
    [ -f "$HOME/.zprofile" ]
    grep -Fq '. "$HOME/.profile"' "$HOME/.zprofile"
    compgen -G "$HOME/.zshrc.pre-dotfiles.*" >/dev/null
    compgen -G "$HOME/.config/nvim.pre-dotfiles.*" >/dev/null
    compgen -G "$HOME/.config/starship.toml.pre-dotfiles.*" >/dev/null
}
