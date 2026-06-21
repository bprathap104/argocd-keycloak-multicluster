#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

install_manager_rbac() {
  local context="$1"

  kubectl --context "${context}" apply -f - <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: argocd-manager
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: argocd-manager
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: ServiceAccount
    name: argocd-manager
    namespace: kube-system
---
apiVersion: v1
kind: Secret
metadata:
  name: argocd-manager-token
  namespace: kube-system
  annotations:
    kubernetes.io/service-account.name: argocd-manager
type: kubernetes.io/service-account-token
EOF
}

register_cluster() {
  local name="$1"
  local context="$2"
  local server="$3"

  install_manager_rbac "${context}"

  local token ca_data
  token="$(kubectl --context "${context}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.token}' | base64 -d)"
  ca_data="$(kubectl --context "${context}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.ca\.crt}')"

  use_prod
  kubectl -n argocd apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: cluster-${name}
  labels:
    argocd.argoproj.io/secret-type: cluster
    env: ${name}
type: Opaque
stringData:
  name: ${name}
  server: ${server}
  config: |
    {
      "bearerToken": "${token}",
      "tlsClientConfig": {
        "insecure": false,
        "caData": "${ca_data}"
      }
    }
EOF

  log "Registered cluster '${name}' -> ${server}"
}

main() {
  use_prod

  local ingress_ip hosts_file
  ingress_ip="$(kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.spec.clusterIP}')"
  hosts_file="${ROOT_DIR}/.secrets/coredns-hosts"
  mkdir -p "${ROOT_DIR}/.secrets"
  write_coredns_hosts_file "${hosts_file}" "${ingress_ip}"
  patch_coredns_hosts "${hosts_file}"

  register_cluster prod "${PROD_CONTEXT}" "https://prod-control-plane:6443"
  register_cluster nonprod "${NONPROD_CONTEXT}" "https://nonprod-control-plane:6443"
  register_cluster dr "${DR_CONTEXT}" "https://dr-control-plane:6443"

  log "Clusters registered with Argo CD"
  log "Verify after SSO login: argocd cluster list --grpc-web"
}

main "$@"
