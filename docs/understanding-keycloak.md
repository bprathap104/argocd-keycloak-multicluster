# Understanding Keycloak (for this project)

This guide explains Keycloak in plain terms, mapped to **your local setup** (`keycloak.local` → Argo CD SSO), and sets the foundation for **ephemeral / just-in-time access** to Argo CD later.

---

## What Keycloak is

Keycloak is an **identity and access management (IAM)** server. It:

- Stores **users** and **groups**
- Authenticates people (username/password, SSO, MFA, etc.)
- Issues **tokens** that other apps trust (via **OpenID Connect** / OAuth 2.0)
- Acts as a **broker** between your apps and corporate identity providers (Google, Okta, Azure AD, LDAP, …)

In this project, Keycloak is **not** logging users into Kubernetes (`kubectl`). It only handles **Argo CD UI/CLI login**.

```
You  →  Argo CD  →  "I don't know this user, ask Keycloak"  →  Keycloak  →  tokens  →  Argo CD session
```

---

## Mental model: five objects you care about

| Concept | What it is | In this project |
|--------|------------|-----------------|
| **Realm** | An isolated tenant (users, clients, settings). Like a separate "organization." | `argocd` realm |
| **Client** | An application that uses Keycloak for login. Each app gets its own client config. | Client ID: `argocd` |
| **User** | A person who can log in. | `admin@argocd.local`, `viewer@argocd.local` |
| **Group** | A bucket of users; often mapped to app permissions. | `argocd-admins`, `argocd-readonly` |
| **Protocol mapper** | Puts extra data **into the token** (e.g. group names). | `groups` claim mapper |

Keycloak also has **Roles** (realm roles, client roles). Groups are usually easier for Argo CD because you map **group names → Argo CD RBAC roles**.

---

## OpenID Connect (OIDC) in 60 seconds

OIDC is "OAuth 2.0 + a standard way to say who the user is."

Important URLs (replace host/realm):

| URL | Purpose |
|-----|---------|
| `https://keycloak.local/realms/argocd` | Realm issuer (base identity) |
| `.../realms/argocd/.well-known/openid-configuration` | Machine-readable OIDC metadata |
| `.../realms/argocd/protocol/openid-connect/auth` | Browser login redirect |
| `.../realms/argocd/protocol/openid-connect/token` | Exchange code for tokens |
| `.../realms/argocd/protocol/openid-connect/certs` | Public keys to verify tokens |

**Tokens you will hear about:**

- **ID token** — JWT saying *who* logged in (name, email, groups, …)
- **Access token** — JWT used to call APIs (often includes scopes/roles)
- **Refresh token** — Used to get new tokens without logging in again (if enabled)

Argo CD cares about the **ID token** (and sometimes access token) to build a session and apply RBAC.

---

## Login flow (your setup)

```mermaid
sequenceDiagram
    participant User
    participant ArgoCD as ArgoCD
    participant KC as Keycloak

    User->>ArgoCD: Open https://argocd.local
    User->>ArgoCD: Click "Log in via Keycloak"
    ArgoCD->>KC: Redirect to /auth (client_id=argocd, redirect_uri=...)
    User->>KC: Enter username/password
    KC->>ArgoCD: Redirect to /auth/callback?code=...
    ArgoCD->>KC: POST /token (code + client_secret)
    KC->>ArgoCD: id_token, access_token
    ArgoCD->>ArgoCD: Verify token, read groups claim
    ArgoCD->>User: Logged in with admin or readonly role
```

**Why the redirect URI must match exactly**

In [`keycloak/realm-argocd.json`](../keycloak/realm-argocd.json):

```json
"redirectUris": ["https://argocd.local/auth/callback"]
```

Keycloak only sends the auth code back to URLs on this allow-list. A typo or `http` vs `https` breaks login.

**Why the client has a secret**

The `argocd` client is **confidential** (`publicClient: false`). Argo CD proves it is the real app by sending `client_secret` when exchanging the code for tokens. That secret lives in:

