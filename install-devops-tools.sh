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

APT_UPDATED=false

ensure_apt_updated() {
    if [ "$APT_UPDATED" = false ]; then
        if sudo apt update; then
            APT_UPDATED=true
        else
            log_warning "apt update encountered errors"
            return 1
        fi
    fi
}

get_ubuntu_codename() {
    (. /etc/os-release 2>/dev/null && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
}

case "$(uname -m)" in
    x86_64|amd64)
        ARCH_AMD_ARM="amd64"
        ARCH_X86_AARCH="x86_64"
        ;;
    aarch64|arm64)
        ARCH_AMD_ARM="arm64"
        ARCH_X86_AARCH="aarch64"
        ;;
    *)
        ARCH_AMD_ARM=""
        ARCH_X86_AARCH=""
        log_warning "Unrecognized architecture $(uname -m); some binary downloads may be skipped"
        ;;
esac

install_gh_repo() {
    sudo mkdir -p -m 755 /etc/apt/keyrings

    if ! curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null; then
        log_error "Failed to download GitHub CLI keyring"
        return 1
    fi

    if [ ! -s /etc/apt/keyrings/githubcli-archive-keyring.gpg ]; then
        log_error "GitHub CLI keyring file is empty"
        return 1
    fi

    sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null
}

# Track failures
declare -a FAILED_PACKAGES=()

