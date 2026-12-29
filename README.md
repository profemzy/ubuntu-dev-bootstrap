# Ubuntu Developer Bootstrap

Automated setup for a fresh Ubuntu 24.04+ development environment. Install a complete development toolkit in minutes via a single curl command.

## Overview

This repository contains automated setup scripts to configure an Ubuntu system with development tools, DevOps utilities, and personalized configurations. All scripts are **idempotent** and safe to run multiple times.

**Target Systems:**
- Ubuntu 24.04 LTS (Noble Numbat)
- Ubuntu 26.04 LTS and future versions
- Pop!_OS 24.04+ (Ubuntu derivative)
- WSL2 (Ubuntu on Windows) - optional WSL mode (auto-detected or selected interactively)

## Quick Start

### One-Line Installation

```bash
curl -sSL https://raw.githubusercontent.com/profemzy/ubuntu-dev-bootstrap/master/install.sh | bash
```

This will prompt you to select a profile and optionally provide custom dotfiles. For automated/CI environments:

```bash
curl -sSL https://raw.githubusercontent.com/profemzy/ubuntu-dev-bootstrap/master/install.sh | bash -s -- --profile devops --non-interactive
```

### Preview Installation

See what would be installed without making changes:

```bash
curl -sSL https://raw.githubusercontent.com/profemzy/ubuntu-dev-bootstrap/master/install.sh | bash -s -- --dry-run
```

## Installation Profiles

Built-in profiles for different developer needs:

| Profile | Description | Components |
|---------|-------------|------------|
| `minimal` | Base layer | shelltools (starship, zoxide, fzf, fonts), mise, stow, dotfiles |
| `frontend` | Web development | minimal + Node.js, tmux, Lazygit, LazyVim, Claude Code, Antigravity CLI (`agy`) |
| `devops` | Infrastructure | minimal + Docker, Lazygit, Lazydocker, kubectl, helm, terraform, cloud/Git CLIs (`gh`, `glab`), k9s, argocd, flux, Claude Code, `agy` |
| `full` | Complete toolkit | frontend + devops + Ruby, Rust, Go, uv, fastfetch, Zed config |

**Default profile:** `full`

**Shell:** Bash, which comes with Ubuntu, stays the default, because scripts and AI agents usually expect it.
Add `--zsh` to install Zsh and make it the default.
A shell that you already changed is left alone.

### Examples

#### Bootstrap entrypoint (`install.sh`)

```bash
# Install with the default full profile
./install.sh

# Install DevOps profile non-interactively
./install.sh --profile devops --non-interactive

# Preview a minimal install with custom dotfiles
./install.sh --profile minimal --dotfiles https://github.com/yourname/dotfiles.git --dry-run
```

#### Local orchestrator (`install-all.sh`)

```bash
# Install DevOps profile
./install-all.sh --profile devops

# Install minimal profile with custom dotfiles
./install-all.sh --profile minimal --dotfiles-url https://github.com/yourname/dotfiles.git

# Preview frontend profile
./install-all.sh --profile frontend --dry-run

# Use Zsh instead of Bash
./install-all.sh --profile devops --zsh

# Skip specific components beyond profile
./install-all.sh --profile full --skip docker,ruby
```

## Command Line Options

### `install.sh` (bootstrap entrypoint)

```bash
./install.sh [OPTIONS]

OPTIONS:
    -p, --profile PROFILE     Installation profile (minimal, frontend, devops, full)
    -d, --dotfiles URL        Custom dotfiles repository URL (HTTPS)
    -s, --skip COMP           Skip component(s). Can be used multiple times or comma-separated
    --wsl                     Enable WSL-specific setup (auto-detected on WSL)
    --no-wsl                  Disable WSL-specific setup even if running in WSL
    --zsh                     Install Zsh and make it the default shell, instead of Bash
    -n, --non-interactive     Skip all prompts, use defaults
    --dry-run                 Preview what would be installed
    -v, --verbose             Show detailed output
    -h, --help                Show help message
```

### `install-all.sh` (local orchestrator)

