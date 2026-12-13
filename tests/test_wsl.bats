#!/usr/bin/env bats

# Test suite for optional WSL detection, prompts, and WSL-specific behavior

load 'test_helper'

@test "wsl: install.sh --help documents --wsl and --no-wsl" {
    run ./install.sh --help
    [ "$status" -eq 0 ]
    [[ "$output" =~ "--wsl" ]]
    [[ "$output" =~ "--no-wsl" ]]
}

@test "wsl: install-all.sh --help documents --wsl and --no-wsl" {
    run ./install-all.sh --help
    [ "$status" -eq 0 ]
    [[ "$output" =~ "--wsl" ]]
    [[ "$output" =~ "--no-wsl" ]]
}

@test "wsl: install.sh --wsl forwards --wsl in dry-run even on non-WSL host" {
    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install.sh --wsl --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL mode: enabled" ]]
    [[ "$output" =~ "--wsl" ]]
}

@test "wsl: install.sh --no-wsl disables WSL mode even when WSL_DISTRO_NAME is set" {
    run env WSL_DISTRO_NAME=Ubuntu \
        ./install.sh --no-wsl --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL mode: disabled" ]]
    [[ "$output" =~ "--no-wsl" ]]
}

@test "wsl: install.sh auto-detects WSL when WSL_DISTRO_NAME is set" {
    run env WSL_DISTRO_NAME=Ubuntu \
        ./install.sh --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL mode: enabled (auto-detected)" ]]
    [[ "$output" =~ "--wsl" ]]
}

@test "wsl: install.sh does not enable WSL on native Linux by default" {
    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install.sh --dry-run --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" != *"WSL mode: enabled"* ]]
    [[ "$output" =~ "--no-wsl" ]]
}

@test "wsl: install-all.sh --wsl skips zed and forwards --wsl to shell-tools and docker" {
    setup_isolated_env
    # Make sure docker and shell tools are not already installed in isolated PATH
    make_stub git 'exit 0'
    make_stub apt 'exit 0'

    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-all.sh --profile full --wsl --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL mode: enabled" ]]
    [[ "$output" =~ "Skipped in WSL mode" ]]
    [[ "$output" =~ "Configure Zed emulated GPU override (wsl)" ]]
    [[ "$output" =~ "./install-shell-tools.sh --wsl" ]]
}

@test "wsl: install-all.sh --no-wsl keeps zed enabled even when WSL is detected" {
    setup_isolated_env

    run env WSL_DISTRO_NAME=Ubuntu \
        ./install-all.sh --profile full --no-wsl --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"WSL mode: enabled"* ]]
    [[ "$output" != *"Skipped in WSL mode"* ]]
    [[ "$output" =~ "./configure-zed.sh" ]]
    [[ "$output" =~ "./install-shell-tools.sh --no-wsl" ]]
}

@test "wsl: install-all.sh auto-detects WSL from /proc/version" {
    setup_isolated_env
    fake_proc="$TEST_TMPDIR/proc_version"
    echo "Linux version 6.6.0-microsoft-standard-WSL2" > "$fake_proc"

    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE="$fake_proc" \
        ./install-all.sh --profile full --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL mode: enabled (auto-detected)" ]]
    [[ "$output" =~ "Skipped in WSL mode" ]]
}

@test "wsl: install-shell-tools.sh --wsl prints Windows Terminal font tip" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'
    make_stub systemctl 'exit 1'

    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-shell-tools.sh --wsl
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Windows Terminal" ]]
    [[ "$output" =~ "winget install DEVCOM.JetBrainsMonoNerdFont" ]]
}

@test "wsl: install-shell-tools.sh --no-wsl omits Windows Terminal font tip even on WSL" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'

    run env WSL_DISTRO_NAME=Ubuntu \
        ./install-shell-tools.sh --no-wsl
    [ "$status" -eq 0 ]
    [[ "$output" != *"winget install DEVCOM.JetBrainsMonoNerdFont"* ]]
}

