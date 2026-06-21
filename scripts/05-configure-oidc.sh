#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

get_admin_token() {
  curl -sk -X POST "https://${KEYCLOAK_HOST}/realms/master/protocol/openid-connect/token" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    -d "username=admin" \
    -d "password=admin123" \
    -d "grant_type=password" \
    -d "client_id=admin-cli" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])'
}

import_realm() {
  local token="$1"

  if curl -sk -o /dev/null -w "%{http_code}" \
    -H "Authorization: Bearer ${token}" \
    "https://${KEYCLOAK_HOST}/admin/realms/${KEYCLOAK_REALM}" | grep -q '^200$'; then
    log "Realm ${KEYCLOAK_REALM} already exists, skipping import"
    return 0
  fi

  log "Importing Keycloak realm ${KEYCLOAK_REALM}..."
  curl -sk -X POST "https://${KEYCLOAK_HOST}/admin/realms" \
    -H "Authorization: Bearer ${token}" \
    -H "Content-Type: application/json" \
    --data-binary @"${ROOT_DIR}/keycloak/realm-argocd.json"
}

patch_argocd_oidc_secret() {
  use_prod
  kubectl -n argocd patch secret argocd-secret \
    --type merge \
    -p "{\"stringData\":{\"oidc.keycloak.clientSecret\":\"${KEYCLOAK_CLIENT_SECRET}\"}}"

  kubectl -n argocd rollout restart deployment/argocd-server
  kubectl -n argocd rollout status deployment/argocd-server --timeout=300s
}

main() {
  require_cmd curl
  use_prod

  log "Waiting for Keycloak to become reachable..."
  for _ in $(seq 1 60); do
    if curl -sk "https://${KEYCLOAK_HOST}/realms/master" >/dev/null 2>&1; then
      break
    fi
    sleep 5
  done

  local token
  token="$(get_admin_token)"
  import_realm "${token}"
  patch_argocd_oidc_secret

  log "OIDC configured. Test users:"
  log "  admin@argocd.local / admin123  (argocd-admins)"
  log "  viewer@argocd.local / viewer123 (argocd-readonly)"
  log "Login: https://${ARGOCD_HOST} -> Login via Keycloak"
}

main "$@"
