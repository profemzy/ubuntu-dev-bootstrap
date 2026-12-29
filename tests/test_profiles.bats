#!/usr/bin/env bats

# Test suite for profile system (install-all.sh --profile)
# These tests verify correct component filtering per profile

load 'test_helper'

@test "profiles: --help shows all available profiles" {
    run ./install-all.sh --help
    [ "$status" -eq 0 ]
    [[ "$output" =~ "minimal" ]]
    [[ "$output" =~ "frontend" ]]
    [[ "$output" =~ "devops" ]]
    [[ "$output" =~ "full" ]]
}

@test "profiles: minimal profile includes base components and dotfiles, and keeps Bash" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Shell tools (starship, zoxide, fzf, fonts)" "minimal"
    assert_component_included "$output" "mise (version manager)" "minimal"
    assert_component_included "$output" "stow" "minimal"
    assert_component_included "$output" "Dotfiles" "minimal"
    [[ "$output" != *"./install-zsh.sh"* ]]
    [[ "$output" != *"./set-shell.sh"* ]]
}

@test "profiles: every profile keeps Bash, unless --zsh is given" {
    setup_isolated_env
    make_stub getent 'echo "user:x:1000:1000::/home/user:/bin/bash"'
    local profile
    for profile in minimal frontend devops full; do
        run ./install-all.sh --profile "$profile" --dry-run
        [ "$status" -eq 0 ]
        [ "$(grep -c 'Not chosen (add --zsh' <<< "$output")" -eq 2 ]
        [[ "$output" != *"./set-shell.sh"* ]]
        run ./install-all.sh --profile "$profile" --zsh --dry-run
        [ "$status" -eq 0 ]
        [[ "$output" != *"Not chosen"* ]]
        [[ "$output" == *"./set-shell.sh"* ]]
    done
    # Zsh next to Bash.
    run ./install-all.sh --zsh --skip shell --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"./set-shell.sh"* ]]
}

@test "profiles: install.sh forwards --zsh, and only when it is given" {
    run ./install.sh --profile minimal --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" != *"zsh"* ]]
    run ./install.sh --profile minimal --zsh --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" == *"--zsh"* ]]
}

@test "profiles: minimal profile excludes nodejs, docker, and devops" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "Node.js" "minimal"
    assert_component_excluded "$output" "Docker CE" "minimal"
    assert_component_excluded "$output" "DevOps tools" "minimal"
}

@test "profiles: frontend profile includes nodejs and dotfiles" {
    run ./install-all.sh --profile frontend --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Node.js" "frontend"
    assert_component_included "$output" "Dotfiles" "frontend"
}

@test "profiles: frontend profile excludes devops tools" {
    run ./install-all.sh --profile frontend --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "DevOps tools" "frontend"
}

@test "profiles: devops profile includes docker, devops tools, and dotfiles" {
    run ./install-all.sh --profile devops --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Docker CE" "devops"
    assert_component_included "$output" "DevOps tools" "devops"
    assert_component_included "$output" "Dotfiles" "devops"
}

@test "profiles: devops profile excludes nodejs and ruby" {
    run ./install-all.sh --profile devops --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "Node.js" "devops"
    assert_component_excluded "$output" "Ruby" "devops"
}

@test "profiles: full profile includes all components" {
    run ./install-all.sh --profile full --zsh --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"Not included in 'full' profile"* ]]
}

@test "profiles: --skip works with profile filtering" {
    run ./install-all.sh --profile minimal --zsh --skip zsh --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipped by user (--skip zsh)" ]]
}

@test "profiles: invalid profile shows error" {
    run ./install-all.sh --profile nonexistent --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Invalid profile" ]]
    [[ "$output" =~ "Valid profiles" ]]
}

@test "profiles: default profile is full" {
    run ./install-all.sh --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Profile: full" ]]
}

@test "profiles: frontend profile includes lazygit and lazyvim" {
    run ./install-all.sh --profile frontend --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Lazygit" "frontend"
    assert_component_included "$output" "LazyVim" "frontend"
}

@test "profiles: devops profile includes lazygit and lazydocker" {
    run ./install-all.sh --profile devops --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Lazygit" "devops"
    assert_component_included "$output" "Lazydocker" "devops"
}

@test "profiles: full profile includes lazygit, lazydocker, and lazyvim" {
    run ./install-all.sh --profile full --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "Lazygit" "full"
    assert_component_included "$output" "Lazydocker" "full"
    assert_component_included "$output" "LazyVim" "full"
}

@test "profiles: minimal profile excludes lazygit, lazydocker, and lazyvim" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "Lazygit" "minimal"
    assert_component_excluded "$output" "Lazydocker" "minimal"
    assert_component_excluded "$output" "LazyVim" "minimal"
}

@test "profiles: --skip lazygit with frontend profile" {
    run ./install-all.sh --profile frontend --skip lazygit --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipped by user (--skip lazygit)" ]]
}

@test "profiles: frontend profile includes tmux" {
    run ./install-all.sh --profile frontend --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "tmux" "frontend"
}

@test "profiles: full profile includes tmux" {
    run ./install-all.sh --profile full --dry-run
    [ "$status" -eq 0 ]
    assert_component_included "$output" "tmux" "full"
}

@test "profiles: minimal profile excludes tmux" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "tmux" "minimal"
}

@test "profiles: devops profile excludes tmux" {
    run ./install-all.sh --profile devops --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "tmux" "devops"
}

@test "profiles: --skip tmux with frontend profile" {
    run ./install-all.sh --profile frontend --skip tmux --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipped by user (--skip tmux)" ]]
}

@test "profiles: unknown option exits with non-zero status" {
    run ./install-all.sh --unknown-flag
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Unknown option" ]]
}

@test "profiles: regex metacharacters are rejected by --skip validation" {
    run ./install-all.sh --skip ".*" --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Unknown component" ]]
}

@test "profiles: step numbering is consistent (1/21 through 21/21)" {
    run ./install-all.sh --profile full --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "[1/21]" ]]
    [[ "$output" =~ "[21/21]" ]]
    [[ "$output" != *"/18]"* ]]
    [[ "$output" != *"/19]"* ]]
}

@test "profiles: frontend, devops, and full include claude and agy; minimal excludes them" {
    run ./install-all.sh --profile minimal --dry-run
    [ "$status" -eq 0 ]
    assert_component_excluded "$output" "Claude Code" "minimal"
    assert_component_excluded "$output" "Antigravity CLI (agy)" "minimal"

    for profile in frontend devops full; do
        run ./install-all.sh --profile "$profile" --dry-run
        [ "$status" -eq 0 ]
        assert_component_included "$output" "Claude Code" "$profile"
        assert_component_included "$output" "Antigravity CLI (agy)" "$profile"
    done
}

@test "profiles: --skip claude,agy skips both AI CLIs" {
    run ./install-all.sh --profile full --skip claude,agy --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Skipped by user (--skip claude)" ]]
    [[ "$output" =~ "Skipped by user (--skip agy)" ]]
}

@test "profiles: --non-interactive forwards flag to set-shell.sh" {
    setup_isolated_env
    make_stub getent 'echo "user:x:1000:1000::/home/user:/bin/bash"'
    make_stub zsh 'exit 0'

    run ./install-all.sh --profile minimal --zsh --non-interactive --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "./set-shell.sh --non-interactive" ]]
}