@test "wsl: install-docker.sh --wsl detects Docker Desktop WSL integration symlink" {
    setup_isolated_env
    mkdir -p "$TEST_TMPDIR/docker-desktop/bin"
    cat > "$TEST_TMPDIR/docker-desktop/bin/docker" <<'EOF'
#!/bin/sh
echo "Docker version 28.0.0"
EOF
    chmod +x "$TEST_TMPDIR/docker-desktop/bin/docker"
    ln -s "$TEST_TMPDIR/docker-desktop/bin/docker" "$TEST_BIN/docker"

    run env WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-docker.sh --wsl
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Docker Desktop WSL integration" ]]
}

@test "wsl: install-docker.sh --wsl falls back to service when systemd is inactive" {
    setup_isolated_env
    # Build minimal PATH without any real docker binary so install-docker.sh runs the install path
    make_stub apt 'exit 0'
    make_stub curl 'echo "fake-key"'
    make_stub gpg 'cat >/dev/null'
    make_stub dpkg 'echo "amd64"'
    make_stub tee 'cat >/dev/null'
    make_stub install 'exit 0'
    make_stub chmod 'exit 0'
    make_stub rm 'exit 0'
    make_stub usermod 'exit 0'
    make_stub systemctl 'echo "ERROR: systemctl should not be called" >&2; exit 99'
    make_stub service 'exit 0'
    make_stub sudo '
if [ "$1" = "apt" ] && [ "$2" = "install" ]; then
    # Simulate docker binary appearing after docker-ce install
    for arg in "$@"; do
        if [ "$arg" = "docker-ce" ]; then
            cat > "'"$TEST_BIN"'/docker" <<DOCKER_EOF
#!/bin/sh
echo "Docker version 28.0.0"
DOCKER_EOF
            /bin/chmod +x "'"$TEST_BIN"'/docker"
        fi
    done
fi
"$@"
'

    # Ensure no system docker shadows our test
    clean_path="$TEST_BIN:/usr/bin:/bin"
    if [ -x /usr/bin/docker ] || [ -x /bin/docker ]; then
        skip "system docker present in /usr/bin or /bin"
    fi

    run env PATH="$clean_path" SYSTEMD_RUN_DIR="$TEST_TMPDIR/no-systemd" \
        WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-docker.sh --wsl
    [ "$status" -eq 0 ]
    assert_call_logged "service docker start"
    ! assert_call_logged "systemctl"
    [[ "$output" =~ "wsl --shutdown" ]]
}

@test "wsl: install-all.sh interactive prompt allows opting out when WSL is detected" {
    command -v python3 &>/dev/null || skip "python3 not available for pty test"
    setup_isolated_env
    make_stub zsh 'exit 0'
    make_stub git 'exit 0'
    make_stub apt 'exit 0'

    run python3 -c '
import os, pty, select, subprocess, time
env = os.environ.copy()
env["WSL_DISTRO_NAME"] = "Ubuntu"
pid, fd = pty.fork()
if pid == 0:
    os.execvpe("./install-all.sh", ["./install-all.sh", "--profile", "full", "--skip", "zsh,shelltools,fastfetch,uv,rust,golang,mise,nodejs,ruby,docker,stow,dotfiles,tmux,lazyvim,devops,lazygit,lazydocker,claude,agy,shell"], env)
out = b""
sent = False
deadline = time.time() + 10
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            chunk = os.read(fd, 4096)
            if not chunk:
                break
            out += chunk
            if not sent and b"[Y/n]:" in out:
                os.write(fd, b"n\n")
                sent = True
        except OSError:
            break
    else:
        res = os.waitpid(pid, os.WNOHANG)
        if res[0] != 0:
            break
_, status = os.waitpid(pid, 0)
print(out.decode("utf-8", errors="replace"))
raise SystemExit(os.waitstatus_to_exitcode(status))
'
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL environment detected" ]]
    [[ "$output" != *"Skipped in WSL mode"* ]]
    [ -f "$HOME/.config/environment.d/zed.conf" ]
}