- Keycloak: client `argocd` → Credentials
- Argo CD: `argocd-secret` → `oidc.keycloak.clientSecret`

---

## How Keycloak connects to Argo CD RBAC

Argo CD config ([`helm/argocd-values.yaml`](../helm/argocd-values.yaml)):

```yaml
oidc.config: |
  issuer: https://keycloak.local/realms/argocd
  clientID: argocd
  requestedScopes: ["openid", "profile", "email", "groups"]

rbac:
  policy.csv: |
    g, argocd-admins, role:admin
    g, argocd-readonly, role:readonly
  scopes: "[groups]"
```

**Translation:**

1. User logs in via Keycloak.
2. **Groups mapper** puts group names in the token under claim `groups`:
   - `admin@argocd.local` → `["argocd-admins"]`
   - `viewer@argocd.local` → `["argocd-readonly"]`
3. Argo CD reads `scopes: "[groups]"` — use the **groups** claim for RBAC.
4. `policy.csv` lines mean: *if token contains group `argocd-admins`, grant Argo CD `role:admin`*.

Built-in Argo CD roles:

| Argo CD role | Typical use |
|--------------|-------------|
| `role:admin` | Full access |
| `role:readonly` | View only |

You can define custom roles and finer policies later (per AppProject, per cluster, etc.).

---

## Files in this repo (Keycloak-related)

| File | Role |
|------|------|
| [`keycloak/realm-argocd.json`](../keycloak/realm-argocd.json) | Realm definition: users, groups, client, mappers |
| [`keycloak/keycloak.yaml`](../keycloak/keycloak.yaml) | Deployment, Service, Ingress on `keycloak.local` |
| [`scripts/03-install-keycloak.sh`](../scripts/03-install-keycloak.sh) | Deploy Keycloak, import realm |
| [`scripts/05-configure-oidc.sh`](../scripts/05-configure-oidc.sh) | Import realm (if needed), patch Argo CD secret + **root CA** for self-signed TLS |

**Admin console:** https://keycloak.local/admin (`admin` / `admin123`)

Useful console areas:

- **Realm `argocd` → Clients → argocd** — redirect URIs, secret, mappers
- **Users** — create/disable users, assign groups
- **Groups** — membership drives Argo CD permissions today
- **Realm settings → Sessions** — session timeouts (relevant for ephemeral access)

---

## Keycloak concepts you'll use for ephemeral access

"Ephemeral access" usually means: **grant elevated or sensitive access for a limited time**, then **automatically revoke** it—often after approval.

Keycloak is the **identity layer**; Argo CD is the **authorization layer** (what you can do in GitOps). For ephemeral patterns you combine both.

### 1. Session and token lifetime

Control how long login stays valid:

- **Realm settings → Tokens** — access token lifespan, SSO session idle/max
- **Realm settings → Sessions** — revoke sessions globally or per user

Shorter sessions = more "ephemeral" feel, but users re-authenticate more often.

### 2. Groups as permission switches

Today, group membership is **semi-static** (user is in `argocd-admins` until someone removes them).

For ephemeral admin:

- Create a group e.g. `argocd-elevated-admins`
- Add user to group **when access is approved**
- Remove user (or use automation) **when window expires**
- Map in Argo CD: `g, argocd-elevated-admins, role:admin`

Keycloak **Admin REST API** or tools like Keycloak Operator / Terraform can add/remove group membership on a schedule.

### 3. Just-in-time (JIT) via external workflow

Common production pattern:

```
Engineer requests access (Jira / Slack / ServiceNow)
    → approver accepts
    → automation adds user to Keycloak group (or assigns client role)
    → engineer logs into Argo CD (gets admin via groups claim)
    → after TTL, automation removes group
```

Keycloak doesn't replace your ticketing system—it **enforces identity**; your workflow tool **grants/revokes** group membership.

### 4. Identity brokering (future)

Instead of local users (`admin@argocd.local`), connect Keycloak to your company IdP:

- **Identity providers** in Keycloak (OIDC/SAML/LDAP)
- Users log in with corporate credentials
- Keycloak still issues tokens to Argo CD with groups/roles you control

