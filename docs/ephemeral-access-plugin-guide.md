# Ephemeral Access Plugin — Operator Guide

This guide covers the [argocd-ephemeral-access](https://github.com/argoproj-labs/argocd-ephemeral-access) plugin as installed on the **kind-prod** management cluster where Argo CD runs. It is aimed at platform operators who install, configure, and troubleshoot the extension.

For a shorter lab overview and test flow, see [ephemeral-access.md](./ephemeral-access.md).

---

## What gets installed

The plugin has three parts:

| Part | Where it runs | Namespace | Purpose |
|------|---------------|-----------|---------|
| **Backend** | prod cluster | `argocd-ephemeral-access` | REST API; validates requests against AccessBindings |
| **Controller** | prod cluster | `argocd-ephemeral-access` | Reconciles AccessRequests; creates/removes temporary AppProject roles |
| **UI extension** | prod cluster | `argocd` (argocd-server pod) | “Request Access” panel in the Argo CD UI |

Argo CD itself stays in the `argocd` namespace. Guestbook Applications live there too. The plugin’s **configuration CRs** (RoleTemplate, AccessBinding) live in `argocd-ephemeral-access`. **AccessRequest** objects are created in `argocd` (same namespace as the Application being elevated).

```text
kind-prod (management cluster)
├── namespace: argocd
│   ├── argocd-server          ← UI extension mounted at /tmp/extensions
│   ├── Application/guestbook-*  ← label ephemeral-access/enabled=true
│   ├── AppProject/prod|nonprod|dr  ← temporary roles added here when access is granted
│   └── AccessRequest/*          ← one per user request (created by UI/backend)
└── namespace: argocd-ephemeral-access
    ├── deployment/backend
    ├── deployment/controller
    ├── RoleTemplate/devops, sync-only
    └── AccessBinding/readonly-to-devops, readonly-to-sync
```

---

## Installation

From the repo root, with prod context selected:

```bash
export KUBECONFIG=~/.kube/kind-multicluster-config
export PATH="$HOME/.local/bin:$PATH"

# Install backend + controller (v1.1.0)
bash scripts/08-install-ephemeral-access.sh

# Configure Argo CD UI extension, RBAC, backend TTL, CRs
bash scripts/09-configure-ephemeral-access.sh
```

Or use the Makefile target:

```bash
make ephemeral
```

### Verify the install

```bash
kubectl config use-context kind-prod

# Plugin workloads
kubectl -n argocd-ephemeral-access get pods,svc

# Custom resource definitions
kubectl api-resources | grep ephemeral-access

# UI extension files inside argocd-server
kubectl -n argocd exec deploy/argocd-server -c server -- \
  find /tmp/extensions -name '*.js'

# Argo CD proxy extension enabled
kubectl -n argocd get cm argocd-cmd-params-cm \
  -o jsonpath='{.data.server\.enable\.proxy\.extension}{"\n"}'
# Expected: true
```

---

## Custom resources

The plugin defines three CRDs in API group `ephemeral-access.argoproj-labs.io/v1alpha1`:

| Kind | Short name | Namespace (this lab) | Who creates it |
|------|------------|----------------------|----------------|
| **RoleTemplate** | — | `argocd-ephemeral-access` | Operator (Git/manifest) |
| **AccessBinding** | — | `argocd-ephemeral-access` | Operator (Git/manifest) |
| **AccessRequest** | `areq`, `areqs` | `argocd` | User via Argo CD UI |

### RoleTemplate

Defines **what permissions** a temporary elevation grants. Policies use Go templates; at grant time the controller renders them into an AppProject role.

Lab templates (`ephemeral-access/role-templates.yaml`):

| Name | Grants |
|------|--------|
| `devops` | get, sync, actions, pod delete, logs on one Application |
| `sync-only` | get and sync on one Application |

**View all RoleTemplates:**

```bash
kubectl get roletemplates -n argocd-ephemeral-access
```

**View one RoleTemplate in detail:**

```bash
kubectl get roletemplate devops -n argocd-ephemeral-access -o yaml
```

**See rendered policies only:**

```bash
kubectl get roletemplate devops -n argocd-ephemeral-access \
  -o jsonpath='{range .spec.policies[*]}{.}{"\n"}{end}'
```

---

### AccessBinding

Maps **who can request** which elevation. The backend checks the user’s OIDC `groups` claim against `spec.subjects`. If a group matches, the user may request the role defined by `spec.roleTemplateRef`.

Lab bindings (`ephemeral-access/access-bindings.yaml`):

| Name | Friendly name (UI) | Subjects (Keycloak groups) | RoleTemplate |
|------|-------------------|----------------------------|--------------|
| `readonly-to-devops` | DevOps (Write) | `argocd-readonly` | `devops` |
| `readonly-to-sync` | Sync Only | `argocd-readonly` | `sync-only` |

**List all AccessBindings:**

```bash
kubectl get accessbindings -n argocd-ephemeral-access
```

**Wide output (includes template and ordinal):**

```bash
kubectl get accessbindings -n argocd-ephemeral-access -o wide
```

**Full details of one binding:**

```bash
kubectl describe accessbinding readonly-to-devops -n argocd-ephemeral-access
```

**YAML export:**

```bash
kubectl get accessbinding readonly-to-devops -n argocd-ephemeral-access -o yaml
```

**Quick summary with custom columns:**

```bash
kubectl get accessbindings -n argocd-ephemeral-access -o custom-columns=\
NAME:.metadata.name,\
FRIENDLY:.spec.friendlyName,\
ORDINAL:.spec.ordinal,\
SUBJECTS:.spec.subjects,\
TEMPLATE:.spec.roleTemplateRef.name
```

---

### AccessRequest

Created when a user clicks **Request Access** in the Argo CD UI. The controller reconciles it and adds a temporary role to the Application’s AppProject.

**List all access requests (lab: they live in `argocd`):**

```bash
kubectl get accessrequests -n argocd
# or
kubectl get areqs -n argocd
```

**Wide view:**

```bash
kubectl get accessrequests -n argocd -o wide
```

**Custom columns — subject, app, status, expiry:**

```bash
kubectl get accessrequests -n argocd -o custom-columns=\
NAME:.metadata.name,\
USER:.spec.subject.username,\
APP:.spec.application.name,\
ROLE:.spec.role.friendlyName,\
DURATION:.spec.duration,\
STATUS:.status.requestState,\
EXPIRES:.status.expiresAt
```

**Full YAML of one request:**

```bash
kubectl get accessrequest <name> -n argocd -o yaml
```

**Describe (events + status history):**

```bash
kubectl describe accessrequest <name> -n argocd
```

**Watch requests as users grant/revoke:**

```bash
kubectl get accessrequests -n argocd -w
```

#### AccessRequest status fields

| Field | Meaning |
|-------|---------|
| `status.requestState` | `initiated` → `granted` → `expired` (or revoked) |
| `status.expiresAt` | UTC timestamp when elevation ends |
| `status.roleName` | Temporary AppProject role name (e.g. `ephemeral-devops-argocd-guestbook-prod`) |
| `status.targetProject` | AppProject that received the temporary role |
| `status.history` | State transition timeline |

**Example — check if a grant is still active:**

```bash
kubectl get accessrequests -n argocd \
  -o custom-columns=NAME:.metadata.name,STATUS:.status.requestState,EXPIRES:.status.expiresAt
```

Compare `EXPIRES` to current UTC time (`date -u +%Y-%m-%dT%H:%M:%SZ`).

---

## Tracing a grant end-to-end

When `viewer@argocd.local` requests DevOps access on `guestbook-prod`:

1. **AccessRequest** appears in `argocd` namespace.
2. **Controller** creates role `ephemeral-devops-argocd-guestbook-prod` on AppProject `prod`.
3. Role binds `viewer@argocd.local` (email scope) and includes rendered RBAC policies.

**See the temporary AppProject role:**

```bash
kubectl get appproject prod -n argocd -o yaml | grep -A30 'roles:'
```

**Match AccessRequest → AppProject role:**

```bash
REQ=viewer-devops-xxxxx   # replace with actual name
kubectl get accessrequest "$REQ" -n argocd \
  -o jsonpath='AppProject role: {.status.roleName}{"\n"}Target project: {.status.targetProject}{"\n"}'
```

---

## Configuration reference

| Setting | File / location | Current lab value |
|---------|-----------------|-------------------|
| Plugin version | `ephemeral-access/versions.env` | `v1.1.0` |
| Default grant duration | `backend-cm` → `backend.defaultAccessDuration` | `2m` |
| Backend URL (Argo CD) | `argocd-cm` → `extension.config.ephemeral` | `http://backend.argocd-ephemeral-access.svc.cluster.local` |
| RBAC scopes | `argocd-rbac-cm` | `[groups, email]` |
| UI label gate | Application label | `ephemeral-access/enabled=true` |
| Who can request | AccessBinding subjects | `argocd-readonly` |

**View backend default duration:**

```bash
kubectl -n argocd-ephemeral-access get cm backend-cm \
  -o jsonpath='{.data.backend\.defaultAccessDuration}{"\n"}'
```

**Change duration** (only affects **new** requests):

```bash
# Edit ephemeral-access/versions.env, then:
bash scripts/09-configure-ephemeral-access.sh
```

---

## User workflow (for testing)

1. Log in to https://argocd.local as **viewer@argocd.local** / **viewer123** (Keycloak group `argocd-readonly`).
2. Open a guestbook Application (`guestbook-prod`, `guestbook-nonprod`, or `guestbook-dr`).
3. Use **Request Access** → choose **DevOps (Write)** or **Sync Only**.
4. Perform allowed actions in the Argo CD UI (sync, delete pod from resource tree, etc.).
5. After the TTL (2 minutes for new requests), elevation expires automatically.

**Note:** Ephemeral access elevates **Argo CD permissions only**, not `kubectl` access to workload clusters.

---

## Admin operations

### Revoke access immediately

Delete the AccessRequest; the controller should remove the AppProject role:

```bash
kubectl delete accessrequest -n argocd --all
# or delete one:
kubectl delete accessrequest viewer-devops-xxxxx -n argocd
```

### Clean up orphaned AppProject roles

If roles remain after deletion or expiry:

```bash
kubectl -n argocd get appproject prod nonprod dr -o jsonpath='{range .items[*]}{.metadata.name}{": "}{.spec.roles[*].name}{"\n"}{end}'

# Remove all roles from a project (lab projects normally have none)
kubectl -n argocd patch appproject prod --type=json -p='[{"op":"remove","path":"/spec/roles"}]'
kubectl -n argocd patch appproject nonprod --type=json -p='[{"op":"remove","path":"/spec/roles"}]'
```

### Re-apply operator CRs from Git

```bash
kubectl apply -f ephemeral-access/role-templates.yaml
kubectl apply -f ephemeral-access/access-bindings.yaml
```

### Re-install / upgrade plugin

```bash
make ephemeral
```

---

## Logs and debugging

```bash
# Backend API (authorization + request creation)
kubectl -n argocd-ephemeral-access logs deploy/backend -f

# Controller (grant / expire / AppProject role sync)
kubectl -n argocd-ephemeral-access logs deploy/controller -f

# UI extension init container (extension download)
kubectl -n argocd logs deploy/argocd-server -c extension-ephemeral-access

# Argo CD server (extension proxy calls)
kubectl -n argocd logs deploy/argocd-server -c server | grep -i extension
```

**One-liner health check:**

```bash
kubectl config use-context kind-prod
kubectl get pods -n argocd-ephemeral-access
kubectl get accessbindings,roletemplates -n argocd-ephemeral-access
kubectl get accessrequests -n argocd
kubectl -n argocd-ephemeral-access get svc backend
```

---

## Troubleshooting

| Symptom | What to check |
|---------|----------------|
| No Request Access button | UI extension mounted? App has label `ephemeral-access/enabled=true`? Logged in as readonly user, not admin? |
| Request denied | `kubectl describe accessbinding` — does user’s Keycloak group match `spec.subjects`? |
| Granted but actions fail | RBAC scopes include `email`? User logged out/in after config change? |
| UI still shows elevation after expiry | Hard-refresh browser; check `status.expiresAt`; look for orphaned AppProject roles |
| Old 30m grants after TTL change | Duration is fixed at request time; delete AccessRequest or wait for expiry |

---

## Project files

| Path | Purpose |
|------|---------|
| [ephemeral-access/versions.env](../ephemeral-access/versions.env) | Version pins, backend URL, default duration |
| [ephemeral-access/role-templates.yaml](../ephemeral-access/role-templates.yaml) | RoleTemplate CRs |
| [ephemeral-access/access-bindings.yaml](../ephemeral-access/access-bindings.yaml) | AccessBinding CRs |
| [helm/argocd-ephemeral-values.yaml](../helm/argocd-ephemeral-values.yaml) | Helm overlay for UI extension + RBAC |
| [scripts/08-install-ephemeral-access.sh](../scripts/08-install-ephemeral-access.sh) | Install backend + controller |
| [scripts/09-configure-ephemeral-access.sh](../scripts/09-configure-ephemeral-access.sh) | Configure Argo CD + apply CRs |

---

## References

- [argocd-ephemeral-access upstream README](https://github.com/argoproj-labs/argocd-ephemeral-access)
- [Lab overview](./ephemeral-access.md)
- [Keycloak / OIDC setup](./understanding-keycloak.md)
- [Argo CD AppProject roles](https://argo-cd.readthedocs.io/en/stable/user-guide/projects/#project-roles)
