#!/bin/bash

set -euo pipefail

# ============================================================================
# ubuntu-dev-bootstrap - Bootstrap Installer
# ============================================================================
# This is the curl-accessible entry point for ubuntu-dev-bootstrap.
# It downloads the repository to a temporary directory, prompts the user
# for configuration (in interactive mode), runs the installer, and cleans up.
#
# Usage:
#   curl -sSL https://raw.githubusercontent.com/profemzy/ubuntu-dev-bootstrap/master/install.sh | bash
#   curl -sSL ... | bash -s -- --profile devops --non-interactive
# ============================================================================

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# Available components (kept in sync with install-all.sh for --skip validation)
AVAILABLE_COMPONENTS="zsh shelltools fastfetch uv rust golang mise nodejs ruby docker stow dotfiles tmux lazyvim devops lazygit lazydocker claude agy zed shell"

# Default values
PROFILE="full"
PROFILE_SET=false
DOTFILES_URL="https://github.com/profemzy/dotfiles.git"
DOTFILES_SET=false
WSL_MODE=false
WSL_SET=false
WSL_DETECTED=false
USE_ZSH=false
NON_INTERACTIVE=false
DRY_RUN=false
VERBOSE=false
declare -a SKIP_COMPONENTS=()

# Temporary directory
TEMP_DIR=""
REPO_URL="https://github.com/profemzy/ubuntu-dev-bootstrap.git"
REPO_BRANCH="master"

# Logging functions
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }
log_warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_step() { echo -e "${CYAN}[$1]${NC} $2"; }

# An address can hold a password, which does not belong on the screen.
hide_password() { sed -E 's#(://)[^/@]*@#\1***@#' <<< "$1"; }

# Cleanup function
cleanup() {
    local exit_code=$?

    if [ -n "$TEMP_DIR" ] && [ -d "$TEMP_DIR" ]; then
        if [ "$VERBOSE" = true ]; then
            log_info "Cleaning up temporary directory: $TEMP_DIR"
        fi
        rm -rf "$TEMP_DIR"
    fi

    if [ $exit_code -ne 0 ]; then
        echo ""
        log_error "Installation failed. Check the output above for details."
    fi

    exit $exit_code
}

trap cleanup EXIT

# Usage information
usage() {
    local exit_code="${1:-0}"
    cat << EOF
Usage: install.sh [OPTIONS]

Ubuntu Developer Bootstrap - Automated development environment setup

OPTIONS:
    -p, --profile PROFILE     Installation profile (minimal, frontend, devops, full)
    -d, --dotfiles URL        Custom dotfiles repository URL
    -s, --skip COMP           Skip component(s). Can be used multiple times or comma-separated
    --wsl                     Enable WSL-specific setup (auto-detected on WSL)
    --no-wsl                  Disable WSL-specific setup even if running in WSL
    --zsh                     Install Zsh and make it the default shell, instead of Bash
    -n, --non-interactive     Skip all prompts, use defaults
    --dry-run                 Preview what would be installed
    -v, --verbose             Show detailed output
    -h, --help                Show this help message

PROFILES:
    minimal     Shell tools, mise, stow, dotfiles (base layer)
    frontend    minimal + Node.js, tmux, Lazygit, LazyVim, Claude Code, Antigravity CLI (agy)
    devops      minimal + Docker, Lazygit, Lazydocker, kubectl, helm, terraform, cloud/Git CLIs, Claude Code, agy
    full        frontend + devops + Ruby, Rust, Go, uv, fastfetch, Zed config

EXAMPLES:
    curl -sSL https://raw.githubusercontent.com/profemzy/ubuntu-dev-bootstrap/master/install.sh | bash
    curl -sSL ... | bash -s -- --profile devops
    curl -sSL ... | bash -s -- --profile minimal --non-interactive
    curl -sSL ... | bash -s -- --dry-run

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
    local comp="$1"
    if ! word_in_list "$comp" "$AVAILABLE_COMPONENTS"; then
        log_error "Unknown component: $comp"
        echo "Available components: $AVAILABLE_COMPONENTS"
        exit 1
    fi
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
                PROFILE_SET=true
                shift 2
                ;;
            -d|--dotfiles)
                if [[ -z "${2:-}" ]]; then
                    log_error "--dotfiles requires a URL"
                    exit 1
                fi
                DOTFILES_URL="$2"
                DOTFILES_SET=true
                shift 2
                ;;
            -s|--skip)
                if [[ -z "${2:-}" ]]; then
                    log_error "--skip requires a component name"
                    exit 1
                fi
                local -a comps=()
                local comp
                IFS=',' read -ra comps <<< "$2"
                for comp in "${comps[@]}"; do
                    validate_component "$comp"
                    SKIP_COMPONENTS+=("$comp")
                done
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

