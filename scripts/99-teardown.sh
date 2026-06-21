#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  for cluster in prod nonprod dr; do
    if kind get clusters 2>/dev/null | grep -qx "${cluster}"; then
      log "Deleting kind cluster ${cluster}..."
      kind delete cluster --name "${cluster}"
    fi
  done

  if docker network inspect "${KIND_NETWORK}" >/dev/null 2>&1; then
    log "Removing docker network ${KIND_NETWORK}"
    docker network rm "${KIND_NETWORK}" || true
  fi

  if [[ -f "${KUBECONFIG}" ]]; then
    log "Removing kubeconfig ${KUBECONFIG}"
    rm -f "${KUBECONFIG}"
  fi

  log "Teardown complete"
}

main "$@"
