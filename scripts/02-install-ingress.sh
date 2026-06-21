#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

INGRESS_KIND_MANIFEST="${INGRESS_KIND_MANIFEST:-https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.12.0/deploy/static/provider/kind/deploy.yaml}"

main() {
  use_prod

  cleanup_stuck_helm_release ingress-nginx ingress-nginx
  helm uninstall ingress-nginx -n ingress-nginx 2>/dev/null || true

  log "Installing ingress-nginx via official Kind manifest..."
  kubectl apply -f "${INGRESS_KIND_MANIFEST}"

  wait_for_pods ingress-nginx 600s

  local ingress_ip hosts_file
  ingress_ip="$(kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.spec.clusterIP}')"
  hosts_file="${ROOT_DIR}/.secrets/coredns-hosts"
  mkdir -p "${ROOT_DIR}/.secrets"
  write_coredns_hosts_file "${hosts_file}" "${ingress_ip}"
  patch_coredns_hosts "${hosts_file}"

  generate_tls_secret ingress-nginx local-dev-tls

  log "Ingress controller ready on https://${ARGOCD_HOST} and https://${KEYCLOAK_HOST}"
}

main "$@"
