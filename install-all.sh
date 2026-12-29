#!/bin/bash

set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.local/share/mise/shims:/usr/local/go/bin:$PATH"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Flags
DRY_RUN=false
VERBOSE=false
NON_INTERACTIVE=false
WSL_MODE=false
WSL_SET=false
WSL_DETECTED=false
USE_ZSH=false
PROFILE="full"
DOTFILES_URL="https://github.com/profemzy/dotfiles.git"

# Components to skip
declare -a SKIP_COMPONENTS=()

# Profile definitions (components included in each profile)
# Each profile is a set of component IDs from AVAILABLE_COMPONENTS
declare -A PROFILE_COMPONENTS
PROFILE_COMPONENTS["minimal"]="shelltools stow mise dotfiles"
PROFILE_COMPONENTS["frontend"]="shelltools stow mise nodejs dotfiles tmux lazygit lazyvim claude agy"
PROFILE_COMPONENTS["devops"]="shelltools stow mise docker devops dotfiles lazygit lazydocker claude agy"
PROFILE_COMPONENTS["full"]="shelltools fastfetch uv rust golang mise nodejs ruby docker stow dotfiles tmux lazyvim devops lazygit lazydocker claude agy zed"

# Track what would be/was installed
declare -a WILL_INSTALL=()
declare -a WILL_SKIP=()
declare -a INSTALLED=()
declare -a FAILED=()

