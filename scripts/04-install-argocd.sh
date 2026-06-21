#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  require_cmd helm
  use_prod

  helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
  helm repo update argo

  kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
  generate_tls_secret argocd local-dev-tls

  helm upgrade --install argocd argo/argo-cd \
    --namespace argocd \
    --values "${ROOT_DIR}/helm/argocd-values.yaml" \
    --set server.ingress.extraTls[0].hosts[0]="${ARGOCD_HOST}" \
    --set server.ingress.extraTls[0].secretName=local-dev-tls \
    --wait \
    --timeout 15m

  wait_for_pods argocd 900s

  patch_argocd_oidc_ca

  local admin_password
  admin_password="$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' 2>/dev/null | base64 -d || true)"
  if [[ -n "${admin_password}" ]]; then
    log "Argo CD bootstrap admin password: ${admin_password}"
    log "Use Keycloak SSO after OIDC configuration; local admin remains available until disabled"
  fi

  log "Argo CD UI: https://${ARGOCD_HOST}"
}

main "$@"
