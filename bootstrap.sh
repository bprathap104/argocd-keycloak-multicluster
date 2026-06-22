#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="${HOME}/.local/bin:${PATH}"

bash "${ROOT_DIR}/scripts/00-prereqs.sh"
bash "${ROOT_DIR}/scripts/01-create-clusters.sh"
bash "${ROOT_DIR}/scripts/02-install-ingress.sh"
bash "${ROOT_DIR}/scripts/03-install-keycloak.sh"
bash "${ROOT_DIR}/scripts/04-install-argocd.sh"
bash "${ROOT_DIR}/scripts/05-configure-oidc.sh"
bash "${ROOT_DIR}/scripts/06-register-clusters.sh"
bash "${ROOT_DIR}/scripts/07-deploy-apps.sh"
bash "${ROOT_DIR}/scripts/08-install-ephemeral-access.sh"
bash "${ROOT_DIR}/scripts/09-configure-ephemeral-access.sh"

echo
echo "Bootstrap complete."
echo "Argo CD:  https://argocd.local"
echo "Keycloak: https://keycloak.local/admin"
echo "Login via Keycloak: admin@argocd.local / admin123"
echo "Ephemeral access: viewer@argocd.local / viewer123 -> open guestbook app -> Request Access"