@test "wsl: install-all.sh interactive prompt defaults to WSL enabled on Enter" {
    command -v python3 &>/dev/null || skip "python3 not available for pty test"
    setup_isolated_env
    make_stub zsh 'exit 0'
    make_stub git 'exit 0'
    make_stub apt 'exit 0'

    run python3 -c '
import os, pty, select, subprocess, time
env = os.environ.copy()
env["WSL_DISTRO_NAME"] = "Ubuntu"
pid, fd = pty.fork()
if pid == 0:
    os.execvpe("./install-all.sh", ["./install-all.sh", "--profile", "full", "--skip", "zsh,shelltools,fastfetch,uv,rust,golang,mise,nodejs,ruby,docker,stow,dotfiles,tmux,lazyvim,devops,lazygit,lazydocker,claude,agy,shell"], env)
out = b""
sent = False
deadline = time.time() + 10
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            chunk = os.read(fd, 4096)
            if not chunk:
                break
            out += chunk
            if not sent and b"[Y/n]:" in out:
                os.write(fd, b"\n")
                sent = True
        except OSError:
            break
    else:
        res = os.waitpid(pid, os.WNOHANG)
        if res[0] != 0:
            break
_, status = os.waitpid(pid, 0)
print(out.decode("utf-8", errors="replace"))
raise SystemExit(os.waitstatus_to_exitcode(status))
'
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WSL environment detected" ]]
    [[ "$output" =~ "Skipped in WSL mode" ]]
    [ ! -f "$HOME/.config/environment.d/zed.conf" ]
}

@test "wsl: install-shell-tools.sh --wsl installs xdg-open and chrome devtools sync helpers idempotently" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'
    make_stub systemctl 'exit 1'

    clean_path="$TEST_BIN:/usr/bin:/bin"
    if [ -x /usr/bin/xdg-open ] || [ -x /bin/xdg-open ]; then
        skip "system xdg-open present in /usr/bin or /bin"
    fi

    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-shell-tools.sh --wsl
    [ "$status" -eq 0 ]
    [ -x "$HOME/.local/bin/xdg-open" ]
    [ -x "$HOME/.local/bin/wsl-sync-chrome-devtools" ]
    [ -f "$HOME/.config/systemd/user/wsl-chrome-devtools-sync.service" ]
    [[ "$output" =~ "WSL xdg-open helper installed" ]]
    [[ "$output" =~ "wsl-sync-chrome-devtools installed" ]]

    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-shell-tools.sh --wsl
    [ "$status" -eq 0 ]
    [[ "$output" =~ "xdg-open is already available" ]]
    [[ "$output" =~ "wsl-sync-chrome-devtools is already installed" ]]
}

@test "wsl: install-shell-tools.sh --no-wsl does not install xdg-open or chrome devtools sync helpers" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'

    clean_path="$TEST_BIN:/usr/bin:/bin"

    run env PATH="$clean_path" WSL_DISTRO_NAME=Ubuntu \
        ./install-shell-tools.sh --no-wsl
    [ "$status" -eq 0 ]
    [ ! -f "$HOME/.local/bin/xdg-open" ]
    [ ! -f "$HOME/.local/bin/wsl-sync-chrome-devtools" ]
    [ ! -f "$HOME/.config/systemd/user/wsl-chrome-devtools-sync.service" ]
}

@test "wsl: generated xdg-open helper forwards OAuth URL safely via WSLENV to powershell.exe" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'
    make_stub systemctl 'exit 1'
    make_stub powershell.exe 'printf "TARGET=%s\nWSLENV=%s\n" "${WSL_OPEN_TARGET:-}" "${WSLENV:-}"'

    clean_path="$TEST_BIN:/usr/bin:/bin"
    if [ -x /usr/bin/xdg-open ] || [ -x /bin/xdg-open ]; then
        skip "system xdg-open present in /usr/bin or /bin"
    fi

    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-shell-tools.sh --wsl
    [ "$status" -eq 0 ]
    [ -x "$HOME/.local/bin/xdg-open" ]

    oauth_url="https://gitlab.com/oauth/authorize?client_id=123&scope=openid+profile&state=a'b"
    run env PATH="$TEST_BIN:/usr/bin:/bin" WSLENV="EXISTING/u" "$HOME/.local/bin/xdg-open" "$oauth_url"
    [ "$status" -eq 0 ]
    [[ "$output" == *"TARGET=${oauth_url}"* ]]
    [[ "$output" == *"WSLENV=EXISTING/u:WSL_OPEN_TARGET/w"* ]]
    assert_call_logged 'Start-Process -FilePath $env:WSL_OPEN_TARGET'
}

