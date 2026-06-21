#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

create_cluster() {
  local name="$1"
  local config="${ROOT_DIR}/kind/${name}.yaml"

  if kind get clusters 2>/dev/null | grep -qx "${name}"; then
    log "Kind cluster '${name}' already exists, skipping"
    return 0
  fi

  log "Creating kind cluster '${name}' (${KIND_NODE_IMAGE})..."
  kind create cluster \
    --name "${name}" \
    --config "${config}" \
    --kubeconfig "${KUBECONFIG}" \
    --wait 120s
}

main() {
  require_cmd kind
  require_cmd docker

  mkdir -p "$(dirname "${KUBECONFIG}")"

  if ! docker network inspect "${KIND_NETWORK}" >/dev/null 2>&1; then
    log "Creating docker network ${KIND_NETWORK}"
    docker network create "${KIND_NETWORK}"
  else
    log "Docker network ${KIND_NETWORK} already exists"
  fi

  export KIND_EXPERIMENTAL_DOCKER_NETWORK="${KIND_NETWORK}"

  create_cluster prod
  create_cluster nonprod
  create_cluster dr

  kubectl config get-contexts

  for ctx in "${PROD_CONTEXT}" "${NONPROD_CONTEXT}" "${DR_CONTEXT}"; do
    if ! kubectl config get-contexts -o name | grep -qx "${ctx}"; then
      echo "Expected context ${ctx} not found in ${KUBECONFIG}" >&2
      exit 1
    fi
  done

  kubectl config use-context "${PROD_CONTEXT}" >/dev/null
  log "All clusters ready. KUBECONFIG=${KUBECONFIG}"
}

main "$@"
