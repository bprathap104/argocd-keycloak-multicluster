# Keycloak + Argo CD Multi-Cluster Kind Setup

Local development environment with three Kind clusters (`prod`, `nonprod`, `dr`), Argo CD and Keycloak in `prod`, and Keycloak OIDC login for the Argo CD UI/CLI.

## Architecture

- **kind-prod** — Argo CD, Keycloak, ingress-nginx (management cluster)
- **kind-nonprod** — Managed target cluster
- **kind-dr** — Managed target cluster

All clusters share the `kind-multicluster` Docker network so Argo CD can reach remote API servers via `{cluster}-control-plane:6443`.

## Prerequisites

- Docker (running, cgroup v2 — required for Kubernetes 1.35)
- kubectl, openssl, python3, curl
- kind v0.32.0+ and Helm/Argo CD CLI (installed to `~/.local/bin` by `make prereqs`)
- Kubernetes **v1.35.5** node image (`kindest/node:v1.35.5`; use `KIND_NODE_IMAGE=kindest/node:v1.34.8` for 1.34)
- sudo access for `/etc/hosts` entry (or add manually)

## Quick start

```bash
cd ~/Projects/argocd-keycloak-multicluster
export PATH="$HOME/.local/bin:$PATH"
make up
```

If `make` is not installed, run the scripts directly:

```bash
export PATH="$HOME/.local/bin:$PATH"
bash scripts/00-prereqs.sh
bash scripts/01-create-clusters.sh
bash scripts/02-install-ingress.sh
bash scripts/03-install-keycloak.sh
bash scripts/04-install-argocd.sh
bash scripts/05-configure-oidc.sh
bash scripts/06-register-clusters.sh
bash scripts/07-deploy-apps.sh
bash scripts/08-install-ephemeral-access.sh
bash scripts/09-configure-ephemeral-access.sh
```

This runs:

1. `make prereqs` — install Helm/argocd CLI, add hosts entries
2. `make clusters` — create three Kind clusters
3. `make install` — ingress → Keycloak → Argo CD → OIDC → cluster registration
4. `make apps` — deploy guestbook to all three clusters

### Ephemeral access (optional add-on)

After the base platform is up:

```bash
make ephemeral
```

See [docs/ephemeral-access.md](docs/ephemeral-access.md) for a quick lab overview, or [docs/ephemeral-access-plugin-guide.md](docs/ephemeral-access-plugin-guide.md) for the full operator guide (install, CR inspection, troubleshooting).

## URLs and credentials

| Service | URL | Credentials |
|---------|-----|-------------|
| Argo CD | https://argocd.local | SSO via Keycloak |
| Keycloak Admin | https://keycloak.local/admin | `admin` / `admin123` |

### Keycloak test users (Argo CD SSO)

| User | Password | Group | Argo CD role |
|------|----------|-------|--------------|
| admin@argocd.local | admin123 | argocd-admins | admin |
| viewer@argocd.local | viewer123 | argocd-readonly | readonly |

### Argo CD local admin (bootstrap)

After install, retrieve the bootstrap password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d && echo
```

Use Keycloak SSO for normal login. Local admin remains available until you disable it.

## Login

**Browser:** Open https://argocd.local → **Log in via Keycloak**

**CLI:**

```bash
export KUBECONFIG=~/.kube/kind-multicluster-config
argocd login argocd.local --sso --grpc-web --insecure
argocd cluster list --grpc-web
argocd app list --grpc-web
```

## Verify multi-cluster sync

After login, confirm three guestbook apps are synced:

- `guestbook-prod` → prod
- `guestbook-nonprod` → nonprod
- `guestbook-dr` → dr

```bash
kubectl --context kind-prod get applications -n argocd
kubectl --context kind-nonprod get pods -n guestbook
kubectl --context kind-dr get pods -n guestbook
```

## Makefile targets

| Target | Description |
|--------|-------------|
| `make prereqs` | Install tools and configure `/etc/hosts` |
| `make clusters` | Create Kind clusters |
| `make install` | Full platform install on prod |
| `make apps` | Apply sample Argo CD Applications |
| `make ephemeral` | Install argocd-ephemeral-access extension |
| `make up` | Full bootstrap |
| `make status` | Health summary |
| `make login` | SSO login instructions |
| `make down` | Tear down all clusters |

## Teardown

```bash
make down
```

Removes all Kind clusters, the Docker network, and kubeconfig. Keycloak realm data is ephemeral (embedded PostgreSQL).

## Known local-dev notes

1. **Self-signed TLS** — Browser will warn about certificates. CLI uses `--insecure`.
2. **CoreDNS hosts patch** — Maps `argocd.local`, `keycloak.local`, and control-plane hostnames inside prod so OIDC and multi-cluster API calls work.
3. **Port 80/443** — Only prod maps these; ensure nothing else binds them.
4. **kubectl** — Uses per-cluster contexts (`kind-prod`, `kind-nonprod`, `kind-dr`) from `~/.kube/kind-multicluster-config`. Keycloak OIDC is for Argo CD only, not Kubernetes API access.

## Project layout

```
├── kind/           # Kind cluster configs (unique CIDRs per cluster)
├── helm/           # Helm values for ingress, Keycloak, Argo CD
├── ephemeral-access/  # Ephemeral access CRs and version pins
├── docs/              # Keycloak and ephemeral-access guides
├── keycloak/       # Realm import JSON
├── argocd/         # AppProjects and sample Applications
└── scripts/        # Bootstrap and teardown scripts
```
