# 🛠️ Deployment Guide

## Overview

This guide walks through wiring Keycloak to ArgoCD and Rancher, and applying the team boundaries in this repository: Rancher projects where teams create their namespaces, AppProjects that deploy into them, and the admission policy that holds the two together.

Hostnames used throughout:

| Placeholder                    | Meaning                         |
| ------------------------------ | ------------------------------- |
| `https://argocd.example.com`   | Public URL of the ArgoCD UI     |
| `https://keycloak.example.com` | Public URL of Keycloak          |
| `https://rancher.example.com`  | Public URL of Rancher           |
| `https://github.com/example-org/<team>-apps.git` | Each team's application repo |

Replace them in these files before applying anything:

* `manifests/argocd/argocd-cm.yaml`
* `manifests/argocd/project.yaml`
* `manifests/rancher/auth-config.yaml`
* `manifests/keycloak/realm-export.json`

The Rancher steps assume Rancher runs in the same cluster that the teams deploy to (its `local` cluster). For a downstream cluster, change `local` to the cluster's ID in `manifests/rancher/` and `manifests/policies/`.

---

# 1. Import the Keycloak Realm

`manifests/keycloak/realm-export.json` creates a realm called `platform`, shared by ArgoCD and Rancher, containing:

* Groups: `/Admin`, `/Users/Data`, `/Users/ETL`, `/Users/Devops`, `/Users/Collaboration`
* A confidential OIDC client `argocd`, with redirect URI `https://argocd.example.com/auth/callback`, and a group membership mapper that puts the user's groups into a `groups` claim using the full path (`/Users/Data`)
* A confidential OIDC client `rancher`, with redirect URI `https://rancher.example.com/verify-auth`, a group membership mapper that puts the group *name* (`Data`) into `groups`, and an audience mapper

The two clients see the same groups differently on purpose. ArgoCD's AppProjects and RBAC match on the full path. Rancher's Keycloak provider matches on the name (and would split a `full_group_path` claim into one group per path element), so its bindings say `keycloakoidc_group://Data`. Group names must therefore be unique across the realm; `scripts/check-access-model.py` checks that.

No users or client secret are in the export. Keycloak generates the secret on import.

**Option A: Admin console**

Open the Keycloak admin console, choose **Create realm**, and upload `realm-export.json`.

**Option B: Import on startup**

Mount the file into the Keycloak container at `/opt/keycloak/data/import/` and start Keycloak with `--import-realm`:

```bash
kubectl create namespace keycloak

kubectl create configmap platform-realm \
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
      name: platform-realm
```

Then create users in the `platform` realm and add each one to their team group.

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

* `argocd-cm.yaml` points ArgoCD at the Keycloak `platform` realm as its OIDC issuer.
* `argocd-rbac-cm.yaml` sets `policy.default` to empty (a logged-in user with no matching group gets nothing), matches subjects on the `groups` claim, and maps `/Admin` to `role:admin`.

ArgoCD reloads both ConfigMaps on its own. If login does not show the Keycloak button, restart the server:

```bash
kubectl -n argocd rollout restart deployment argocd-server
```

---

# 4. Apply the Namespace Admission Policy

The platform team does not create team namespaces. Teams create them in Rancher (step 6). What the platform team applies is the rule for them:

```bash
kubectl apply -f manifests/policies/team-namespaces.yaml
```

It is a `ValidatingAdmissionPolicy` (built into the API server since Kubernetes 1.30; no controller to install) and applies to every user, admins included. It refuses:

* namespace creation by any service account in the `argocd` namespace, so ArgoCD never creates a namespace, whatever `CreateNamespace` says
* a namespace named `<team>` or `<team>-*` outside the Rancher project `p-<team>`
* a namespace in `p-<team>` with any other name
* a namespace in `p-<team>` whose `pod-security.kubernetes.io/enforce` label isn't `baseline` or `restricted`

The team-to-project map is in the policy's `teams` variable. Add new teams there.

---

# 5. Create the Team AppProjects

```bash
kubectl apply -f manifests/argocd/project.yaml
```

Each AppProject:

* Allows exactly one source repo: `https://github.com/example-org/<team>-apps.git`
* Allows two destinations on `https://kubernetes.default.svc`: namespace `<team>` and `<team>-*`, the names the team can create in its Rancher project
* Allows no cluster-scoped resources (`clusterResourceWhitelist: []`), so no `Namespace` either
* Allows only a short list of namespaced workload kinds (Deployments, Services, ConfigMaps, Ingresses and so on). Role, RoleBinding, ResourceQuota, LimitRange and NetworkPolicy stay with the platform team.
* Has a `developer` role mapped to the team's Keycloak group, which can create, update, sync, roll back and delete the team's Applications, run resource actions such as restart, delete Pods, and read logs.

---

# 6. Configure Rancher

In Keycloak, open **Clients → rancher → Credentials** and copy the client secret. Rancher reads it from a Secret that the AuthConfig refers to, so it never lands in Git:

```bash
kubectl -n cattle-global-data create secret generic keycloakoidcconfig-clientsecret \
  --from-literal=clientsecret=<RANCHER_CLIENT_SECRET>
```

Apply the Rancher config in this order. Rancher creates a backing namespace for each project (`local-p-<team>`), and the project bindings live there, so the projects come first:

```bash
kubectl apply -f manifests/rancher/role-template.yaml
kubectl apply -f manifests/rancher/projects.yaml
kubectl wait --for=jsonpath='{.status.phase}'=Active namespace/local-p-data namespace/local-p-etl \
  namespace/local-p-devops namespace/local-p-collaboration
kubectl apply -f manifests/rancher/project-role-bindings.yaml
kubectl apply -f manifests/rancher/global-role-bindings.yaml
kubectl apply -f manifests/rancher/auth-config.yaml
```

What these do:

* `role-template.yaml` defines `namespace-self-service`: create namespaces in the project (which Rancher turns into managing the project's namespaces), set their Pod Security labels (`updatepsa`), and the built-in `read-only` for everything else. No workloads: those come from ArgoCD.
* `projects.yaml` creates `p-data`, `p-etl`, `p-devops` and `p-collaboration`. Each has a project quota, a default quota for each new namespace, and default container limits, so every namespace a team creates gets a ResourceQuota and a LimitRange without the team writing either. `field.cattle.io/no-creator-rbac` stops Rancher making whoever applied the file a project owner.
* `project-role-bindings.yaml` binds `keycloakoidc_group://<Team>` to `namespace-self-service` in its own project.
* `global-role-bindings.yaml` makes `keycloakoidc_group://Admin` Rancher admins, matching `role:admin` in ArgoCD.
* `auth-config.yaml` turns on the Keycloak (OIDC) provider in `restricted` mode: only `/Admin` and members of a project or cluster may log in. A realm user in no team group gets no Rancher account. The Keycloak endpoints are given explicitly ("Specify" in the UI), as Keycloak 17 and later need.

Last, make `user-base` (log in, nothing else) the default global role for new users instead of `user` (which may create clusters):

```bash
kubectl patch globalroles.management.cattle.io user --type merge -p '{"newUserDefault":false}'
kubectl patch globalroles.management.cattle.io user-base --type merge -p '{"newUserDefault":true}'
```

---

# 7. Validate

Log in to ArgoCD (**Log in via Keycloak**) and to Rancher (**Log in with Keycloak**) as a user from each group.

| User              | Rancher                                                     | ArgoCD                                                  |
| ----------------- | ----------------------------------------------------------- | ------------------------------------------------------- |
| `/Users/Data`     | Sees project `data`; can create `data` and `data-*` in it   | Sees and manages only Applications in the `data` project |
| `/Users/ETL`      | Sees project `etl`; can create `etl` and `etl-*` in it      | Sees and manages only Applications in the `etl` project  |
| `/Admin`          | Full access                                                 | Full access                                             |
| No group          | Cannot log in                                               | Can log in, sees nothing                                |

The namespace-first flow, as a Data user:

1. In ArgoCD, create an Application in the `data` project targeting namespace `data-demo`, and sync. It fails: the namespace does not exist.
2. In Rancher, open the `local` cluster → **Projects/Namespaces** → project `data` → **Create Namespace**. Name it `data-demo` and set Pod Security to `baseline` or `restricted`.
3. Sync again. It succeeds.

Things that should be refused for a Data user:

* Creating an Application in the `data` project whose source is any repo other than `data-apps.git`
* Targeting any namespace other than `data` and `data-*`
* Syncing with `CreateNamespace=true` into a namespace that doesn't exist yet
* Syncing a manifest that contains a ClusterRole, ClusterRoleBinding, CRD, Namespace or RoleBinding
* Creating a namespace in Rancher in any project but `data`, outside a project, named anything but `data` / `data-*`, or with Pod Security `privileged`
* Creating Deployments or RoleBindings through Rancher
* Viewing or changing anything in the `etl` project, in either tool

Once SSO works for an `/Admin` user, set `admin.enabled: "false"` in `argocd-cm.yaml` and apply it again, so the local admin account can no longer be used.

---

# Adding a Team

1. Add a group under `/Users` in Keycloak (and in `realm-export.json`). Its name must be unique in the realm.
2. Copy one AppProject block in `manifests/argocd/project.yaml` and change the name, repo, destinations and group.
3. Copy one Project in `manifests/rancher/projects.yaml` and one binding in `manifests/rancher/project-role-bindings.yaml`, and change the names and the group.
4. Add `'local:p-<team>': '<team>'` to `teams` in `manifests/policies/team-namespaces.yaml`.

`scripts/validate.sh` fails if any of the four is missing or doesn't match the others. No namespace is created: the team creates its own in Rancher.

See [onboarding.md](onboarding.md) for the full workflow.