```bash
./install-all.sh [OPTIONS]

OPTIONS:
    -p, --profile PROFILE     Installation profile (minimal, frontend, devops, full)
    -d, --dotfiles-url URL    Custom dotfiles repository URL (HTTPS)
    --wsl                     Enable WSL-specific setup (auto-detected on WSL)
    --no-wsl                  Disable WSL-specific setup even if running in WSL
    --zsh                     Install Zsh and make it the default shell, instead of Bash
    -n, --non-interactive     Skip all prompts, use defaults
    -s, --skip COMP           Skip component(s). Can be used multiple times
    --dry-run                 Preview what would be installed
    -v, --verbose             Show detailed output
    -h, --help                Show help message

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
    devops      DevOps tools (kubectl, helm, terraform, cloud CLIs, etc.)
    lazygit     Lazygit (terminal UI for Git)
    lazydocker  Lazydocker (terminal UI for Docker)
    claude      Claude Code CLI
    agy         Google Antigravity CLI
    zed         Configure Zed to allow emulated GPUs
    shell       Set Zsh as default shell (only with --zsh)
```

## What's Included

### Shell & Tools
- **Bash** - The shell of Ubuntu. **Zsh** is optional, with `--zsh`
- **tmux** - Terminal multiplexer
- **starship** - Cross-shell prompt, started from your `.bashrc` and `.zshrc` like zoxide, fzf and direnv
- **zoxide** - Smart directory jumper
- **fzf** - Fuzzy finder
- **nerd fonts** - JetBrains Mono Nerd Font

### Version Management
- **mise** - Fast, polyglot version manager (replaces asdf)

### Development Languages
- **Node.js** (v25) - JavaScript/TypeScript runtime (prefix-pinned)
- **Ruby** (v3.4) - Ruby programming language (prefix-pinned)
- **Rust** - Via Ubuntu's rustup package
- **Go** - Latest stable
- **uv** - Python package manager

### Container Runtime
- **Docker CE** - Container runtime with docker-compose plugin
- **docker-buildx** - Multi-platform build support

### DevOps Tools

**Kubernetes:**
- **kubectl** - Kubernetes CLI (latest stable)
- **kubectx** - Context switcher
- **kubens** - Namespace switcher
- **helm** - Package manager
- **k9s** - Terminal UI
- **stern** - Multi-pod log tailing

**GitOps:**
- **argocd** - GitOps continuous delivery
- **flux** - Flux GitOps operator

**Infrastructure:**
- **terraform** - Infrastructure as Code
- **ansible** - Configuration management

**Cloud & Git CLIs:**
- **aws-cli** (v2) - Amazon Web Services
- **gcloud** - Google Cloud Platform, with the sign-in for GKE clusters that `kubectl` needs
- **azure-cli** - Microsoft Azure
- **gh** - GitHub CLI
- **glab** - GitLab CLI

**AI Coding CLIs:**
- **Claude Code** (`claude`) - Anthropic terminal coding agent
- **Antigravity CLI** (`agy`) - Google Antigravity terminal agent

**Utilities:**
- **yq** - YAML/XML/TOML processor
- **httpie** - User-friendly HTTP client

**Terminal UIs:**
- **Lazygit** - Terminal UI for git
- **Lazydocker** - Terminal UI for Docker
- **LazyVim** - Preconfigured Neovim distribution (installs Neovim as prerequisite)

