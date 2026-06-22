# Ephemeral Access (argocd-ephemeral-access)

This lab integrates [argoproj-labs/argocd-ephemeral-access](https://github.com/argoproj-labs/argocd-ephemeral-access) so users can request **temporary elevated permissions** on Argo CD Applications — similar to `sudo` for GitOps.

**Operator guide:** For installation on the prod cluster, inspecting AccessBindings/AccessRequests, admin commands, and troubleshooting, see [ephemeral-access-plugin-guide.md](./ephemeral-access-plugin-guide.md).

## Prerequisites

- Base platform installed (`make install` + `make apps`)
- Argo CD **v2.13+** (included in current Helm install)
- Keycloak OIDC with **groups** claim (configured by `scripts/05-configure-oidc.sh`)
- Applications must use a non-`default` AppProject (guestbook apps use `prod` / `nonprod` / `dr`)

## Install

```bash
export PATH="$HOME/.local/bin:$PATH"
make ephemeral
```

Or step by step:

```bash
bash scripts/08-install-ephemeral-access.sh   # controller + backend (v1.1.0)
bash scripts/09-configure-ephemeral-access.sh # Argo CD UI extension + RBAC + CRs
```

## How it works

```mermaid
sequenceDiagram
    participant User
    participant ArgoUI as ArgoCD_UI
    participant Backend as Ephemeral_Backend
    participant Controller as Ephemeral_Controller
    participant KC as Keycloak

    User->>ArgoUI: Login via Keycloak (viewer / readonly)
    User->>ArgoUI: Open guestbook app -> Request Access
    ArgoUI->>Backend: Create AccessRequest
    Backend->>Backend: Match groups claim to AccessBinding
    Controller->>Controller: Reconcile AccessRequest
    Controller->>ArgoUI: Grant temporary AppProject role
    User->>ArgoUI: Sync / operate app (elevated)
    Note over Controller: After TTL expires, role removed
```

| Component | Namespace | Purpose |
|-----------|-----------|---------|
| backend | argocd-ephemeral-access | REST API for UI |
| controller | argocd-ephemeral-access | Reconciles AccessRequest CRs |
| UI extension | argocd (argocd-server) | Request Access button |

## Lab configuration

| Setting | Value |
|---------|-------|
| Release | v1.1.0 (`ephemeral-access/versions.env`) |
| Default duration | 2 minutes |
| Elevated roles | `devops` (sync/operate), `sync-only` |
| Who can request | Keycloak group `argocd-readonly` |
| UI label gate | `ephemeral-access/enabled=true` on Application |

### Test flow

1. Log in as **viewer@argocd.local** / **viewer123** (readonly)
2. Open **guestbook-prod** (or nonprod/dr)
3. Click **Request Access** in the ephemeral-access UI panel
4. Select role (e.g. DevOps Write) and duration
5. Sync the application while access is active
6. After 2 minutes, elevation expires automatically

**Admin user** (`admin@argocd.local`) already has full access and does not need ephemeral elevation.

## Files

| Path | Purpose |
|------|---------|
| [ephemeral-access/versions.env](../ephemeral-access/versions.env) | Version pins and backend URL |
| [ephemeral-access/role-templates.yaml](../ephemeral-access/role-templates.yaml) | RBAC templates for elevation |
| [ephemeral-access/access-bindings.yaml](../ephemeral-access/access-bindings.yaml) | Maps Keycloak groups to roles |
| [scripts/08-install-ephemeral-access.sh](../scripts/08-install-ephemeral-access.sh) | Install controller/backend |
| [scripts/09-configure-ephemeral-access.sh](../scripts/09-configure-ephemeral-access.sh) | Configure Argo CD + apply CRs |
| [helm/argocd-ephemeral-values.yaml](../helm/argocd-ephemeral-values.yaml) | Helm overlay: UI extension, proxy config, RBAC |

## Customization

**Change TTL:** edit `EPHEMERAL_ACCESS_DEFAULT_DURATION` in `ephemeral-access/versions.env` (e.g. `2m`, `1h`), then run `bash scripts/09-configure-ephemeral-access.sh` or patch the backend configmap. **Only new access requests** use the updated default; grants already issued keep their original duration until they expire.

To revoke access immediately:

```bash
kubectl delete accessrequest -n argocd --all
# If AppProject roles remain after deletion, remove them:
kubectl -n argocd patch appproject prod --type=json -p='[{"op":"remove","path":"/spec/roles"}]'
kubectl -n argocd patch appproject nonprod --type=json -p='[{"op":"remove","path":"/spec/roles"}]'
```

**Allow another Keycloak group:**

```yaml
# ephemeral-access/access-bindings.yaml
spec:
  subjects:
    - argocd-readonly
    - my-custom-group
```

**Restrict UI to prod only:** remove the label from nonprod/dr apps in `argocd/apps/guestbook.yaml`.

## Troubleshooting

| Issue | Fix |
|-------|-----|
| No Request Access button | Log in as **viewer@argocd.local** (readonly), not admin. Hard-refresh the browser (Ctrl+Shift+R). App needs label `ephemeral-access/enabled=true` and a non-default AppProject |
| Elevated access granted but actions denied | Log out and back in after config changes. RBAC must include `scopes: "[groups, email]"` so AppProject roles can match your email. Re-request access after RoleTemplate updates |
| Cannot delete pod via kubectl | Ephemeral access only elevates **Argo CD UI/CLI** permissions, not cluster kubectl RBAC. Delete pods from the Application resource tree in the Argo CD UI |
| Authorization denied | User's Keycloak groups must match `AccessBinding.spec.subjects` |
| Extension not loading | Verify server mounts extensions: `kubectl -n argocd exec deploy/argocd-server -c server -- find /tmp/extensions -name '*.js'` |
| Backend unreachable | Verify `kubectl -n argocd-ephemeral-access get svc backend` |

Re-apply configuration after changes:

```bash
make ephemeral
# or
bash scripts/09-configure-ephemeral-access.sh
```

```bash
kubectl -n argocd-ephemeral-access get pods
kubectl -n argocd logs deploy/argocd-server -c extension-ephemeral-access
kubectl -n argocd-ephemeral-access logs deploy/backend
kubectl get accessbindings,roletemplates,accessrequests -n argocd-ephemeral-access
```

## References

- [argocd-ephemeral-access README](https://github.com/argoproj-labs/argocd-ephemeral-access)
- [Understanding Keycloak](./understanding-keycloak.md)
