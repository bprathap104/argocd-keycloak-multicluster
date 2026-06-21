#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  use_prod
  kubectl apply -f "${ROOT_DIR}/argocd/projects/environments.yaml"
  kubectl apply -f "${ROOT_DIR}/argocd/apps/guestbook.yaml"
  log "Sample guestbook applications applied"
}

main "$@"