### Dotfiles
Pre-configured dotfiles from [profemzy/dotfiles](https://github.com/profemzy/dotfiles):
- Neovim configuration
- Starship prompt
- Zsh configuration

Use your own dotfiles by providing a URL:
```bash
./install.sh --dotfiles https://github.com/yourname/dotfiles.git
```

## Post-Installation Setup

After installation, configure authentication for cloud services:

### AWS CLI
```bash
aws configure
# Enter Access Key ID, Secret Access Key, region, output format
```

### Google Cloud CLI
```bash
gcloud init
# Follow interactive setup to authenticate and select project
```

### Azure CLI
```bash
az login
# Opens browser for authentication
az account list  # List subscriptions
az account set --subscription <id>  # Select subscription
```

### GitHub CLI
```bash
gh auth login
# Follow interactive setup
gh repo list  # Verify access
```

### GitLab CLI
```bash
glab auth login --hostname gitlab.com
# Authenticate with GitLab.com (or pass your self-managed GitLab hostname; use --device on headless machines)
glab repo list  # Verify access
```

### Claude Code & Antigravity CLI
```bash
claude   # Launch Claude Code and sign in
agy      # Launch Antigravity CLI and sign in
```

### Kubernetes
```bash
kubectl config view              # View current config
kubectl config get-contexts      # List contexts
kubectx                         # Switch contexts
kubens                          # Switch namespaces
k9s                             # Launch TUI
```

### ArgoCD
```bash
argocd login <server>           # Login to ArgoCD
argocd app list                 # List applications
```

### Flux
```bash
flux check --pre                # Check prerequisites
flux bootstrap github           # Bootstrap on cluster
```

**Important:** Log out and log back in for Docker group and shell changes to take effect (or restart WSL via `wsl --shutdown` in Windows PowerShell).

## WSL2 (Ubuntu on Windows)

WSL support is optional and works via auto-detection, interactive prompt, or explicit flags:

- **Auto-detection:** When running inside WSL (`$WSL_DISTRO_NAME`, `$WSL_INTEROP`, or `/proc/version`), `install.sh` and `install-all.sh` detect WSL automatically. In interactive mode they ask whether to enable WSL-specific setup (default: Yes); in `--non-interactive` or `--dry-run` mode it is enabled automatically.
- **Explicit override:** Pass `--wsl` to enable WSL mode explicitly, or `--no-wsl` to disable it even inside WSL.

```bash
# Auto-detected / interactive prompt
./install.sh

# Non-interactive with WSL mode explicitly enabled
./install-all.sh --profile full --wsl --non-interactive

# Opt out of WSL mode
./install-all.sh --profile full --no-wsl
```

**What WSL mode adapts:**
- Skips the Linux desktop Zed GPU config (`configure-zed.sh`) automatically.
- Installs `fontconfig` and `xz-utils` if missing on minimal WSL Ubuntu images before installing Nerd Fonts, and reminds you to install `JetBrainsMono Nerd Font` on Windows (`winget install DEVCOM.JetBrainsMonoNerdFont`) for Windows Terminal.
- Installs a WSL `xdg-open` wrapper in `~/.local/bin/xdg-open` (when `xdg-open` is not already installed) that opens URLs and files in Windows via `wslview`, PowerShell `Start-Process`, or `explorer.exe` so browser-based CLI logins (`glab`, `gh`, `az`, etc.) work automatically.
- Installs `wsl-sync-chrome-devtools` (`~/.local/bin/wsl-sync-chrome-devtools`) and enables `wsl-chrome-devtools-sync.service` (systemd user unit) to keep Windows Chrome's `DevToolsActivePort` synced as a regular file (`600`) in `~/.config/google-chrome/DevToolsActivePort` for agent `/browser` automation (with `networkingMode=mirrored` in `.wslconfig` and `chrome://inspect/#remote-debugging` enabled).
- Recognizes Docker Desktop WSL2 integration if already available, and falls back from `systemctl` to `service docker start` when systemd is not enabled in `/etc/wsl.conf`.
- Prints WSL-specific next steps (`wsl --shutdown` to apply `docker` group and shell changes).

## Version Management with mise

mise manages language versions per-project or globally.

### Common Commands

```bash
# Install versions
mise install                    # Install all from config
mise install node@25            # Install latest Node.js 25.x
mise install ruby@3.4           # Install Ruby 3.4.x

# Set versions
mise use -g node@25             # Set globally
mise use node@18                # Set for current project

# View versions
mise current                    # Active versions
mise ls                         # All installed
mise ls node                    # Node versions only

# Upgrade
mise upgrade                    # Upgrade all
mise upgrade node               # Upgrade Node.js only
```

## Docker

After installation:
```bash
# Verify
docker run hello-world

# Use compose
docker compose up -d
docker compose down
```

## Individual Scripts

Install components separately:

```bash
./install-zsh.sh              # Zsh shell
./install-shell-tools.sh      # starship, zoxide, fzf, fonts
./install-mise.sh             # mise version manager
./install-nodejs.sh           # Node.js via mise
./install-ruby.sh             # Ruby via mise
./install-docker.sh           # Docker CE + compose
./install-stow.sh             # GNU stow
./install-dotfiles.sh         # Clone and apply dotfiles
./install-tmux.sh             # Tmux terminal multiplexer
./install-devops-tools.sh     # All DevOps tooling
./install-lazygit.sh          # Lazygit terminal UI for Git
./install-lazydocker.sh       # Lazydocker terminal UI for Docker
./install-lazyvim.sh          # LazyVim (Neovim + config)
./install-claude-code.sh      # Claude Code CLI
./install-agy.sh              # Google Antigravity CLI (agy)
./set-shell.sh                # Set Zsh as default
```

## Single Items

`apply.sh` installs, updates or checks single tools instead of a profile:

```bash
./apply.sh --list                          # Every known item
./apply.sh --items kubectl,helm,jq         # Install
./apply.sh --items kubectl,helm --check    # What is there?
./apply.sh --items kubectl,helm --update   # Update
```

An app can drive it too, see [docs/INTERFACE.md](docs/INTERFACE.md).
To add a tool, add a line to `lib/items.conf`.

## Troubleshooting

### A run was interrupted

Run the same command again.
It finishes what was cut off and skips what is there.

### Behind a company proxy that inspects traffic

Downloads fail until Ubuntu trusts the certificate of your company.
Copy it to `/usr/local/share/ca-certificates/` with the extension `.crt`, then run `sudo update-ca-certificates`.

### mise: "missing: ruby@3.4" or "missing: node@..."

```bash
mise install ruby@3.4
# or
mise install  # Install all from config
```

### Docker: "permission denied"

Log out and log back in for docker group membership:
```bash
groups  # Should include 'docker'
```

### Dotfiles: Clone fails

For HTTPS authentication with private repos, sign in with `gh auth login`.
In WSL you can also use the credential manager of Git for Windows:
```bash
./apply.sh --items git-credentials
```

### kubectl: "connection refused"

Ensure valid kubeconfig:
```bash
kubectl config view
kubectl config get-contexts
```

## Testing

Test suite using bats-core:

```bash
sudo apt install bats jq shellcheck

shellcheck *.sh lib/*.sh lib/assets/code lib/assets/xdg-open lib/assets/wsl-sync-chrome-devtools
bats tests/
```

The tests install nothing.
Real installs of every item run in GitHub Actions, on every pull request and once a week.

## File Structure

```
ubuntu-dev-bootstrap/
├── install.sh              # Bootstrap entry point (curl one-liner)
├── install-all.sh          # Main orchestrator with profiles
├── install-*.sh            # One script per component
├── configure-zed.sh        # Zed GPU config
├── set-shell.sh            # Set default shell
├── apply.sh                # Single items, for use by other programs
├── lib/
│   ├── items.conf          # Every item: what it is and where it comes from
│   ├── repos.conf          # apt repositories and the fingerprints of their keys
│   ├── core.sh             # Check, install, verify and report
│   ├── custom.sh           # Items that need more than a line in items.conf
│   ├── user.sh             # Everything that touches the home folder
│   ├── backup.sh           # The lines that name a backup or a new file
│   └── component.sh        # Start of every install-*.sh
├── docs/INTERFACE.md       # How to call apply.sh
└── tests/                  # bats tests
```

## Where Tools Come From

Nothing is piped from the internet into a shell, and nothing is installed without a check.

| Source | Used for | How it is checked |
|--------|----------|-------------------|
| Ubuntu | tmux, stow, zsh, ansible, httpie and others | Signed package lists |
| Official apt repositories | mise, Docker, Azure CLI, Google Cloud CLI, 1Password CLI, Claude Code, and Trippy where Ubuntu has no package for it | Signed, with the key pinned by fingerprint in `lib/repos.conf` |
| [mise](https://mise.jdx.dev/) | Most other tools | Signature, published checksum, or the digest that the release host recorded |
| Amazon | aws-cli and its Session Manager plugin | Amazon's signature, with the key pinned in `lib/keys` |

A tool without any of these is refused.
`mise upgrade` updates what mise installed, and `sudo apt upgrade` updates the rest.
Node.js is pinned to 25.x and Ruby to 3.4.x in the standalone profiles.

## License

MIT License - see [LICENSE](LICENSE) file.

## Contributing

Personal setup repository - feel free to fork and adapt for your own use!