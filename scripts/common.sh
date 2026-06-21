#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT_DIR
export PATH="${HOME}/.local/bin:${PATH}"

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/kind-multicluster-config}"
export KIND_NETWORK="${KIND_NETWORK:-kind-multicluster}"
export KIND_EXPERIMENTAL_DOCKER_NETWORK="${KIND_NETWORK}"
export KIND_NODE_IMAGE="${KIND_NODE_IMAGE:-kindest/node:v1.35.5}"

export PROD_CONTEXT="kind-prod"
export NONPROD_CONTEXT="kind-nonprod"
export DR_CONTEXT="kind-dr"

export ARGOCD_HOST="argocd.local"
export KEYCLOAK_HOST="keycloak.local"
export KEYCLOAK_REALM="argocd"
export KEYCLOAK_CLIENT_ID="argocd"
export KEYCLOAK_CLIENT_SECRET="argocd-client-secret-dev"

log() {
  printf '[%s] %s\n' "$(date +'%H:%M:%S')" "$*"
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

use_prod() {
  kubectl config use-context "${PROD_CONTEXT}" >/dev/null
}

cleanup_stuck_helm_release() {
  local release="$1"
  local namespace="$2"

  if ! helm status "${release}" -n "${namespace}" >/dev/null 2>&1; then
    return 0
  fi

  local status
  status="$(helm status "${release}" -n "${namespace}" -o json 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("info",{}).get("status",""))' 2>/dev/null || true)"

  if [[ "${status}" == pending-* ]]; then
    log "Cleaning stuck helm release '${release}' (status: ${status})"
    helm uninstall "${release}" -n "${namespace}" 2>/dev/null \
      || kubectl delete secret -n "${namespace}" -l "owner=helm,name=${release}" --ignore-not-found
    kubectl delete namespace "${namespace}" --ignore-not-found --wait=true
  fi
}

wait_for_pods() {
  local namespace="$1"
  local timeout="${2:-300s}"
  local selector="${3:-app.kubernetes.io/component=controller}"

  kubectl wait --for=condition=Ready pod \
    -l "${selector}" \
    -n "${namespace}" \
    --timeout="${timeout}"
}

ensure_hosts_entry() {
  local entry="127.0.0.1 ${ARGOCD_HOST} ${KEYCLOAK_HOST}"
  if grep -q "${ARGOCD_HOST}" /etc/hosts 2>/dev/null; then
    log "Hosts entry already present for ${ARGOCD_HOST} and ${KEYCLOAK_HOST}"
    return 0
  fi

  log "Adding ${ARGOCD_HOST} and ${KEYCLOAK_HOST} to /etc/hosts (requires sudo)"
  echo "${entry}" | sudo tee -a /etc/hosts >/dev/null
}

generate_tls_secret() {
  local namespace="$1"
  local secret_name="$2"
  local cert_dir="${ROOT_DIR}/.secrets/tls"

  mkdir -p "${cert_dir}"

  if [[ ! -f "${cert_dir}/tls.crt" ]]; then
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
      -keyout "${cert_dir}/tls.key" \
      -out "${cert_dir}/tls.crt" \
      -subj "/CN=local-dev" \
      -addext "subjectAltName=DNS:${ARGOCD_HOST},DNS:${KEYCLOAK_HOST}" \
      >/dev/null 2>&1
  fi

  kubectl create namespace "${namespace}" --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n "${namespace}" create secret tls "${secret_name}" \
    --cert="${cert_dir}/tls.crt" \
    --key="${cert_dir}/tls.key" \
    --dry-run=client -o yaml | kubectl apply -f -
}

control_plane_ip() {
  local cluster_name="$1"
  docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "${cluster_name}-control-plane"
}

patch_coredns_hosts() {
  local hosts_file="$1"
  log "Patching CoreDNS custom hosts from ${hosts_file}"

  kubectl -n kube-system get configmap coredns -o json > /tmp/coredns-base.json

  python3 - "${hosts_file}" <<'PY'
import json
import sys

hosts_file = sys.argv[1]
entries = []
with open(hosts_file) as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        ip, hosts = line.split(None, 1)
        entries.append((ip, hosts))

lines = ["        hosts {"]
for ip, hosts in entries:
    lines.append(f"            {ip} {hosts}")
lines.append("            fallthrough")
lines.append("        }")
hosts_block = "\n".join(lines)

with open("/tmp/coredns-base.json") as f:
    data = json.load(f)

corefile = data["data"]["Corefile"]
start = corefile.find("hosts {")
end = corefile.find("fallthrough", start)
if start != -1 and end != -1:
    end = corefile.find("}", end) + 1
    corefile = corefile[:start] + hosts_block + corefile[end:]
else:
    needle = "kubernetes cluster.local in-addr.arpa ip6.arpa {"
    if needle not in corefile:
        raise SystemExit("Unexpected CoreDNS config format")
    corefile = corefile.replace(needle, hosts_block + "\n        " + needle, 1)

data["data"]["Corefile"] = corefile
with open("/tmp/coredns-patched.json", "w") as f:
    json.dump(data, f)
PY

  kubectl apply -f /tmp/coredns-patched.json
  kubectl -n kube-system rollout restart deployment/coredns
  kubectl -n kube-system rollout status deployment/coredns --timeout=120s
}

write_coredns_hosts_file() {
  local out_file="$1"
  local ingress_ip="$2"
  : > "${out_file}"
  echo "${ingress_ip} ${ARGOCD_HOST} ${KEYCLOAK_HOST}" >> "${out_file}"

  local cluster ip
  for cluster in prod nonprod dr; do
    ip="$(control_plane_ip "${cluster}")"
    echo "${ip} ${cluster}-control-plane" >> "${out_file}"
  done
}

patch_argocd_oidc_ca() {
  local cert_file="${ROOT_DIR}/.secrets/tls/tls.crt"

  if [[ ! -f "${cert_file}" ]]; then
    generate_tls_secret argocd local-dev-tls
  fi

  log "Adding local-dev TLS root CA to Argo CD OIDC config"

  python3 - "${cert_file}" <<'PY'
import sys
import subprocess

cert_file = sys.argv[1]
with open(cert_file) as f:
    ca_lines = f.read().strip().splitlines()

ca_block = "\n".join("  " + line for line in ca_lines)
oidc_config = f"""name: Keycloak
issuer: https://keycloak.local/realms/argocd
clientID: argocd
clientSecret: $oidc.keycloak.clientSecret
requestedScopes: ["openid", "profile", "email"]
rootCA: |
{ca_block}
"""

patch = {"data": {"oidc.config": oidc_config}}
subprocess.run(
    ["kubectl", "-n", "argocd", "patch", "configmap", "argocd-cm", "--type", "merge", "-p", __import__("json").dumps(patch)],
    check=True,
)
PY

  kubectl -n argocd rollout restart deployment/argocd-server
  kubectl -n argocd rollout status deployment/argocd-server --timeout=300s
}
