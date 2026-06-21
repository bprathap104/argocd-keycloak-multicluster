#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

main() {
  use_prod

  cleanup_stuck_helm_release keycloak keycloak
  helm uninstall keycloak -n keycloak 2>/dev/null || true

  kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f -
  generate_tls_secret keycloak local-dev-tls

  kubectl -n keycloak delete statefulset,deployment,svc,ingress --all --ignore-not-found

  kubectl -n keycloak create configmap keycloak-realm-import \
    --from-file=argocd-realm.json="${ROOT_DIR}/keycloak/realm-argocd.json" \
    --dry-run=client -o yaml | kubectl apply -f -

  kubectl apply -f "${ROOT_DIR}/keycloak/keycloak.yaml"

  kubectl -n keycloak rollout status deployment/keycloak --timeout=600s
  wait_for_pods keycloak 600s

  log "Keycloak admin console: https://${KEYCLOAK_HOST}/admin (admin / admin123)"
  log "Run scripts/05-configure-oidc.sh after realm import to finalize OIDC"
}

main "$@"
