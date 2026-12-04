# 🛠️ Deployment Guide

## Overview

This guide walks through wiring Keycloak and ArgoCD together and applying the team boundaries in this repository.

Hostnames used throughout:

| Placeholder                    | Meaning                         |
| ------------------------------ | ------------------------------- |
| `https://argocd.example.com`   | Public URL of the ArgoCD UI     |
| `https://keycloak.example.com` | Public URL of Keycloak          |
| `https://github.com/example-org/<team>-apps.git` | Each team's application repo |

Replace them in these files before applying anything:

* `manifests/argocd/argocd-cm.yaml`
* `manifests/argocd/project.yaml`
* `manifests/keycloak/realm-export.json`

---

# 1. Import the Keycloak Realm

`manifests/keycloak/realm-export.json` creates a realm called `argocd` containing:

* Groups: `/Admin`, `/Users/Data`, `/Users/ETL`, `/Users/Devops`, `/Users/Collaboration`
* A confidential OIDC client `argocd`, with redirect URI `https://argocd.example.com/auth/callback`
* A group membership mapper on that client which puts the user's groups into a `groups` claim, using the full path (`/Users/Data`, not `Data`)

The full path is kept on purpose. Team groups are nested under `/Users`, and the full path keeps the names unique and matches what the AppProjects and RBAC config expect.

No users or client secret are in the export. Keycloak generates the secret on import.

**Option A: Admin console**

Open the Keycloak admin console, choose **Create realm**, and upload `realm-export.json`.

**Option B: Import on startup**

Mount the file into the Keycloak container at `/opt/keycloak/data/import/` and start Keycloak with `--import-realm`:

```bash
kubectl create namespace keycloak

kubectl create configmap argocd-realm \
  --from-file=realm-export.json=manifests/keycloak/realm-export.json \
  -n keycloak
```

```yaml
# in the Keycloak Deployment/StatefulSet
args: ["start", "--import-realm"]
volumeMounts:
  - name: realm
    mountPath: /opt/keycloak/data/import
    readOnly: true
volumes:
  - name: realm
    configMap:
      name: argocd-realm
```

Then create users in the `argocd` realm and add each one to their team group.

---

# 2. Store the Client Secret in ArgoCD

In Keycloak, open **Clients → argocd → Credentials** and copy the client secret.

Put it in the `argocd-secret` Secret. `argocd-cm` refers to it as `$oidc.keycloak.clientSecret`, so it never lands in Git:

```bash
kubectl -n argocd patch secret argocd-secret \
  --patch='{"stringData": {"oidc.keycloak.clientSecret": "<CLIENT_SECRET>"}}'
```

---

# 3. Configure ArgoCD OIDC and RBAC

```bash
kubectl apply -f manifests/argocd/argocd-cm.yaml
kubectl apply -f manifests/argocd/argocd-rbac-cm.yaml
```

What these do:

* `argocd-cm.yaml` points ArgoCD at the Keycloak `argocd` realm as its OIDC issuer.
* `argocd-rbac-cm.yaml` sets `policy.default` to empty (a logged-in user with no matching group gets nothing), matches subjects on the `groups` claim, and maps `/Admin` to `role:admin`.

ArgoCD reloads both ConfigMaps on its own. If login does not show the Keycloak button, restart the server:

```bash
kubectl -n argocd rollout restart deployment argocd-server
```

---

# 4. Create Team Namespaces

Teams are not allowed to create namespaces or any other cluster-scoped resource, so the platform team creates them up front:

```bash
kubectl apply -f manifests/namespaces/team-namespaces.yaml
```

Each namespace enforces the `baseline` Pod Security Standard and warns on anything that would fail `restricted`.

---

# 5. Create the Team AppProjects

```bash
kubectl apply -f manifests/argocd/project.yaml
```

Each AppProject:

* Allows exactly one source repo: `https://github.com/example-org/<team>-apps.git`
* Allows exactly one destination: namespace `<team>` on `https://kubernetes.default.svc`
* Allows no cluster-scoped resources (`clusterResourceWhitelist: []`)
* Allows only a short list of namespaced workload kinds (Deployments, Services, ConfigMaps, Ingresses and so on). Role, RoleBinding, ResourceQuota, LimitRange and NetworkPolicy stay with the platform team.
* Has a `developer` role mapped to the team's Keycloak group, which can create, update, sync, roll back and delete the team's Applications, run resource actions such as restart, delete Pods, and read logs.

---

# 6. Validate

Log in through **Log in via Keycloak** as a user from each group.

| User              | Expected                                                                 |
| ----------------- | ------------------------------------------------------------------------ |
| `/Users/Data`     | Sees and manages only Applications in the `data` project                  |
| `/Users/ETL`      | Sees and manages only Applications in the `etl` project                   |
| `/Admin`          | Full access                                                              |
| No group          | Can log in, sees nothing                                                 |

Things that should be refused for a Data user:

* Creating an Application in the `data` project whose source is any repo other than `data-apps.git`
* Targeting any namespace other than `data`
* Syncing a manifest that contains a ClusterRole, ClusterRoleBinding, CRD, Namespace or RoleBinding
* Viewing or changing anything in the `etl` project

Once SSO works for an `/Admin` user, set `admin.enabled: "false"` in `argocd-cm.yaml` and apply it again, so the local admin account can no longer be used.

---

# Adding a Team

1. Add a group under `/Users` in Keycloak (and in `realm-export.json`).
2. Add the namespace to `manifests/namespaces/team-namespaces.yaml`.
3. Copy one AppProject block in `manifests/argocd/project.yaml` and change the name, repo, namespace and group.

See [onboarding.md](onboarding.md) for the full workflow.