# Validate profile name
validate_profile() {
    local profile="$1"
    case "$profile" in
        minimal|frontend|devops|full)
            return 0
            ;;
        *)
            log_error "Invalid profile: $profile"
            echo "Valid profiles: minimal frontend devops full"
            exit 1
            ;;
    esac
}

# Check if running inside Windows Subsystem for Linux (WSL)
is_wsl_env() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] || grep -qiE 'microsoft|wsl' "${WSL_PROC_VERSION_FILE:-/proc/version}" 2>/dev/null
}

# Check if running interactively (stdin is not a tty)
# When piped via curl | bash, stdin is the script content, not the terminal
is_piped() {
    [ ! -t 0 ]
}

# Check if a controlling terminal can actually be opened
tty_available() {
    { : </dev/tty; } 2>/dev/null
}

# Read a single line from terminal (handles curl | bash piped stdin safely)
read_from_user() {
    local __resultvar="$1"
    local input=""

    set +e
    if is_piped; then
        if tty_available; then
            read -r input < /dev/tty
        fi
    else
        read -r input
    fi
    set -e

    printf -v "$__resultvar" '%s' "$input"
}

# Prompt user for profile selection (interactive mode)
prompt_profile() {
    echo ""
    echo "Select an installation profile:"
    echo ""
    echo "  1) minimal     - Shell tools, mise, stow, dotfiles (base layer)"
    echo "  2) frontend    - minimal + Node.js, tmux, Lazygit, LazyVim, Claude Code, agy"
    echo "  3) devops      - minimal + Docker, Lazygit, Lazydocker, kubectl, helm, terraform, cloud/Git CLIs, Claude Code, agy"
    echo "  4) full        - frontend + devops + Ruby, Rust, Go, uv, fastfetch, Zed config"
    echo ""
    echo -n "Enter choice [1-4] (default: 4): "

    local choice=""
    read_from_user choice

    # Default to 4 if read failed or returned empty
    choice="${choice:-4}"

    case "$choice" in
        1) PROFILE="minimal" ;;
        2) PROFILE="frontend" ;;
        3) PROFILE="devops" ;;
        4) PROFILE="full" ;;
        *) log_warning "Invalid choice, using default (full)"; PROFILE="full" ;;
    esac

    log_info "Selected profile: $PROFILE"
}

# Prompt user for dotfiles URL (interactive mode)
prompt_dotfiles() {
    echo ""
    echo "Dotfiles configuration:"
    echo ""
    echo "  Default: https://github.com/profemzy/dotfiles.git"
    echo ""
    echo "Enter a custom dotfiles URL (or press Enter for default):"
    echo -n "> "

    local custom_url=""
    read_from_user custom_url

    if [[ -n "$custom_url" ]]; then
        DOTFILES_URL="$custom_url"
        log_info "Using custom dotfiles: $(hide_password "$DOTFILES_URL")"
    else
        log_info "Using default dotfiles: $DOTFILES_URL"
    fi
}

