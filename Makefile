SHELL := /bin/bash
ROOT_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
export KUBECONFIG ?= $(HOME)/.kube/kind-multicluster-config
export ROOT_DIR

.PHONY: prereqs clusters install apps ephemeral status login down up help

help:
	@echo "Targets:"
	@echo "  make prereqs    - Install helm/argocd CLI and /etc/hosts entries"
	@echo "  make clusters   - Create prod, nonprod, and dr kind clusters"
	@echo "  make install    - Install ingress, keycloak, argocd, oidc, register clusters"
	@echo "  make apps       - Deploy sample guestbook applications"
	@echo "  make ephemeral  - Install and configure argocd-ephemeral-access"
	@echo "  make up         - Full bootstrap (prereqs + clusters + install + apps)"
	@echo "  make status     - Show cluster and platform health"
	@echo "  make login      - Argo CD SSO login hint"
	@echo "  make down       - Delete all clusters and cleanup"

prereqs:
	@bash scripts/00-prereqs.sh

clusters:
	@bash scripts/01-create-clusters.sh

install: clusters
	@bash scripts/02-install-ingress.sh
	@bash scripts/03-install-keycloak.sh
	@bash scripts/04-install-argocd.sh
	@bash scripts/05-configure-oidc.sh
	@bash scripts/06-register-clusters.sh

apps:
	@bash scripts/07-deploy-apps.sh

ephemeral:
	@bash scripts/08-install-ephemeral-access.sh
	@bash scripts/09-configure-ephemeral-access.sh

up: prereqs install apps
	@$(MAKE) status

status:
	@echo "=== Kind clusters ==="
	@kind get clusters || true
	@echo
	@echo "=== Kube contexts ==="
	@kubectl config get-contexts || true
	@echo
	@echo "=== Prod platform pods ==="
	@kubectl --context kind-prod get pods -A 2>/dev/null | egrep 'ingress-nginx|keycloak|argocd|ephemeral' || true
	@echo
	@echo "=== URLs ==="
	@echo "Argo CD:  https://argocd.local"
	@echo "Keycloak: https://keycloak.local/admin"

login:
	@echo "Open https://argocd.local and choose 'Login via Keycloak'"
	@echo "Or run: argocd login argocd.local --sso --grpc-web --insecure"

down:
	@bash scripts/99-teardown.sh