@test "wsl: wsl-sync-chrome-devtools copies regular file, replaces symlinks, and cleans stale target" {
    setup_isolated_env
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'
    make_stub systemctl 'exit 0'

    clean_path="$TEST_BIN:/usr/bin:/bin"
    if [ -x /usr/bin/xdg-open ] || [ -x /bin/xdg-open ]; then
        skip "system xdg-open present in /usr/bin or /bin"
    fi

    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-shell-tools.sh --wsl
    [ "$status" -eq 0 ]
    assert_call_logged "systemctl --user enable --now wsl-chrome-devtools-sync.service"

    fake_src="$TEST_TMPDIR/win-DevToolsActivePort"
    fake_dst_dir="$TEST_TMPDIR/chrome-dst"
    mkdir -p "$fake_dst_dir"
    printf '9222\r\n/devtools/browser/test-guid-1' > "$fake_src"

    # Pre-create a symlink to prove O_NOFOLLOW recovery replaces it with a regular file
    ln -s "$fake_src" "$fake_dst_dir/DevToolsActivePort"

    run env WSL_CHROME_DEVTOOLS_SRC="$fake_src" WSL_CHROME_DEVTOOLS_DST_DIR="$fake_dst_dir" \
        "$HOME/.local/bin/wsl-sync-chrome-devtools"
    [ "$status" -eq 0 ]
    [ -f "$fake_dst_dir/DevToolsActivePort" ]
    [ ! -L "$fake_dst_dir/DevToolsActivePort" ]
    [[ "$output" =~ "Synced" ]]
    ! grep -q $'\r' "$fake_dst_dir/DevToolsActivePort"
    grep -q '/devtools/browser/test-guid-1' "$fake_dst_dir/DevToolsActivePort"

    # Second run with unchanged source is a silent no-op
    run env WSL_CHROME_DEVTOOLS_SRC="$fake_src" WSL_CHROME_DEVTOOLS_DST_DIR="$fake_dst_dir" \
        "$HOME/.local/bin/wsl-sync-chrome-devtools"
    [ "$status" -eq 0 ]
    [ -z "$output" ]

    # Removing source removes stale Linux target
    rm -f "$fake_src"
    run env WSL_CHROME_DEVTOOLS_SRC="$fake_src" WSL_CHROME_DEVTOOLS_DST_DIR="$fake_dst_dir" \
        "$HOME/.local/bin/wsl-sync-chrome-devtools"
    [ "$status" -eq 0 ]
    [ ! -e "$fake_dst_dir/DevToolsActivePort" ]
}

@test "wsl: install-all.sh --wsl requires xdg-open and wsl-sync-chrome-devtools in shelltools idempotence check" {
    setup_isolated_env
    make_stub git 'exit 0'
    make_stub apt 'exit 0'
    make_stub fc-list 'echo "JetBrainsMono Nerd Font:style=Regular"'
    make_stub starship 'echo "starship 1.0.0"'
    make_stub zoxide 'echo "zoxide 0.9.0"'
    make_stub fzf 'exit 0'

    clean_path="$TEST_BIN:/usr/bin:/bin"
    if [ -x /usr/bin/xdg-open ] || [ -x /bin/xdg-open ]; then
        skip "system xdg-open present in /usr/bin or /bin"
    fi

    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-all.sh --profile minimal --wsl --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "./install-shell-tools.sh --wsl" ]]

    make_stub xdg-open 'exit 0'
    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-all.sh --profile minimal --wsl --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "./install-shell-tools.sh --wsl" ]]

    make_stub wsl-sync-chrome-devtools 'exit 0'
    run env PATH="$clean_path" WSL_DISTRO_NAME= WSL_INTEROP= WSL_PROC_VERSION_FILE=/dev/null \
        ./install-all.sh --profile minimal --wsl --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"./install-shell-tools.sh --wsl"* ]]
}

@test "wsl: install-docker.sh and install-shell-tools.sh reject unknown flags" {
    run ./install-docker.sh --bogus
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Unknown option" ]]

    run ./install-shell-tools.sh --bogus
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Unknown option" ]]
}