# Cleanup function for trap
cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        echo ""
        echo -e "${RED}==================================${NC}"
        echo -e "${RED}Installation failed!${NC}"
        echo -e "${RED}==================================${NC}"
        if [ ${#INSTALLED[@]} -gt 0 ]; then
            echo -e "${GREEN}Successfully installed before failure:${NC}"
            printf '  - %s\n' "${INSTALLED[@]}"
        fi
        if [ ${#FAILED[@]} -gt 0 ]; then
            echo -e "${RED}Failed components:${NC}"
            printf '  - %s\n' "${FAILED[@]}"
        fi
        echo ""
        echo "Check the error message above for details."
        echo "You can re-run this script after fixing the issue."
    fi
    exit $exit_code
}

trap cleanup EXIT

# Available components (for --skip validation)
AVAILABLE_COMPONENTS="zsh shelltools fastfetch uv rust golang mise nodejs ruby docker stow dotfiles tmux lazyvim devops lazygit lazydocker claude agy zed shell"

# Usage information
usage() {
    local exit_code="${1:-0}"
    cat << EOF
Usage: $(basename "$0") [OPTIONS]

Ubuntu Developer Bootstrap Installation Script

OPTIONS:
    -p, --profile PROFILE     Installation profile (minimal, frontend, devops, full)
    -d, --dotfiles-url URL    Custom dotfiles repository URL
    --wsl                     Enable WSL-specific setup (auto-detected on WSL)
    --no-wsl                  Disable WSL-specific setup even if running in WSL
    --zsh                     Install Zsh and make it the default shell, instead of Bash
    -n, --non-interactive     Skip all prompts, use defaults
    -s, --skip COMP           Skip component(s). Can be used multiple times or comma-separated
    --dry-run                 Show what would be installed without making changes
    -v, --verbose             Show detailed output during installation
    -h, --help                Show this help message

PROFILES:
    minimal     Shell tools, mise, stow, dotfiles (base layer)
    frontend    minimal + Node.js, tmux, Lazygit, LazyVim, Claude Code, Antigravity CLI (agy)
    devops      minimal + Docker, Lazygit, Lazydocker, kubectl, helm, terraform, cloud/Git CLIs, Claude Code, agy
    full        frontend + devops + Ruby, Rust, Go, uv, fastfetch, Zed config (default)

AVAILABLE COMPONENTS (for --skip):
    zsh         Zsh shell (only with --zsh)
    shelltools  Shell tools (starship, zoxide, fzf, nerd fonts)
    fastfetch   Fastfetch system info tool
    uv          Python uv package manager
    rust        Rust programming language
    golang      Go programming language
    mise        mise version manager
    nodejs      Node.js runtime
    ruby        Ruby runtime
    docker      Docker CE with compose plugin
    stow        GNU stow
    dotfiles    Dotfiles configuration
    tmux        Terminal multiplexer
    lazyvim     LazyVim (preconfigured Neovim distribution)
    devops      DevOps tools (kubectl, helm, terraform, cloud/Git CLIs, etc.)
    lazygit     Lazygit (terminal UI for Git)
    lazydocker  Lazydocker (terminal UI for Docker)
    claude      Claude Code CLI
    agy         Google Antigravity CLI
    zed         Configure Zed to allow emulated GPUs
    shell       Set Zsh as default shell (only with --zsh)

EXAMPLES:
    $(basename "$0")                          # Run full installation
    $(basename "$0") --profile devops         # Install DevOps profile
    $(basename "$0") --profile minimal        # Install minimal profile
    $(basename "$0") --dry-run                # Preview what would be installed
    $(basename "$0") --skip docker            # Skip Docker installation
    $(basename "$0") -s docker,ruby           # Skip multiple components
    $(basename "$0") -s docker -s devops      # Skip using multiple flags
    $(basename "$0") --dotfiles-url https://github.com/user/dotfiles.git  # Custom dotfiles

EOF
    exit "$exit_code"
}

# Check if a word is present in a space-separated list (exact match, no globbing)
word_in_list() {
    local target="$1"
    local list="$2"
    local -a items=()
    local item
    read -ra items <<< "$list"
    for item in "${items[@]}"; do
        if [[ "$item" == "$target" ]]; then
            return 0
        fi
    done
    return 1
}

# Validate component name
validate_component() {
    local comp=$1
    if ! word_in_list "$comp" "$AVAILABLE_COMPONENTS"; then
        log_error "Unknown component: $comp"
        echo "Available components: $AVAILABLE_COMPONENTS"
        exit 1
    fi
}

# Validate profile name
validate_profile() {
    local profile=$1
    local valid_profiles="minimal frontend devops full"
    if ! word_in_list "$profile" "$valid_profiles"; then
        log_error "Invalid profile: $profile"
        echo "Valid profiles: $valid_profiles"
        exit 1
    fi
}

# Check if component should be skipped
should_skip() {
    local comp=$1
    local skip
    for skip in "${SKIP_COMPONENTS[@]}"; do
        if [[ "$skip" == "$comp" ]]; then
            return 0
        fi
    done
    return 1
}

# Check if component is in current profile
in_profile() {
    local comp=$1
    local profile_components="${PROFILE_COMPONENTS[$PROFILE]}"
    word_in_list "$comp" "$profile_components"
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -p|--profile)
                if [[ -z "${2:-}" ]]; then
                    log_error "--profile requires a profile name"
                    exit 1
                fi
                PROFILE="$2"
                validate_profile "$PROFILE"
                shift 2
                ;;
            -d|--dotfiles-url)
                if [[ -z "${2:-}" ]]; then
                    log_error "--dotfiles-url requires a URL"
                    exit 1
                fi
                DOTFILES_URL="$2"
                shift 2
                ;;
            --zsh)
                USE_ZSH=true
                shift
                ;;
            --wsl)
                WSL_MODE=true
                WSL_SET=true
                shift
                ;;
            --no-wsl)
                WSL_MODE=false
                WSL_SET=true
                shift
                ;;
            -n|--non-interactive)
                NON_INTERACTIVE=true
                shift
                ;;
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            -s|--skip)
                if [[ -z "${2:-}" ]]; then
                    log_error "--skip requires a component name"
                    exit 1
                fi
                # Handle comma-separated values
                IFS=',' read -ra COMPS <<< "$2"
                for comp in "${COMPS[@]}"; do
                    validate_component "$comp"
                    SKIP_COMPONENTS+=("$comp")
                done
                shift 2
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            -h|--help)
                usage 0
                ;;
            *)
                log_error "Unknown option: $1"
                usage 1
                ;;
        esac
    done
}

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[OK]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_step() {
    echo -e "${BLUE}[$1]${NC} $2"
}

log_dry_run() {
    echo -e "${YELLOW}[DRY-RUN]${NC} $1"
}

# An address can hold a password, which does not belong on the screen.
hide_password() { sed -E 's#(://)[^/@]*@#\1***@#' <<< "$1"; }

# Function to check if a command exists. WSL also shows the programs of Windows, below /mnt, and those do not count.
# Docker Desktop is the exception: its integration puts a real Linux docker there.
command_exists() {
    local folder real
    local -a folders=()
    IFS=: read -ra folders <<< "$PATH"
    for folder in "${folders[@]}"; do
        [ -f "$folder/$1" ] && [ -x "$folder/$1" ] || continue
        real="$(readlink -f "$folder/$1")"
        if [[ "$real" != "${BOOTSTRAP_FOREIGN_ROOT:-/mnt/}"* ]] || [[ "$real" == *docker-desktop* ]]; then return 0; fi
    done
    return 1
}

