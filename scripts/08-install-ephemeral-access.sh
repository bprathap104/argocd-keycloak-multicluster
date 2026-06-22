#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"
# shellcheck source=ephemeral-access/versions.env
source "${ROOT_DIR}/ephemeral-access/versions.env"

main() {
  use_prod

  log "Installing argocd-ephemeral-access ${EPHEMERAL_ACCESS_VERSION}..."
  kubectl apply -f "${EPHEMERAL_ACCESS_INSTALL_URL}"

  kubectl -n "${EPHEMERAL_ACCESS_NAMESPACE}" rollout status deployment/backend --timeout=300s
  kubectl -n "${EPHEMERAL_ACCESS_NAMESPACE}" rollout status deployment/controller --timeout=300s

  log "Ephemeral access controller and backend are running in ${EPHEMERAL_ACCESS_NAMESPACE}"
  log "Next: bash scripts/09-configure-ephemeral-access.sh"
}

main "$@"
