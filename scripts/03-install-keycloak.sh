#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  require_cmd helm
  use_prod

  helm repo add codecentric https://codecentric.github.io/helm-charts >/dev/null 2>&1 || true
  helm repo update codecentric

  kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f -
  generate_tls_secret keycloak local-dev-tls

  kubectl -n keycloak create configmap keycloak-realm-import \
    --from-file=argocd-realm.json="${ROOT_DIR}/keycloak/realm-argocd.json" \
    --dry-run=client -o yaml | kubectl apply -f -

  helm uninstall keycloak -n keycloak 2>/dev/null || true

  helm upgrade --install keycloak codecentric/keycloak \
    --namespace keycloak \
    --values "${ROOT_DIR}/helm/keycloak-values.yaml" \
    --wait \
    --timeout 15m

  wait_for_pods keycloak 900s

  log "Keycloak admin console: https://${KEYCLOAK_HOST}/admin (admin / admin123)"
  log "Run scripts/05-configure-oidc.sh after realm import to finalize OIDC"
}

main "$@"