# Check if running inside Windows Subsystem for Linux (WSL)
is_wsl_env() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] || grep -qiE 'microsoft|wsl' "${WSL_PROC_VERSION_FILE:-/proc/version}" 2>/dev/null
}

tty_available() {
    { : </dev/tty; } 2>/dev/null
}

resolve_wsl_mode() {
    if is_wsl_env; then
        WSL_DETECTED=true
    fi

    if [ "$WSL_SET" = true ]; then
        return 0
    fi

    if [ "$WSL_DETECTED" = true ]; then
        if [ "$DRY_RUN" = false ] && [ "$NON_INTERACTIVE" = false ] && { [ -t 0 ] || tty_available; }; then
            local answer=""
            echo -n "WSL environment detected. Enable WSL-specific setup? [Y/n]: "
            set +e
            if [ -t 0 ]; then
                read -r answer
            else
                read -r answer < /dev/tty
            fi
            set -e
            case "$answer" in
                [nN]|[nN][oO]) WSL_MODE=false ;;
                *) WSL_MODE=true ;;
            esac
        else
            WSL_MODE=true
        fi
    else
        WSL_MODE=false
    fi
}

# Without a toolchain, the rustc of rustup exists but does nothing. Where rustup has no settings yet, it would write
# them, so then it gets a temporary folder.
rust_installed() {
    local folder="${RUSTUP_HOME:-$HOME/.rustup}" temporary="" status=0
    command_exists rustc || return 1
    if [ ! -f "$folder/settings.toml" ]; then
        temporary="$(mktemp -d)" || return 1
        folder="$temporary"
    fi
    RUSTUP_HOME="$folder" rustc --version &>/dev/null || status=1
    [ -z "$temporary" ] || rm -rf -- "$temporary"
    return "$status"
}

font_installed() {
    command_exists fc-list && grep -Eq '/JetBrains ?Mono(NerdFont-Regular| Regular Nerd Font Complete)\.' < <(fc-list 2>/dev/null)
}

dotfiles_applied() {
    local dir="$HOME/dotfiles"
    [ -d "$dir/.git" ] && [ -f "$HOME/.zprofile" ] || return 1
    if [ -d "$dir/zshrc" ] && [ ! -L "$HOME/.zshrc" ]; then
        return 1
    fi
    if [ -d "$dir/nvim" ] && [ ! -L "$HOME/.config/nvim" ]; then
        return 1
    fi
    if [ -d "$dir/starship" ] && [ ! -L "$HOME/.config/starship.toml" ]; then
        return 1
    fi
    return 0
}

shell_is_zsh() {
    local target_user="${USER:-$(id -un)}"
    local zsh_path
    zsh_path="$(command -v zsh 2>/dev/null || true)"
    [ -n "$zsh_path" ] || return 1

    local configured_shell
    configured_shell="$(getent passwd "$target_user" 2>/dev/null | cut -d: -f7)"
    [ -n "$configured_shell" ] || return 1

    if [ "$configured_shell" = "$zsh_path" ]; then
        return 0
    fi

    if command_exists realpath; then
        [ "$(realpath "$configured_shell" 2>/dev/null || true)" = "$(realpath "$zsh_path" 2>/dev/null || true)" ]
        return $?
    fi

    return 1
}