This is the usual path before ephemeral access in real orgs.

### 5. Advanced options (when you outgrow groups)

| Feature | Use for ephemeral access |
|---------|--------------------------|
| **Client roles** | Fine-grained roles per app (`argocd` client roles vs realm-wide) |
| **Authorization Services** | Policy-based access (resource, scope, time, user attributes) — heavier setup |
| **User attributes** | e.g. `access_expires_at=2026-06-21T18:00:00Z` + custom mapper into token |
| **Required actions** | Force re-login or MFA before sensitive access |
| **Events / Admin events** | Audit who logged in and when |

For most Argo CD ephemeral-access designs, **time-bound group membership + Argo CD RBAC** is enough to start.

---

## Target architecture (where you're heading)

```mermaid
flowchart LR
    subgraph today [Today]
        User1[User] --> KC1[Keycloak realm argocd]
        KC1 --> Argo1[Argo CD]
        Groups1[Static groups] --> KC1
    end

    subgraph future [Ephemeral access later]
        User2[Engineer] --> IdP[Corp IdP optional]
        IdP --> KC2[Keycloak]
        Workflow[Approval workflow] -->|"add/remove group TTL"| KC2
        KC2 --> Argo2[Argo CD]
        Argo2 --> Clusters[prod / nonprod / dr]
    end
```

**What stays the same:** Argo CD still trusts Keycloak's issuer URL and reads `groups` from tokens.

**What you add later:**

1. Corporate IdP (optional) federated into Keycloak
2. Approval + automation to toggle group membership
3. Shorter token/session TTL for elevated groups
4. Stricter Argo CD RBAC (AppProjects per env, deny-by-default)
5. Audit: Keycloak events + Argo CD audit logs

---

## Practical exercises (learn by doing)

### 1. See the OIDC metadata

```bash
curl -sk https://keycloak.local/realms/argocd/.well-known/openid-configuration | jq .
```

Find `authorization_endpoint`, `token_endpoint`, `jwks_uri`.

### 2. Create a user and test RBAC

In Keycloak Admin → Realm `argocd` → Users → Add user → join `argocd-readonly` → log into Argo CD. Confirm read-only UI.

### 3. Inspect what's in a token (dev)

Use https://jwt.io after capturing a token (browser dev tools during login, or Keycloak token endpoint in dev only). Confirm `"groups": ["argocd-admins"]`.

### 4. Break/fix exercises (build intuition)

- Change redirect URI in Keycloak → login fails (mismatch)
- Remove groups mapper → user logs in but has no Argo CD permissions
- Wrong `clientSecret` in Argo CD → token exchange fails

---

## Glossary

| Term | Meaning |
|------|---------|
| **Issuer** | Canonical URL of a realm; must match in Argo CD `oidc.config` |
| **Confidential client** | App that can keep a client secret (server-side apps like Argo CD) |
| **Public client** | SPAs/mobile; no secret; not used for Argo CD server SSO |
| **Standard flow** | Authorization code flow (browser login)—what Argo CD uses |
| **Direct access grants** | Username/password directly to token endpoint—useful for testing, avoid in prod |
| **Mapper** | Transforms token contents (groups, roles, custom attributes) |
| **Broker** | Keycloak delegates login to external IdP, still issues its own tokens |

---

## Summary

| Question | Answer for this project |
|----------|-------------------------|
| What does Keycloak do here? | Authenticates users and tells Argo CD who they are |
| What does Argo CD do? | Authorizes what they can do (admin vs readonly) |
| What links them? | OIDC + `groups` claim + `policy.csv` |
| What's in the repo? | `realm-argocd.json` (identity), Argo CD helm values (authorization) |
| Ephemeral access next step? | Time-bound group membership + automation + tighter RBAC |

When you're ready to design Argo CD ephemeral access, the decision points will be: **who approves**, **how long**, **which group/role**, and **how automation talks to Keycloak's Admin API**—this setup already has the OIDC plumbing in place.
