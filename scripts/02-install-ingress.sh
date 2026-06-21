#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  require_cmd helm
  use_prod

  helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx >/dev/null 2>&1 || true
  helm repo update ingress-nginx

  kubectl create namespace ingress-nginx --dry-run=client -o yaml | kubectl apply -f -

  helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
    --namespace ingress-nginx \
    --values "${ROOT_DIR}/helm/ingress-nginx-values.yaml" \
    --wait \
    --timeout 10m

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