# Function to run script only if needed
run_if_needed() {
    local script="$1"
    local check_cmd="$2"
    local step_num="$3"
    local step_name="$4"
    local component_id="$5"

    log_step "$step_num" "$step_name..."

    # Bash comes with Ubuntu and stays the default. Zsh is a choice, whatever the profile.
    if [[ "$component_id" == zsh || "$component_id" == shell ]]; then
        if [ "$USE_ZSH" = false ]; then
            log_warning "Not chosen (add --zsh for Zsh as your shell)"
            WILL_SKIP+=("$step_name (not chosen)")
            echo ""
            return 0
        fi
    # Check if component is in the current profile
    elif ! in_profile "$component_id"; then
        log_warning "Not included in '$PROFILE' profile"
        WILL_SKIP+=("$step_name (profile)")
        echo ""
        return 0
    fi

    # Check if component should be skipped
    if should_skip "$component_id"; then
        log_warning "Skipped by user (--skip $component_id)"
        WILL_SKIP+=("$step_name (skipped)")
        echo ""
        return 0
    fi

    # Skip desktop-only components when WSL mode is active
    if [ "$WSL_MODE" = true ] && [ "$component_id" = "zed" ]; then
        log_warning "Skipped in WSL mode (Zed Linux desktop GPU override not needed on WSL)"
        WILL_SKIP+=("$step_name (wsl)")
        echo ""
        return 0
    fi

    local needs_install=true
    if [ -n "$check_cmd" ] && eval "$check_cmd" 2>/dev/null; then
        needs_install=false
    fi

    if [ "$needs_install" = false ]; then
        log_success "Already installed, skipping"
        WILL_SKIP+=("$step_name")
    else
        local cmd=("${SCRIPT_DIR}/${script}")
        local display_cmd="./${script}"
        if [[ "$script" == "install-dotfiles.sh" ]]; then
            cmd+=("--dotfiles-url" "$DOTFILES_URL")
            display_cmd="$display_cmd --dotfiles-url $(hide_password "$DOTFILES_URL")"
        elif [[ "$script" == "set-shell.sh" && "$NON_INTERACTIVE" == true ]]; then
            cmd+=("--non-interactive")
            display_cmd="$display_cmd --non-interactive"
        elif [[ "$script" == "install-shell-tools.sh" || "$script" == "install-docker.sh" ]]; then
            if [ "$WSL_MODE" = true ]; then
                cmd+=("--wsl")
                display_cmd="$display_cmd --wsl"
            elif [ "$WSL_SET" = true ]; then
                cmd+=("--no-wsl")
                display_cmd="$display_cmd --no-wsl"
            fi
        fi

        if [ "$DRY_RUN" = true ]; then
            log_dry_run "Would run: $display_cmd"
            WILL_INSTALL+=("$step_name")
        else
            if [ "$VERBOSE" = true ]; then
                log_info "Running: $display_cmd"
            fi

            if ! "${cmd[@]}"; then
                log_error "Failed to install: $step_name"
                FAILED+=("$step_name")
                return 1
            fi

            INSTALLED+=("$step_name")
            log_success "$step_name installed successfully"
        fi
    fi
    echo ""
}

