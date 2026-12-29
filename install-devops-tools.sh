#!/bin/bash

set -uo pipefail

# shellcheck source=lib/component.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/component.sh"

no_options "$@"
install_items "DevOps tools" kubectl kubectx kubens helm k9s stern argocd flux terraform ansible \
    aws-cli gcloud azure-cli gh glab yq httpie
