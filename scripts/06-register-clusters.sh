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
EOF
}

register_cluster() {
  local name="$1"
  local context="$2"
  local server="$3"

  install_manager_rbac "${context}"

  local token ca_data
  token="$(kubectl --context "${context}" create token argocd-manager -n kube-system --duration=87600h)"
  ca_data="$(kubectl --context "${context}" config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"

  if [[ -z "${token}" || -z "${ca_data}" ]]; then
    echo "Failed to obtain token or CA for cluster ${name}" >&2
    exit 1
  fi

  use_prod
  python3 - "${name}" "${server}" "${token}" "${ca_data}" <<'PY'
import json
import subprocess
import sys

name, server, token, ca_data = sys.argv[1:5]
secret = {
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {
        "name": f"cluster-{name}",
        "namespace": "argocd",
        "labels": {
            "argocd.argoproj.io/secret-type": "cluster",
            "env": name,
        },
    },
    "type": "Opaque",
    "stringData": {
        "name": name,
        "server": server,
        "config": json.dumps(
            {
                "bearerToken": token,
                "tlsClientConfig": {
                    "insecure": False,
                    "caData": ca_data,
                },
            }
        ),
    },
}
subprocess.run(
    ["kubectl", "-n", "argocd", "apply", "-f", "-"],
    input=json.dumps(secret),
    text=True,
    check=True,
)
PY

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

  log "Restarting Argo CD application controller to refresh cluster connection cache..."
  kubectl -n argocd rollout restart statefulset/argocd-application-controller
  kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

  log "Clusters registered with Argo CD"
  log "Wait ~30s, then refresh Settings -> Clusters in the UI"
  log "CLI: argocd cluster list --grpc-web --insecure"
}

main "$@"