# Main installation
main() {
    parse_args "$@"
    resolve_wsl_mode

    echo "==================================="
    if [ "$DRY_RUN" = true ]; then
        echo -e "${YELLOW}Ubuntu Dev Bootstrap - DRY RUN${NC}"
        echo "No changes will be made"
    else
        echo "Ubuntu Dev Bootstrap Installation"
    fi
    echo "==================================="
    echo ""
    echo -e "${CYAN}Profile: $PROFILE${NC}"
    echo -e "${CYAN}Dotfiles: $(hide_password "$DOTFILES_URL")${NC}"
    if [ "$WSL_MODE" = true ]; then
        if [ "$WSL_SET" = true ]; then
            echo -e "${CYAN}WSL mode: enabled${NC}"
        else
            echo -e "${CYAN}WSL mode: enabled (auto-detected)${NC}"
        fi
    fi
    echo ""

    # Verify we're in the correct directory
    if [ ! -f "${SCRIPT_DIR}/install-zsh.sh" ]; then
        log_error "Cannot find installation scripts. Please run from the ubuntu-dev-bootstrap directory."
        exit 1
    fi

    # Check prerequisites
    if ! command_exists apt; then
        log_error "apt is not available. This script is designed for Ubuntu/Debian systems."
        exit 1
    fi

    if ! command_exists git; then
        log_error "git is not installed. Please install git first."
        exit 1
    fi

    # Install all packages in order
    run_if_needed "install-zsh.sh" "command_exists zsh" "1/21" "Zsh" "zsh"

    local shelltools_check="command_exists starship && command_exists zoxide && command_exists fzf && fzf --zsh &>/dev/null && font_installed"
    if [ "$WSL_MODE" = true ]; then
        shelltools_check="$shelltools_check && command_exists xdg-open && command_exists wsl-sync-chrome-devtools"
    fi

    run_if_needed "install-shell-tools.sh" "$shelltools_check" "2/21" "Shell tools (starship, zoxide, fzf, fonts)" "shelltools"

    run_if_needed "install-fastfetch.sh" "command_exists fastfetch" "3/21" "Fastfetch" "fastfetch"

    run_if_needed "install-uv.sh" "command_exists uv" "4/21" "Python uv" "uv"

    run_if_needed "install-rust.sh" "rust_installed" "5/21" "Rust" "rust"

    run_if_needed "install-golang.sh" "command_exists go" "6/21" "Go" "golang"

    run_if_needed "install-mise.sh" "command_exists mise" "7/21" "mise (version manager)" "mise"

    run_if_needed "install-nodejs.sh" "command_exists node" "8/21" "Node.js" "nodejs"

    run_if_needed "install-ruby.sh" "command_exists ruby" "9/21" "Ruby" "ruby"

    run_if_needed "install-docker.sh" "command_exists docker" "10/21" "Docker CE" "docker"

    run_if_needed "install-stow.sh" "command_exists stow" "11/21" "stow" "stow"

    run_if_needed "install-dotfiles.sh" "dotfiles_applied" "12/21" "Dotfiles" "dotfiles"

    run_if_needed "install-tmux.sh" "command_exists tmux" "13/21" "tmux" "tmux"

    run_if_needed "install-lazyvim.sh" "command_exists nvim && ( [ -L ~/.config/nvim ] || ([ -f ~/.config/nvim/init.lua ] && grep -q LazyVim ~/.config/nvim/init.lua 2>/dev/null) )" "14/21" "LazyVim" "lazyvim"

    run_if_needed "install-devops-tools.sh" "command_exists kubectl && command_exists kubectx && command_exists kubens && command_exists helm && command_exists k9s && command_exists stern && command_exists argocd && command_exists flux && command_exists terraform && command_exists ansible && command_exists aws && command_exists gcloud && command_exists az && command_exists gh && command_exists glab && command_exists yq && command_exists http" "15/21" "DevOps tools" "devops"

    run_if_needed "install-lazygit.sh" "command_exists lazygit" "16/21" "Lazygit" "lazygit"

    run_if_needed "install-lazydocker.sh" "command_exists lazydocker" "17/21" "Lazydocker" "lazydocker"

    run_if_needed "install-claude-code.sh" "command_exists claude" "18/21" "Claude Code" "claude"

    run_if_needed "install-agy.sh" "command_exists agy" "19/21" "Antigravity CLI (agy)" "agy"

    run_if_needed "configure-zed.sh" "[ -f ~/.config/environment.d/zed.conf ] && grep -qx 'ZED_ALLOW_EMULATED_GPU=1' ~/.config/environment.d/zed.conf" "20/21" "Configure Zed emulated GPU override" "zed"

    run_if_needed "set-shell.sh" "shell_is_zsh" "21/21" "Set default shell" "shell"
    # Summary
    echo "==================================="
    if [ "$DRY_RUN" = true ]; then
        echo -e "${YELLOW}DRY RUN SUMMARY${NC}"
        echo "==================================="
        echo ""
        echo -e "${CYAN}Profile: $PROFILE${NC}"
        echo ""
        if [ ${#WILL_INSTALL[@]} -gt 0 ]; then
            echo -e "${BLUE}Would install:${NC}"
            printf '  - %s\n' "${WILL_INSTALL[@]}"
            echo ""
        fi
        if [ ${#WILL_SKIP[@]} -gt 0 ]; then
            echo -e "${GREEN}Already installed / skipped:${NC}"
            printf '  - %s\n' "${WILL_SKIP[@]}"
            echo ""
        fi
        echo "Run without --dry-run to perform the installation."
    else
        echo -e "${GREEN}Installation complete!${NC}"
        echo "==================================="
        echo ""
        echo -e "${CYAN}Profile installed: $PROFILE${NC}"
        echo ""
        if [ ${#INSTALLED[@]} -gt 0 ]; then
            echo -e "${GREEN}Newly installed:${NC}"
            printf '  - %s\n' "${INSTALLED[@]}"
            echo ""
        fi
        if [ ${#WILL_SKIP[@]} -gt 0 ]; then
            echo -e "${BLUE}Already installed / skipped:${NC}"
            printf '  - %s\n' "${WILL_SKIP[@]}"
            echo ""
        fi
        if [ "$WSL_MODE" = true ]; then
            echo "WSL next steps:"
            echo "  - Restart WSL from Windows PowerShell ('wsl --shutdown') and reopen Ubuntu for Docker group & shell changes."
            echo "  - Install JetBrainsMono Nerd Font on Windows for Windows Terminal: winget install DEVCOM.JetBrainsMonoNerdFont"
        else
            echo "Please log out and log back in for all changes to take effect."
        fi
    fi
}

main "$@"