cleanup() {
    local exit_code=$?
    if [ ${#FAILED_PACKAGES[@]} -gt 0 ]; then
        echo ""
        log_warning "Some packages failed to install:"
        printf '  - %s\n' "${FAILED_PACKAGES[@]}"
        exit_code=1
    fi
    if [ $exit_code -ne 0 ]; then
        log_error "DevOps tools installation encountered errors."
    fi
    exit $exit_code
}

trap cleanup EXIT

echo "Installing DevOps tools..."
echo ""

# Function to check if a command exists
command_exists() {
    command -v "$1" &>/dev/null
}

# ============================================================================
# kubectl - Kubernetes CLI (using new pkgs.k8s.io repo)
# ============================================================================
echo "[1/17] kubectl - Kubernetes CLI"
if command_exists kubectl; then
    log_success "kubectl is already installed"
else
    log_info "Installing kubectl..."
    # Install prerequisites
    ensure_apt_updated || true
    if ! sudo apt install -y apt-transport-https ca-certificates curl gnupg; then
        log_error "Failed to install kubectl prerequisites"
        FAILED_PACKAGES+=("kubectl")
    else
        # Add Kubernetes GPG key (use latest stable minor version)
        sudo mkdir -p /etc/apt/keyrings
        sudo rm -f /etc/apt/keyrings/kubernetes-apt-keyring.gpg

        K8S_MINOR="$(curl -fsSL https://api.github.com/repos/kubernetes/kubernetes/releases/latest 2>/dev/null | grep '"tag_name"' | cut -d'"' -f4 | cut -d. -f1,2 || true)"
        if [ -z "$K8S_MINOR" ]; then
            K8S_MINOR="v1.36"
            log_info "Could not detect latest Kubernetes version, falling back to ${K8S_MINOR}"
        fi

        K8S_KEY_URL="https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key"
        log_info "Downloading Kubernetes GPG key from ${K8S_KEY_URL}..."
        KUBECTL_KEY_TMP="$(mktemp /tmp/kubernetes-Release-XXXXXX.key)"
        KUBECTL_KEY_OK=false
        if curl -fsSL "${K8S_KEY_URL}" -o "$KUBECTL_KEY_TMP"; then
            if [ -s "$KUBECTL_KEY_TMP" ]; then
                KUBECTL_KEY_OK=true
            else
                log_error "Kubernetes GPG key file is empty"
            fi
        else
            log_error "Failed to download Kubernetes GPG key from ${K8S_KEY_URL}"
        fi

        if [ "$KUBECTL_KEY_OK" = true ] && sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg "$KUBECTL_KEY_TMP"; then
            rm -f "$KUBECTL_KEY_TMP"
            # Add repository
            echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" | sudo tee /etc/apt/sources.list.d/kubernetes.list > /dev/null

            if sudo apt update && sudo apt install -y kubectl; then
                APT_UPDATED=true
                log_success "kubectl installed successfully"
            else
                log_error "Failed to install kubectl"
                FAILED_PACKAGES+=("kubectl")
            fi
        else
            rm -f "$KUBECTL_KEY_TMP"
            FAILED_PACKAGES+=("kubectl")
        fi
    fi
fi

# ============================================================================
# kubectx - Kubernetes context switcher
# ============================================================================
echo ""
echo "[2/17] kubectx - Kubernetes context switcher"
if command_exists kubectx; then
    log_success "kubectx is already installed"
else
    log_info "Installing kubectx..."
    ensure_apt_updated || true
    if sudo apt install -y kubectx; then
        log_success "kubectx installed successfully"
    else
        log_error "Failed to install kubectx"
        FAILED_PACKAGES+=("kubectx")
    fi
fi

# ============================================================================
# kubens - included with kubectx
# ============================================================================
echo ""
echo "[3/17] kubens - Kubernetes namespace switcher"
if command_exists kubens; then
    log_success "kubens is already installed (included with kubectx)"
else
    log_info "kubens should be included with kubectx package"
fi

# ============================================================================
# helm - Kubernetes package manager
# ============================================================================
echo ""
echo "[4/17] helm - Kubernetes package manager"
if command_exists helm; then
    log_success "helm is already installed"
else
    log_info "Installing helm..."
    if curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash; then
        log_success "helm installed successfully"
    else
        log_error "Failed to install helm"
        FAILED_PACKAGES+=("helm")
    fi
fi

# ============================================================================
# k9s - Kubernetes TUI
# ============================================================================
echo ""
echo "[5/17] k9s - Kubernetes TUI"
if command_exists k9s; then
    log_success "k9s is already installed"
else
    log_info "Installing k9s..."
    if [ -z "$ARCH_AMD_ARM" ]; then
        log_error "Unsupported architecture for k9s: $(uname -m)"
        FAILED_PACKAGES+=("k9s")
    else
        K9S_DEB="$(mktemp "/tmp/k9s_linux_${ARCH_AMD_ARM}-XXXXXX.deb")"
        if curl -fsSL -o "$K9S_DEB" "https://github.com/derailed/k9s/releases/latest/download/k9s_linux_${ARCH_AMD_ARM}.deb"; then
            chmod 644 "$K9S_DEB"
            if sudo apt install -y "$K9S_DEB"; then
                log_success "k9s installed successfully"
            else
                log_error "Failed to install k9s"
                FAILED_PACKAGES+=("k9s")
            fi
        else
            log_error "Failed to download k9s"
            FAILED_PACKAGES+=("k9s")
        fi
        rm -f "$K9S_DEB"
    fi
fi

# ============================================================================
# stern - Multi-pod log tailing
# ============================================================================
echo ""
echo "[6/17] stern - Multi-pod log tailing for Kubernetes"
if command_exists stern; then
    log_success "stern is already installed"
else
    log_info "Installing stern..."
    STERN_VERSION="$(curl -fsSL https://api.github.com/repos/stern/stern/releases/latest 2>/dev/null | grep '"tag_name"' | cut -d'"' -f4 || true)"
    if [ -z "$ARCH_AMD_ARM" ]; then
        log_error "Unsupported architecture for stern: $(uname -m)"
        FAILED_PACKAGES+=("stern")
    elif [ -n "$STERN_VERSION" ]; then
        STERN_TMP_DIR="$(mktemp -d /tmp/stern-XXXXXX)"
        STERN_TAR="${STERN_TMP_DIR}/stern_linux_${ARCH_AMD_ARM}.tar.gz"
        if curl -fsSL -o "$STERN_TAR" "https://github.com/stern/stern/releases/download/${STERN_VERSION}/stern_${STERN_VERSION#v}_linux_${ARCH_AMD_ARM}.tar.gz" \
            && tar -xzf "$STERN_TAR" -C "$STERN_TMP_DIR" \
            && sudo install -m 0755 "${STERN_TMP_DIR}/stern" /usr/local/bin/stern; then
            log_success "stern installed successfully"
        else
            log_error "Failed to install stern"
            FAILED_PACKAGES+=("stern")
        fi
        rm -rf "$STERN_TMP_DIR"
    else
        log_error "Failed to get stern version"
        FAILED_PACKAGES+=("stern")
    fi
fi

# ============================================================================
# argocd - GitOps continuous delivery
# ============================================================================
echo ""
echo "[7/17] argocd - GitOps continuous delivery"
if command_exists argocd; then
    log_success "argocd is already installed"
else
    log_info "Installing argocd..."
    if [ -z "$ARCH_AMD_ARM" ]; then
        log_error "Unsupported architecture for argocd: $(uname -m)"
        FAILED_PACKAGES+=("argocd")
    else
        ARGOCD_TMP="$(mktemp /tmp/argocd-XXXXXX)"
        if curl -fsSL -o "$ARGOCD_TMP" "https://github.com/argoproj/argo-cd/releases/latest/download/argocd-linux-${ARCH_AMD_ARM}" \
            && sudo install -m 555 "$ARGOCD_TMP" /usr/local/bin/argocd; then
            log_success "argocd installed successfully"
        else
            log_error "Failed to install argocd"
            FAILED_PACKAGES+=("argocd")
        fi
        rm -f "$ARGOCD_TMP"
    fi
fi

# ============================================================================
# flux - Flux GitOps operator
# ============================================================================
echo ""
echo "[8/17] flux - Flux GitOps operator"
if command_exists flux; then
    log_success "flux is already installed"
else
    log_info "Installing flux..."
    if curl -fsSL https://fluxcd.io/install.sh | sudo bash; then
        log_success "flux installed successfully"
    else
        log_error "Failed to install flux"
        FAILED_PACKAGES+=("flux")
    fi
fi

# ============================================================================
# terraform - Infrastructure as Code
# ============================================================================
echo ""
echo "[9/17] terraform - Infrastructure as Code"
if command_exists terraform; then
    log_success "terraform is already installed"
else
    log_info "Installing terraform..."
    ensure_apt_updated || true
    if ! sudo apt install -y gnupg curl; then
        log_error "Failed to install terraform prerequisites"
        FAILED_PACKAGES+=("terraform")
    else
        # Add HashiCorp GPG key
        sudo rm -f /usr/share/keyrings/hashicorp-archive-keyring.gpg
        if curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg; then
            # Determine the appropriate Ubuntu codename for the HashiCorp repo
            HASHICORP_CODENAME="$(get_ubuntu_codename)"
            HASHICORP_CODENAME="${HASHICORP_CODENAME:-noble}"
            if ! curl -fsSL "https://apt.releases.hashicorp.com/dists/${HASHICORP_CODENAME}/Release" -o /dev/null 2>/dev/null; then
                log_info "HashiCorp repo does not support '${HASHICORP_CODENAME}', falling back to 'noble'"
                HASHICORP_CODENAME="noble"
            fi

            # Add repository
            echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com ${HASHICORP_CODENAME} main" | sudo tee /etc/apt/sources.list.d/hashicorp.list > /dev/null

            if sudo apt update && sudo apt install -y terraform; then
                APT_UPDATED=true
                log_success "terraform installed successfully"
            else
                log_error "Failed to install terraform"
                FAILED_PACKAGES+=("terraform")
            fi
        else
            log_error "Failed to download HashiCorp GPG key"
            FAILED_PACKAGES+=("terraform")
        fi
    fi
fi

# ============================================================================
# ansible - Configuration management
# ============================================================================
echo ""
echo "[10/17] ansible - Configuration management"
if command_exists ansible; then
    log_success "ansible is already installed"
else
    log_info "Installing ansible..."
    ensure_apt_updated || true
    if sudo apt install -y ansible; then
        log_success "ansible installed successfully"
    else
        log_error "Failed to install ansible"
        FAILED_PACKAGES+=("ansible")
    fi
fi

# ============================================================================
# aws-cli - AWS Command Line Interface
# ============================================================================
echo ""
echo "[11/17] aws-cli - AWS Command Line Interface"
if command_exists aws; then
    log_success "aws-cli is already installed"
else
    log_info "Installing aws-cli v2..."
    if [ -z "$ARCH_X86_AARCH" ]; then
        log_error "Unsupported architecture for aws-cli: $(uname -m)"
        FAILED_PACKAGES+=("aws-cli")
    else
        ensure_apt_updated || true
        if ! sudo apt install -y unzip; then
            log_error "Failed to install unzip prerequisite for aws-cli"
            FAILED_PACKAGES+=("aws-cli")
        else
            AWS_TMP_DIR="$(mktemp -d /tmp/awscli-XXXXXX)"
            AWS_ZIP="${AWS_TMP_DIR}/awscliv2.zip"
            if curl -fsSL -o "$AWS_ZIP" "https://awscli.amazonaws.com/awscli-exe-linux-${ARCH_X86_AARCH}.zip" \
                && unzip -q -o "$AWS_ZIP" -d "$AWS_TMP_DIR" \
                && sudo "${AWS_TMP_DIR}/aws/install" --update; then
                log_success "aws-cli v2 installed successfully"
            else
                log_error "Failed to install aws-cli"
                FAILED_PACKAGES+=("aws-cli")
            fi
            rm -rf "$AWS_TMP_DIR"
        fi
    fi
fi

# ============================================================================
# gcloud - Google Cloud CLI
# ============================================================================
echo ""
echo "[12/17] gcloud - Google Cloud CLI"
if command_exists gcloud; then
    log_success "gcloud is already installed"
else
    log_info "Installing gcloud..."
    ensure_apt_updated || true
    if ! sudo apt install -y apt-transport-https ca-certificates gnupg curl; then
        log_error "Failed to install gcloud prerequisites"
        FAILED_PACKAGES+=("gcloud")
    else
        # Add Google Cloud GPG key
        sudo rm -f /usr/share/keyrings/cloud.google.gpg
        if curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | sudo gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg; then
            # Add repository
            echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" | sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list > /dev/null

            if sudo apt update && sudo apt install -y google-cloud-cli; then
                APT_UPDATED=true
                log_success "gcloud installed successfully"
            else
                log_error "Failed to install gcloud"
                FAILED_PACKAGES+=("gcloud")
            fi
        else
            log_error "Failed to download Google Cloud GPG key"
            FAILED_PACKAGES+=("gcloud")
        fi
    fi
fi

# ============================================================================
# az - Azure CLI
# ============================================================================
echo ""
echo "[13/17] az - Azure CLI"
if command_exists az; then
    log_success "azure-cli is already installed"
else
    log_info "Installing azure-cli..."
    if curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash; then
        log_success "azure-cli installed successfully"
    else
        log_error "Failed to install azure-cli"
        FAILED_PACKAGES+=("azure-cli")
    fi
fi

# ============================================================================
# gh - GitHub CLI (official apt repo, NOT snap)
# ============================================================================
echo ""
echo "[14/17] gh - GitHub CLI"
if command_exists gh; then
    log_success "gh is already installed"
else
    log_info "Installing gh..."
    if ! install_gh_repo; then
        log_error "Failed to configure gh apt repository"
        FAILED_PACKAGES+=("gh")
    else
        if sudo apt update && sudo apt install -y gh; then
            APT_UPDATED=true
            log_success "gh installed successfully"
        else
            log_error "Failed to install gh"
            FAILED_PACKAGES+=("gh")
        fi
    fi
fi

# ============================================================================
# glab - GitLab CLI
# ============================================================================
echo ""
echo "[15/17] glab - GitLab CLI"
if command_exists glab; then
    log_success "glab is already installed"
else
    log_info "Installing glab..."
    if [ -z "$ARCH_AMD_ARM" ]; then
        log_error "Unsupported architecture for glab: $(uname -m)"
        FAILED_PACKAGES+=("glab")
    else
        GLAB_TAG="$(curl -fsSL 'https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/releases/permalink/latest' 2>/dev/null | grep -oE '"tag_name":"[^"]+"' | head -1 | cut -d'"' -f4 || true)"
        if [ -n "$GLAB_TAG" ]; then
            GLAB_VER="${GLAB_TAG#v}"
            GLAB_DEB="$(mktemp "/tmp/glab_${GLAB_VER}_linux_${ARCH_AMD_ARM}-XXXXXX.deb")"
            GLAB_URL="https://gitlab.com/gitlab-org/cli/-/releases/${GLAB_TAG}/downloads/glab_${GLAB_VER}_linux_${ARCH_AMD_ARM}.deb"
            if curl -fsSL -o "$GLAB_DEB" "$GLAB_URL"; then
                chmod 644 "$GLAB_DEB"
                if sudo apt install -y "$GLAB_DEB"; then
                    log_success "glab ${GLAB_TAG} installed successfully"
                else
                    log_error "Failed to install glab"
                    FAILED_PACKAGES+=("glab")
                fi
            else
                log_error "Failed to download glab from ${GLAB_URL}"
                FAILED_PACKAGES+=("glab")
            fi
            rm -f "$GLAB_DEB"
        else
            log_error "Failed to get latest glab version"
            FAILED_PACKAGES+=("glab")
        fi
    fi
fi

# ============================================================================
# yq - YAML/XML/TOML processor
# ============================================================================
echo ""
echo "[16/17] yq - YAML/XML/TOML processor"
if command_exists yq; then
    log_success "yq is already installed"
else
    log_info "Installing yq..."
    if [ -z "$ARCH_AMD_ARM" ]; then
        log_error "Unsupported architecture for yq: $(uname -m)"
        FAILED_PACKAGES+=("yq")
    else
        YQ_TMP="$(mktemp /tmp/yq-XXXXXX)"
        if curl -fsSL -o "$YQ_TMP" "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${ARCH_AMD_ARM}" \
            && sudo install -m 0755 "$YQ_TMP" /usr/local/bin/yq; then
            log_success "yq installed successfully"
        else
            log_error "Failed to install yq"
            FAILED_PACKAGES+=("yq")
        fi
        rm -f "$YQ_TMP"
    fi
fi

# ============================================================================
# httpie - User-friendly HTTP client
# ============================================================================
echo ""
echo "[17/17] httpie - User-friendly HTTP client"
if command_exists http; then
    log_success "httpie is already installed"
else
    log_info "Installing httpie..."
    ensure_apt_updated || true
    if sudo apt install -y httpie; then
        log_success "httpie installed successfully"
    else
        log_error "Failed to install httpie"
        FAILED_PACKAGES+=("httpie")
    fi
fi

# ============================================================================
# Summary
# ============================================================================
echo ""
echo "==================================="
echo "DevOps tools installation complete!"
echo "==================================="
echo ""
echo "Installed tools:"
command_exists kubectl && echo "  - kubectl $(kubectl version --client 2>/dev/null | head -1 || echo '')"
command_exists kubectx && echo "  - kubectx $(kubectx --version 2>/dev/null || echo '')"
command_exists kubens && echo "  - kubens (included with kubectx)"
command_exists helm && echo "  - helm $(helm version --short 2>/dev/null || echo '')"
command_exists k9s && echo "  - k9s $(k9s version --short 2>/dev/null || echo '')"
command_exists stern && echo "  - stern $(stern --version 2>/dev/null || echo '')"
command_exists argocd && echo "  - argocd $(argocd version --client --short 2>/dev/null || echo '')"
command_exists flux && echo "  - flux $(flux --version 2>/dev/null || echo '')"
command_exists terraform && echo "  - terraform $(terraform version -json 2>/dev/null | grep -o '"terraform_version":"[^"]*"' | cut -d'"' -f4 || echo '')"
command_exists ansible && echo "  - ansible $(ansible --version 2>/dev/null | head -1 || echo '')"
command_exists aws && echo "  - aws $(aws --version 2>/dev/null || echo '')"
command_exists gcloud && echo "  - gcloud $(gcloud version 2>/dev/null | head -1 || echo '')"
command_exists az && echo "  - az $(az version 2>/dev/null | grep -o '"azure-cli": "[^"]*"' | cut -d'"' -f4 || echo '')"
command_exists gh && echo "  - gh $(gh --version 2>/dev/null | head -1 || echo '')"
command_exists glab && echo "  - glab $(glab --version 2>/dev/null | head -1 || echo '')"
command_exists yq && echo "  - yq $(yq --version 2>/dev/null || echo '')"
command_exists http && echo "  - httpie $(http --version 2>/dev/null || echo '')"
echo ""
echo "Next steps:"
echo "  - Configure AWS: aws configure"
echo "  - Configure GCloud: gcloud init"
echo "  - Configure Azure: az login"
echo "  - Configure GitHub: gh auth login"
echo "  - Configure GitLab: glab auth login --hostname gitlab.com"
echo "  - Configure kubectl: kubectl config view"
echo "  - Configure ArgoCD: argocd login <server>"
echo "  - Configure Flux: flux check --pre"
