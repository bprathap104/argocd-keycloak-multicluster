#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/common.sh
source "${ROOT_DIR}/scripts/common.sh"

ensure_local_bin() {
  mkdir -p "${HOME}/.local/bin"
  if [[ ":${PATH}:" != *":${HOME}/.local/bin:"* ]]; then
    export PATH="${HOME}/.local/bin:${PATH}"
  fi
}

install_helm() {
  if command -v helm >/dev/null 2>&1; then
    log "Helm already installed: $(helm version --short)"
    return 0
  fi

  ensure_local_bin
  local version="v3.21.1"
  local tmpdir
  tmpdir="$(mktemp -d)"

  log "Installing Helm ${version} to ~/.local/bin..."
  curl -fsSL "https://get.helm.sh/helm-${version}-linux-amd64.tar.gz" -o "${tmpdir}/helm.tgz"
  tar -xzf "${tmpdir}/helm.tgz" -C "${tmpdir}"
  install -m 0755 "${tmpdir}/linux-amd64/helm" "${HOME}/.local/bin/helm"
  rm -rf "${tmpdir}"
  log "Helm installed at ${HOME}/.local/bin/helm"
}

install_argocd_cli() {
  if command -v argocd >/dev/null 2>&1; then
    log "Argo CD CLI already installed"
    return 0
  fi

  ensure_local_bin
  log "Installing Argo CD CLI to ~/.local/bin..."
  curl -fsSL -o "${HOME}/.local/bin/argocd" \
    https://github.com/argoproj/argo-cd/releases/latest/download/argocd-linux-amd64
  chmod +x "${HOME}/.local/bin/argocd"
  log "Argo CD CLI installed at ${HOME}/.local/bin/argocd"
}

install_kind() {
  ensure_local_bin
  local version="v0.32.0"
  local target="${HOME}/.local/bin/kind"

  if command -v kind >/dev/null 2>&1; then
    local current
    current="$(kind version 2>/dev/null | awk '/kind/ {print $2}')"
    if [[ "${current}" == "${version}" ]]; then
      log "Kind already at ${version}"
      return 0
    fi
    log "Upgrading kind ${current:-unknown} -> ${version}"
  else
    log "Installing kind ${version} to ~/.local/bin..."
  fi

  curl -fsSL -o "${target}" "https://kind.sigs.k8s.io/dl/${version}/kind-linux-amd64"
  chmod +x "${target}"
  log "Kind $(kind version) — node image: ${KIND_NODE_IMAGE}"
}

main() {
  require_cmd docker
  require_cmd kubectl
  require_cmd openssl
  require_cmd python3

  if ! docker info >/dev/null 2>&1; then
    echo "Docker is not running. Start Docker Desktop and retry." >&2
    exit 1
  fi

  install_kind
  install_helm
  install_argocd_cli

  if ! grep -q "${ARGOCD_HOST}" /etc/hosts 2>/dev/null; then
    if echo "127.0.0.1 ${ARGOCD_HOST} ${KEYCLOAK_HOST}" | sudo tee -a /etc/hosts >/dev/null 2>&1; then
      log "Added ${ARGOCD_HOST} and ${KEYCLOAK_HOST} to /etc/hosts"
    else
      log "Could not update /etc/hosts automatically. Add this line manually:"
      echo "127.0.0.1 ${ARGOCD_HOST} ${KEYCLOAK_HOST}"
    fi
  else
    log "Hosts entry already present for ${ARGOCD_HOST} and ${KEYCLOAK_HOST}"
  fi

  log "Prerequisites ready (ensure ~/.local/bin is on your PATH)"
}

main "$@"
