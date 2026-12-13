#!/bin/bash

set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.local/share/mise/shims:/usr/local/go/bin:$PATH"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "[INFO] $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }
log_warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }

cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        log_error "Dotfiles installation failed. Check the error above."
    fi
    exit $exit_code
}

trap cleanup EXIT

# Default dotfiles URL (HTTPS, not SSH)
DOTFILES_URL="https://github.com/profemzy/dotfiles.git"
REPO_NAME="dotfiles"
DOTFILES_DIR="$HOME/$REPO_NAME"

usage() {
    cat << EOF
Usage: $(basename "$0") [OPTIONS]

Clone and apply dotfiles using GNU Stow.

OPTIONS:
    --dotfiles-url URL    Custom dotfiles repository URL (default: $DOTFILES_URL)
    -h, --help            Show this help message
EOF
    exit "${1:-0}"
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --dotfiles-url)
            if [[ -z "${2:-}" ]]; then
                log_error "--dotfiles-url requires a URL"
                exit 1
            fi
            DOTFILES_URL="$2"
            shift 2
            ;;
        -h|--help)
            usage 0
            ;;
        *)
            log_error "Unknown option: $1"
            exit 1
            ;;
    esac
done

# Check if stow is installed
if ! command -v stow &>/dev/null; then
    log_error "stow is not installed. Please run ./install-stow.sh first."
    exit 1
fi

cd "$HOME" || exit 1

timestamp="$(date +%Y%m%d%H%M%S)"

# Check if the repository already exists
if [ -d "$DOTFILES_DIR" ]; then
    # Verify it's a valid git repository with correct remote
    if [ -d "$DOTFILES_DIR/.git" ]; then
        current_remote=$(git -C "$DOTFILES_DIR" remote get-url origin 2>/dev/null || echo "")
        if [ "$current_remote" = "$DOTFILES_URL" ]; then
            log_info "Repository '$REPO_NAME' already exists with correct remote. Skipping clone"
        else
            log_warning "Repository exists but remote differs. Expected: $DOTFILES_URL, Found: $current_remote"
            log_info "Updating remote URL..."
            git -C "$DOTFILES_DIR" remote set-url origin "$DOTFILES_URL"
        fi
    else
        dotfiles_backup="$HOME/${REPO_NAME}.pre-dotfiles.${timestamp}"
        log_warning "Directory exists but is not a git repository. Backing up to $(basename "$dotfiles_backup") and re-cloning..."
        mv "$DOTFILES_DIR" "$dotfiles_backup"
    fi
fi

if [ ! -d "$DOTFILES_DIR" ]; then
    log_info "Cloning dotfiles repository from: $DOTFILES_URL"
    if ! git clone "$DOTFILES_URL" "$DOTFILES_DIR"; then
        log_error "Failed to clone the dotfiles repository"
        log_info "If using a private repository, ensure you have access credentials configured"
        log_info "For HTTPS authentication, you may need to use a credential helper or personal access token"
        exit 1
    fi
fi

log_info "Preparing configs..."

# Ensure ~/.config exists so stow does not symlink the entire ~/.config directory
mkdir -p "$HOME/.config"

if [ ! -f "$HOME/.zprofile" ]; then
    log_info "Creating .zprofile to load .profile for zsh login shells"
    cat > "$HOME/.zprofile" <<'EOF'
[ -f "$HOME/.profile" ] && . "$HOME/.profile"
EOF
elif ! grep -Fqx '[ -f "$HOME/.profile" ] && . "$HOME/.profile"' "$HOME/.zprofile"; then
    log_info "Adding .profile loading to existing .zprofile"
    printf '\n%s\n' '[ -f "$HOME/.profile" ] && . "$HOME/.profile"' >> "$HOME/.zprofile"
fi

# Only back up/replace targets for packages actually present in the dotfiles repo
if [ -d "$DOTFILES_DIR/zshrc" ] && [ -e "$HOME/.zshrc" ] && [ ! -L "$HOME/.zshrc" ]; then
    backup_path="$HOME/.zshrc.pre-dotfiles.${timestamp}"
    log_info "Backing up existing .zshrc to $(basename "$backup_path")"
    mv "$HOME/.zshrc" "$backup_path"
fi

if [ -d "$DOTFILES_DIR/nvim" ]; then
    if [ -e "$HOME/.config/nvim" ] && [ ! -L "$HOME/.config/nvim" ]; then
        nvim_backup="$HOME/.config/nvim.pre-dotfiles.${timestamp}"
        log_info "Backing up existing nvim config to $(basename "$nvim_backup")"
        mv "$HOME/.config/nvim" "$nvim_backup"
    fi

    # Remove nvim cache/data directories only when replacing/stowing nvim config
    log_info "Cleaning nvim caches..."
    rm -rf "$HOME/.local/share/nvim/" "$HOME/.cache/nvim/"
fi

if [ -d "$DOTFILES_DIR/starship" ] && [ -e "$HOME/.config/starship.toml" ] && [ ! -L "$HOME/.config/starship.toml" ]; then
    starship_backup="$HOME/.config/starship.toml.pre-dotfiles.${timestamp}"
    log_info "Backing up existing starship config to $(basename "$starship_backup")"
    mv "$HOME/.config/starship.toml" "$starship_backup"
fi

cd "$DOTFILES_DIR" || exit 1

log_info "Applying dotfiles with stow..."

# Apply each stow package with error handling
# Note: Skipping ghostty and hyprland for Ubuntu/Pop!_OS
for pkg in zshrc nvim starship; do
    if [ -d "$pkg" ]; then
        if ! stow --restow "$pkg"; then
            log_error "Failed to stow: $pkg"
            exit 1
        fi
        log_success "Applied: $pkg"
    else
        log_info "Skipping $pkg (directory not found)"
    fi
done

log_success "Dotfiles setup complete!"
