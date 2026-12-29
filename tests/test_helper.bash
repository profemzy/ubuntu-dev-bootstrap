#!/usr/bin/env bats

# Test helper functions

# Setup function - runs before each test
setup() {
    # Ensure we're in the project directory
    cd "${BATS_TEST_DIRNAME}/.." || exit 1
}

# Teardown function - runs after each test
teardown() {
    if [ -n "${TEST_TMPDIR:-}" ]; then
        rm -rf "$TEST_TMPDIR"
    fi
    rm -rf /tmp/test-dotfiles-* 2>/dev/null || true
}

setup_isolated_env() {
    TEST_TMPDIR="$(mktemp -d)"
    TEST_HOME="$TEST_TMPDIR/home"
    TEST_BIN="$TEST_TMPDIR/bin"
    TEST_LOG="$TEST_TMPDIR/calls.log"

    mkdir -p "$TEST_HOME/.config" "$TEST_HOME/.local/bin" "$TEST_BIN"
    : > "$TEST_LOG"

    export HOME="$TEST_HOME"
    export TEST_BIN
    export TEST_LOG
    export PATH="$TEST_BIN:$PATH"
    # The tests must not depend on how full this computer is.
    export BOOTSTRAP_MIN_FREE_MB=0
}

make_stub() {
    local name="$1"
    local body="$2"

    cat > "$TEST_BIN/$name" <<EOF
#!/bin/sh
set -eu
printf '%s\n' "\$0 \$*" >> "$TEST_LOG"
$body
EOF
    chmod +x "$TEST_BIN/$name"
}

# git and stow that do what the installer checks afterwards: a remote address, and links.
# make_dotfiles_stubs <package>...: what the cloned repository contains.
make_dotfiles_stubs() {
    make_stub git '
if [ "$1" = clone ]; then
    for package in '"$*"'; do mkdir -p "$3/$package"; done
    mkdir -p "$3/.git"
    echo "$2" > "$3/.git/address"
elif [ "$1" = -C ] && [ "$3 $4" = "remote get-url" ]; then
    cat "$2/.git/address"
fi'
    make_stub stow '
case "${2:-}" in
    zshrc) ln -sfn "$PWD/zshrc/.zshrc" "$HOME/.zshrc" ;;
    nvim) ln -sfn "$PWD/nvim/.config/nvim" "$HOME/.config/nvim" ;;
    starship) ln -sfn "$PWD/starship/.config/starship.toml" "$HOME/.config/starship.toml" ;;
esac'
}

assert_call_logged() {
    local expected="$1"
    grep -F "$expected" "$TEST_LOG" >/dev/null
}

strip_ansi() {
    sed -E 's/\x1B\[[0-9;]*[[:alpha:]]//g'
}

# Assert that a component step in install-all.sh output is excluded by profile
assert_component_excluded() {
    local raw_output="$1"
    local step_label="$2"
    local profile="$3"
    local clean
    clean="$(printf '%s\n' "$raw_output" | strip_ansi)"
    printf '%s\n' "$clean" | awk -v label="${step_label}..." -v msg="[WARN] Not included in '${profile}' profile" '
        index($0, label) { found=1; getline; if (index($0, msg)) { ok=1; exit 0 } else { exit 1 } }
        END { exit (found && ok) ? 0 : 1 }
    '
}

# Assert that a component step in install-all.sh output is included in profile
assert_component_included() {
    local raw_output="$1"
    local step_label="$2"
    local profile="$3"
    local clean
    clean="$(printf '%s\n' "$raw_output" | strip_ansi)"
    printf '%s\n' "$clean" | awk -v label="${step_label}..." -v msg="[WARN] Not included in '${profile}' profile" '
        index($0, label) { found=1; getline; if (index($0, msg)) { exit 1 } else { ok=1; exit 0 } }
        END { exit (found && ok) ? 0 : 1 }
    '
}

# Helper to check if command exists
command_exists() {
    command -v "$1" &>/dev/null
}

# Helper to get current installed components
get_installed_components() {
    local components=""
    command_exists zsh && components+="zsh "
    command_exists starship && components+="starship "
    command_exists mise && components+="mise "
    echo "$components"
}
