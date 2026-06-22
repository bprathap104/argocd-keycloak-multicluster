#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"
# shellcheck source=ephemeral-access/versions.env
source "${ROOT_DIR}/ephemeral-access/versions.env"

patch_backend_config() {
  log "Setting default ephemeral access duration to ${EPHEMERAL_ACCESS_DEFAULT_DURATION}"
  kubectl -n "${EPHEMERAL_ACCESS_NAMESPACE}" patch configmap backend-cm --type merge -p "$(cat <<EOF
{
  "data": {
    "backend.defaultAccessDuration": "${EPHEMERAL_ACCESS_DEFAULT_DURATION}"
  }
}
EOF
)"
  kubectl -n "${EPHEMERAL_ACCESS_NAMESPACE}" rollout restart deployment/backend
  kubectl -n "${EPHEMERAL_ACCESS_NAMESPACE}" rollout status deployment/backend --timeout=300s
}

upgrade_argocd_with_ephemeral_extension() {
  require_cmd helm
  log "Upgrading Argo CD with ephemeral-access UI extension (Helm server.extensions)"
  helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
  helm repo update argo

  helm upgrade --install argocd argo/argo-cd \
    --namespace argocd \
    --values "${ROOT_DIR}/helm/argocd-values.yaml" \
    --values "${ROOT_DIR}/helm/argocd-ephemeral-values.yaml" \
    --set server.ingress.extraTls[0].hosts[0]="${ARGOCD_HOST}" \
    --set server.ingress.extraTls[0].secretName=local-dev-tls \
    --wait \
    --timeout 15m

  wait_for_pods argocd 900s app.kubernetes.io/name=argocd-server
  patch_argocd_oidc_ca
  kubectl -n argocd rollout status deployment/argocd-server --timeout=300s
}

apply_ephemeral_crds() {
  kubectl apply -f "${ROOT_DIR}/ephemeral-access/role-templates.yaml"
  kubectl apply -f "${ROOT_DIR}/ephemeral-access/access-bindings.yaml"
}

label_guestbook_apps() {
  log "Labeling guestbook applications for ephemeral-access UI"
  for app in guestbook-prod guestbook-nonprod guestbook-dr; do
    kubectl -n argocd label application "${app}" ephemeral-access/enabled=true --overwrite
  done
}

main() {
  use_prod

  patch_backend_config
  upgrade_argocd_with_ephemeral_extension
  apply_ephemeral_crds
  label_guestbook_apps

  log "Ephemeral access configured."
  log "Login as viewer@argocd.local / viewer123 (argocd-readonly group)"
  log "Open a guestbook Application in Argo CD and use Request Access"
  log "Default elevation duration: ${EPHEMERAL_ACCESS_DEFAULT_DURATION}"
}

main "$@"