# Prompt user for optional WSL-specific setup (interactive mode)
prompt_wsl() {
    echo ""
    local answer=""
    if [ "$WSL_DETECTED" = true ]; then
        echo "WSL environment detected."
        echo -n "Enable WSL-specific setup (skips desktop Zed config, adapts Docker & terminal font guidance)? [Y/n]: "
        read_from_user answer
        case "$answer" in
            [nN]|[nN][oO])
                WSL_MODE=false
                log_info "WSL mode: disabled"
                ;;
            *)
                WSL_MODE=true
                log_info "WSL mode: enabled"
                ;;
        esac
    else
        echo -n "Are you installing on WSL (Windows Subsystem for Linux)? [y/N]: "
        read_from_user answer
        case "$answer" in
            [yY]|[yY][eE][sS])
                WSL_MODE=true
                log_info "WSL mode: enabled"
                ;;
            *)
                WSL_MODE=false
                log_info "WSL mode: disabled"
                ;;
        esac
    fi
}

# Download repository to temporary directory
download_repo() {
    log_step "1" "Downloading ubuntu-dev-bootstrap..."

    if [ "$DRY_RUN" = true ]; then
        log_warning "[DRY-RUN] Would clone repository to a temporary directory under /tmp"
        return 0
    fi

    if ! command -v git &>/dev/null; then
        log_error "git is not installed. Please install git first (e.g., sudo apt install -y git)."
        exit 1
    fi

    TEMP_DIR="$(mktemp -d /tmp/ubuntu-dev-bootstrap-XXXXXXXXXX)"

    if ! git clone --branch "$REPO_BRANCH" --depth 1 "$REPO_URL" "$TEMP_DIR" 2>&1; then
        log_error "Failed to clone repository"
        log_info "Ensure you have internet access and git installed"
        exit 1
    fi

    log_success "Repository downloaded to: $TEMP_DIR"
}

# Run the installer
run_installer() {
    log_step "2" "Running installation..."

    local installer_args=(
        "--profile" "$PROFILE"
        "--dotfiles-url" "$DOTFILES_URL"
    )

    if [ "$WSL_MODE" = true ]; then
        installer_args+=("--wsl")
    else
        installer_args+=("--no-wsl")
    fi

    if [ "$USE_ZSH" = true ]; then
        installer_args+=("--zsh")
    fi

    if [ "$NON_INTERACTIVE" = true ]; then
        installer_args+=("--non-interactive")
    fi

    if [ "$VERBOSE" = true ]; then
        installer_args+=("--verbose")
    fi

    if [ ${#SKIP_COMPONENTS[@]} -gt 0 ]; then
        local skip
        for skip in "${SKIP_COMPONENTS[@]}"; do
            installer_args+=("--skip" "$skip")
        done
    fi

    if [ "$DRY_RUN" = true ]; then
        log_warning "[DRY-RUN] Would run: ./install-all.sh ${installer_args[*]}"
        echo ""
        echo "Components that would be installed for '$PROFILE' profile:"
        case "$PROFILE" in
            minimal)
                echo "  - shelltools, stow, mise, dotfiles"
                ;;
            frontend)
                echo "  - minimal + nodejs, tmux, lazygit, lazyvim, claude, agy"
                ;;
            devops)
                echo "  - minimal + docker, lazygit, lazydocker, kubectl, helm, terraform, ansible"
                echo "  - cloud/Git CLIs: aws, gcloud, az, gh, glab"
                echo "  - k9s, argocd, flux, stern, yq, httpie, claude, agy"
                ;;
            full)
                echo "  - frontend + devops + ruby, rust, golang, uv, fastfetch, zed"
                ;;
        esac
        [ "$USE_ZSH" = false ] || echo "  - zsh, as the default shell"
        return 0
    fi

    cd "$TEMP_DIR"

    if [ "$VERBOSE" = true ]; then
        log_info "Running: ./install-all.sh ${installer_args[*]}"
    fi

    if ! bash ./install-all.sh "${installer_args[@]}"; then
        log_error "Installation failed"
        exit 1
    fi
}

# Print next steps
print_next_steps() {
    if [ "$DRY_RUN" = true ]; then
        echo ""
        echo "==================================="
        echo -e "${YELLOW}DRY RUN COMPLETE${NC}"
        echo "==================================="
        echo ""
        echo "Run without --dry-run to perform the actual installation."
        return 0
    fi

    echo ""
    echo "==================================="
    echo -e "${GREEN}INSTALLATION COMPLETE${NC}"
    echo "==================================="
    echo ""
    echo "Next steps:"
    if [ "$WSL_MODE" = true ]; then
        echo "  1. Restart WSL from Windows PowerShell ('wsl --shutdown') and reopen Ubuntu"
        echo "     so Docker group and shell changes take effect"
        echo "  2. Install JetBrainsMono Nerd Font on Windows for Windows Terminal:"
        echo "     winget install DEVCOM.JetBrainsMonoNerdFont"
        echo "  3. Configure cloud CLI authentication (use --no-launch-browser / --use-device-code if needed):"
    else
        echo "  1. Log out and log back in for all changes to take effect"
        echo "  2. Configure cloud CLI authentication:"
    fi
    echo "     - AWS:        aws configure"
    echo "     - Google:     gcloud init"
    echo "     - Azure:      az login"
    echo "     - GitHub:     gh auth login"
    echo "     - GitLab:     glab auth login --hostname gitlab.com"
    echo "     - Claude:     claude"
    echo "     - Antigravity: agy"
    if [ "$WSL_MODE" = true ]; then
        echo "  4. Configure Kubernetes:"
    else
        echo "  3. Configure Kubernetes:"
    fi
    echo "     - kubectl:    kubectl config view"
    echo "     - ArgoCD:     argocd login <server>"
    echo "     - Flux:       flux check --pre"
    echo ""
}

# Main function
main() {
    # Parse arguments passed via curl | bash -s --
    parse_args "$@"

    # Validate profile
    validate_profile "$PROFILE"

    echo "==================================="
    echo -e "${CYAN}Ubuntu Developer Bootstrap${NC}"
    echo "==================================="
    echo ""

    # Detect WSL environment
    if is_wsl_env; then
        WSL_DETECTED=true
    fi

    # Switch to non-interactive mode when running headless without a controlling TTY
    if [ "$DRY_RUN" = false ] && [ "$NON_INTERACTIVE" = false ] && is_piped && ! tty_available; then
        log_warning "No controlling terminal available; switching to non-interactive mode"
        NON_INTERACTIVE=true
    fi

    # Interactive prompts (only for values not explicitly supplied via CLI flags)
    if [ "$NON_INTERACTIVE" = false ] && [ "$DRY_RUN" = false ]; then
        if [ "$PROFILE_SET" = false ]; then
            prompt_profile
        else
            log_info "Profile: $PROFILE"
        fi
        if [ "$DOTFILES_SET" = false ]; then
            prompt_dotfiles
        else
            log_info "Dotfiles: $(hide_password "$DOTFILES_URL")"
        fi
        if [ "$WSL_SET" = false ]; then
            prompt_wsl
        else
            log_info "WSL mode: $([ "$WSL_MODE" = true ] && echo enabled || echo disabled)"
        fi
    else
        if [ "$WSL_SET" = false ] && [ "$WSL_DETECTED" = true ]; then
            WSL_MODE=true
        fi
        log_info "Profile: $PROFILE"
        log_info "Dotfiles: $(hide_password "$DOTFILES_URL")"
        if [ "$WSL_MODE" = true ]; then
            if [ "$WSL_SET" = true ]; then
                log_info "WSL mode: enabled"
            else
                log_info "WSL mode: enabled (auto-detected)"
            fi
        elif [ "$WSL_SET" = true ]; then
            log_info "WSL mode: disabled"
        fi
        if [ "$NON_INTERACTIVE" = true ]; then
            log_info "Mode: non-interactive"
        fi
        if [ "$DRY_RUN" = true ]; then
            log_info "Mode: dry-run"
        fi
    fi

    # Download and run
    download_repo
    run_installer

    # Print next steps
    print_next_steps
}

main "$@"