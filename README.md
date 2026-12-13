# 🚀 ArgoCD Self-Service for Multi-Team Kubernetes Environments

[![validate](https://github.com/charlmex/argocd-self-service-platform/actions/workflows/validate.yaml/badge.svg)](https://github.com/charlmex/argocd-self-service-platform/actions/workflows/validate.yaml)

**Let development teams create their own namespaces in Rancher and deploy their own apps through ArgoCD, logged in with the same Keycloak account, without giving anyone admin.** Each team's Keycloak group maps to one Rancher project and one ArgoCD project of the same name: in Rancher the team creates namespaces, in ArgoCD it deploys into them.

A reference implementation demonstrating how **ArgoCD**, **Keycloak**, and **Kubernetes** can be combined to provide secure self-service application deployments for multiple development teams using GitOps.

## At a glance

| | |
|---|---|
| **What it shows** | One Keycloak realm for ArgoCD and Rancher, deny-by-default RBAC in both, and namespace-first self-service: a team creates its namespace in its Rancher project, then deploys into it with its locked-down AppProject (one source repo, only its own namespaces, no cluster-scoped resources, an allow-list of workload kinds). ArgoCD can never create a namespace |
| **What's in the repo** | ArgoCD config (`argocd-cm`, `argocd-rbac-cm`, four AppProjects), Rancher config (Keycloak auth, four projects, a namespace self-service role and its bindings), an admission policy for namespaces, a Keycloak realm export with the team groups and both OIDC clients, and docs for onboarding a new team |
| **The reasoning** | [Namespace-first self-service](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/namespace-first-self-service.md), [Self-service deployments with ArgoCD](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/self-service-deployments-with-argocd.md), [ADR-0002 Keycloak realm design](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0002-keycloak-realm-design.md) and [ADR-0003 Tenant isolation with AppProjects](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0003-tenant-isolation-with-argocd-appprojects.md) in the platform engineering handbook |
| **Tested in CI** | Every push logs in to a real ArgoCD through a real Keycloak on kind, as each team, and checks what they can and cannot do. A second workflow does the same through a real Rancher: log in, create the namespace, deploy ([how](#-continuous-integration)) |
| **See it in a full platform** | [k8s-platform-bootstrap](https://github.com/charlmex/k8s-platform-bootstrap) applies the same model to a running tenant, with SSO checked in CI |

### Quickstart

On a cluster that already runs ArgoCD, Rancher and Keycloak (full steps in the [Deployment Guide](#-deployment-guide) below):

```bash
# 1. Import manifests/keycloak/realm-export.json into Keycloak
# 2. Set your Keycloak, ArgoCD and Rancher URLs in manifests/argocd/argocd-cm.yaml
#    and manifests/rancher/auth-config.yaml, then:
kubectl -n argocd patch secret argocd-secret \
  --patch='{"stringData": {"oidc.keycloak.clientSecret": "<ARGOCD_CLIENT_SECRET>"}}'
kubectl -n cattle-global-data create secret generic keycloakoidcconfig-clientsecret \
  --from-literal=clientsecret=<RANCHER_CLIENT_SECRET>
kubectl apply -f manifests/policies/team-namespaces.yaml
kubectl apply -f manifests/argocd/argocd-cm.yaml -f manifests/argocd/argocd-rbac-cm.yaml -f manifests/argocd/project.yaml
kubectl apply -f manifests/rancher/role-template.yaml -f manifests/rancher/projects.yaml
kubectl apply -f manifests/rancher/project-role-bindings.yaml -f manifests/rancher/global-role-bindings.yaml
kubectl apply -f manifests/rancher/auth-config.yaml
```

Or try it all on your laptop: `WITH_RANCHER=1 scripts/kind-up.sh` ([details](#-continuous-integration)).

---

# 📌 Problem Statement

ArgoCD makes GitOps deployments simple, but in shared Kubernetes environments a common challenge quickly emerges:

* Developers need the ability to deploy and manage their own applications.
* Platform teams must prevent unrestricted access to Kubernetes resources.
* Teams should only see and manage applications they own.
* Authentication should integrate with an existing identity provider.
* Access should be centrally managed and auditable.

Granting every developer administrator privileges in ArgoCD is neither scalable nor secure.

A second challenge follows from locking ArgoCD down: a team's AppProject cannot create namespaces (that would let it create any namespace, with any labels), so someone has to create the namespace before the first deploy. If that someone is the platform team, every new namespace is a ticket.

This project demonstrates an approach to solving both using:

* **Keycloak** for identity management, one realm for every tool
* **OpenID Connect (OIDC)** for authentication
* **Rancher Projects** for namespace self-service: teams create their own namespaces, inside their project
* **ArgoCD Projects** for team boundaries
* **ArgoCD and Rancher RBAC** for authorization
* **A ValidatingAdmissionPolicy** that keeps namespace names, projects and AppProject destinations in line, and keeps ArgoCD from creating namespaces

---

# 💡 Solution Overview

The solution combines enterprise identity management with GitOps workflows to provide controlled self-service deployments.

Each development team receives:

* A dedicated Keycloak group
* A dedicated Rancher Project (`p-<team>`), where it creates its namespaces: `<team>` and `<team>-<anything>`
* A dedicated ArgoCD Project (`<team>`), which can deploy only into those namespaces
* Team-specific RBAC permissions in both
* Application ownership boundaries

Developers authenticate through Keycloak, in Rancher and in ArgoCD alike. Their group membership determines:

* Which Rancher project they can create namespaces in
* Which ArgoCD projects they can access
* Which applications they can manage
* Which actions they are allowed to perform

The self-service flow for a new namespace:

1. The developer logs in to Rancher with Keycloak and creates `data-reports` in the `data` project, choosing its Pod Security level (baseline or restricted).
2. Rancher gives the namespace the project's ResourceQuota and LimitRange.
3. The developer points an ArgoCD Application in the `data` project at `data-reports` and syncs. It works, because `data-*` is a destination of the `data` AppProject.

Before step 1 the sync fails: the namespace does not exist and ArgoCD may not create it. No ticket to the platform team either way.

Platform administrators maintain control of the platform while development teams manage their own workloads.

---

# 🏗️ Platform Architecture

```mermaid
flowchart LR

    subgraph Teams["Development Teams"]
        DATA["Data Team"]
        ETL["ETL Team"]
        DEVOPS["DevOps Team"]
        COLLAB["Collaboration Team"]
    end

    subgraph Identity["Identity Layer"]
        LDAP["Enterprise Identity / LDAP<br/>(optional federation)"]
        KC["Keycloak<br/>realm: platform<br/>groups /Users/&lt;Team&gt;, /Admin"]
    end

    subgraph Rancher["Rancher (namespaces)"]
        RP["Rancher Projects<br/>p-data, p-etl, ...<br/>role: namespace-self-service"]
    end

    subgraph GitOps["ArgoCD (deployments)"]
        ARGO["ArgoCD RBAC"]
        PROJECTS["AppProjects<br/>data, etl, ...<br/>destinations: team, team-*"]
    end

    subgraph Kubernetes["Kubernetes Cluster"]
        VAP{{"Admission policy<br/>team-namespaces"}}
        NS["Team namespaces<br/>data, data-*, etl, etl-*, ...<br/>quota + limits from the project"]
    end

    Teams -->|"log in (OIDC)"| KC
    LDAP -.-> KC

    KC -->|"groups: Data"| RP
    KC -->|"groups: /Users/Data"| ARGO
    ARGO --> PROJECTS

    RP -->|"1. team creates namespace"| VAP
    VAP --> NS
    PROJECTS -->|"2. team deploys apps"| NS
    PROJECTS -.->|"cannot create namespaces"| VAP
```

---

# 🔐 Access Control Model

Authentication is handled through one Keycloak realm (`platform`) using OpenID Connect (OIDC), with one client for ArgoCD and one for Rancher.

Authorization is enforced using Rancher Projects, ArgoCD Projects and RBAC policies, all keyed on the same Keycloak groups. Adding a person to `/Users/Data` gives them the data team's access in both tools; removing them takes it away in both.

| Team                    | Keycloak Group         | Rancher Project (role)                      | Namespaces it creates  | ArgoCD Project  | Access in ArgoCD                  |
| ----------------------- | ---------------------- | ------------------------------------------- | ---------------------- | --------------- | --------------------------------- |
| Data                    | `/Users/Data`          | `p-data` (namespace-self-service)           | `data`, `data-*`       | `data`          | Manage Data applications          |
| ETL                     | `/Users/ETL`           | `p-etl` (namespace-self-service)            | `etl`, `etl-*`         | `etl`           | Manage ETL applications           |
| DevOps                  | `/Users/Devops`        | `p-devops` (namespace-self-service)         | `devops`, `devops-*`   | `devops`        | Manage DevOps applications        |
| Collaboration           | `/Users/Collaboration` | `p-collaboration` (namespace-self-service)  | `collaboration`, `collaboration-*` | `collaboration` | Manage Collaboration applications |
| Platform Administrators | `/Admin`               | Rancher `admin` (global)                    | any                    | Administrator   | Full platform administration      |
| Anyone else in the realm | none                  | cannot log in                               | none                   | none            | nothing                           |

Rancher sees a group by its name (`keycloakoidc_group://Data`), ArgoCD by its full path (`/Users/Data`). They are the same group; the two clients just put it in the token differently.

What each tool lets a team do, and what it doesn't:

| | Rancher | ArgoCD |
|---|---|---|
| Create, label and delete its namespaces | ✅ in its own project, named `<team>` or `<team>-*`, Pod Security baseline or restricted | ❌ never (no `Namespace` in the AppProject, and the admission policy refuses ArgoCD's service accounts) |
| Deploy and change workloads | ❌ read-only | ✅ from its own repo, into its own namespaces |
| Quotas, limits, Roles, NetworkPolicies | ❌ set by the platform on the Rancher project | ❌ not in the allow-list |
| See other teams' namespaces or apps | ❌ | ❌ |

The admission policy ([`manifests/policies/team-namespaces.yaml`](manifests/policies/team-namespaces.yaml)) is what ties the two tools together. It runs in the API server, for everyone including cluster admins, and refuses:

* a namespace created by ArgoCD
* a namespace named after a team (`data`, `data-*`) outside that team's Rancher project, so `data-*` in the AppProject always means "a namespace the data team created"
* a namespace in a team's project that isn't named after the team, so one team cannot make a namespace another team deploys to
* a namespace in a team's project without Pod Security `baseline` or `restricted`

---

# ⚙️ Platform Capabilities

This implementation demonstrates:

* ✅ GitOps-based application delivery
* ✅ Single Sign-On (SSO) with Keycloak, one realm for ArgoCD and Rancher
* ✅ Namespace self-service in Rancher Projects, with quotas and limits from the project
* ✅ ArgoCD that cannot create namespaces, enforced by an admission policy
* ✅ OIDC authentication
* ✅ Team-based authorization
* ✅ ArgoCD Project isolation
* ✅ RBAC-based permissions
* ✅ Namespace ownership boundaries
* ✅ Centralized identity management
* ✅ Git-based deployment auditing
* ✅ Multi-team Kubernetes operations

---

# 📋 Prerequisites

Before deploying this project, the following components should already exist:

## Kubernetes Cluster

A running Kubernetes cluster.

Verify access:

```bash
kubectl cluster-info
```

---

## ArgoCD

ArgoCD should already be installed.

Example installation:

```bash
kubectl create namespace argocd

kubectl apply \
-f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml \
-n argocd
```

---

## Keycloak

A running Keycloak instance is required for:

* User authentication
* Group management
* OIDC integration
* Identity federation

---

## Git Repository

Git repositories are used as the source of truth for application deployments.

---

# 🚀 Deployment Guide

## 1. Clone Repository

```bash
git clone https://github.com/charlmex/argocd-self-service-platform.git

cd argocd-self-service-platform
```

---

# 2. Configure Keycloak

Import the realm export into Keycloak:

```
manifests/keycloak/realm-export.json
```

It creates a `platform` realm with:

* The team groups (`/Admin`, `/Users/Data`, `/Users/ETL`, `/Users/Devops`, `/Users/Collaboration`)
* A confidential OIDC client called `argocd`, whose group mapper puts the full group path (`/Users/Data`) into a `groups` claim
* A confidential OIDC client called `rancher`, whose group mapper puts the group name (`Data`), which is what Rancher matches on

Then create users and add them to their team group. Import options (admin console or `--import-realm`) are in [docs/deployment-guide.md](docs/deployment-guide.md).

---

# 3. Configure ArgoCD OIDC Authentication and RBAC

Store the Keycloak client secret in `argocd-secret` so it never lives in Git:

```bash
kubectl -n argocd patch secret argocd-secret \
  --patch='{"stringData": {"oidc.keycloak.clientSecret": "<CLIENT_SECRET>"}}'
```

Apply the ArgoCD configuration:

```bash
kubectl apply -f manifests/argocd/argocd-cm.yaml
kubectl apply -f manifests/argocd/argocd-rbac-cm.yaml
```

* `argocd-cm.yaml` sets Keycloak as the OIDC provider.
* `argocd-rbac-cm.yaml` denies by default and maps `/Admin` to `role:admin`. Team access is granted inside each AppProject.

---

# 4. Apply the Namespace Policy and ArgoCD Projects

The platform team creates no team namespaces. It applies the rules for them, and the AppProjects:

```bash
kubectl apply -f manifests/policies/team-namespaces.yaml
kubectl apply -f manifests/argocd/project.yaml
```

This creates the `data`, `etl`, `devops` and `collaboration` projects. Each one:

* Accepts a single source repo (`https://github.com/example-org/<team>-apps.git`)
* Deploys only to the namespaces the team creates in Rancher (`<team>` and `<team>-*`)
* Allows no cluster-scoped resources, so a team cannot create ClusterRoles, ClusterRoleBindings, CRDs or Namespaces
* Allows only an explicit list of namespaced workload kinds
* Maps the team's Keycloak group to a `developer` role that can create, update, sync, roll back and delete the team's applications

---

# 5. Configure Rancher

Store the `rancher` client secret where Rancher looks for it, then apply the Rancher configuration in this order (the project bindings live in namespaces Rancher creates for the projects):

```bash
kubectl -n cattle-global-data create secret generic keycloakoidcconfig-clientsecret \
  --from-literal=clientsecret=<RANCHER_CLIENT_SECRET>
kubectl apply -f manifests/rancher/role-template.yaml
kubectl apply -f manifests/rancher/projects.yaml
kubectl apply -f manifests/rancher/project-role-bindings.yaml
kubectl apply -f manifests/rancher/global-role-bindings.yaml
kubectl apply -f manifests/rancher/auth-config.yaml
```

* `auth-config.yaml` turns on Keycloak login, in `restricted` mode: platform admins and members of a project may log in, nobody else
* `role-template.yaml` defines `namespace-self-service`: create namespaces in the project, set their Pod Security level, read everything else
* `projects.yaml` creates `p-data`, `p-etl`, `p-devops` and `p-collaboration`, each with a quota and default container limits
* `project-role-bindings.yaml` binds each team's Keycloak group to `namespace-self-service` in its own project
* `global-role-bindings.yaml` makes `/Admin` Rancher admins

Make `user-base` the default global role for new users, so team members get nothing outside their project:

```bash
kubectl patch globalroles.management.cattle.io user --type merge -p '{"newUserDefault":false}'
kubectl patch globalroles.management.cattle.io user-base --type merge -p '{"newUserDefault":true}'
```

---

# 6. Validate Access Model

Login to ArgoCD using different team accounts.

Expected behaviour:

| User           | Rancher                                         | ArgoCD                   |
| -------------- | ----------------------------------------------- | ------------------------ |
| Data User      | Creates namespaces in `p-data` only             | Only Data applications   |
| ETL User       | Creates namespaces in `p-etl` only              | Only ETL applications    |
| DevOps User    | Creates namespaces in `p-devops` only           | Only DevOps applications |
| Platform Admin | Full access                                     | Full access              |
| No group       | Cannot log in                                   | Sees nothing             |

Developers can create namespaces and deploy applications without having administrator privileges.

CI checks this table on every push; see [Continuous Integration](#-continuous-integration). To run the same checks on your laptop:

```bash
scripts/kind-up.sh      # kind cluster with Keycloak, ArgoCD and this repo's config
scripts/smoke-test.sh   # log in as each test user and check their access

# or with Rancher too (a few GB more RAM, a few minutes more):
WITH_RANCHER=1 scripts/kind-up.sh
RANCHER_URL=https://localhost:9443 scripts/smoke-test.sh && scripts/rancher-test.sh
```

---

# ✅ Continuous Integration

[`.github/workflows/validate.yaml`](.github/workflows/validate.yaml) runs two jobs on every push, and [`.github/workflows/rancher-e2e.yaml`](.github/workflows/rancher-e2e.yaml) runs the end-to-end test again through a real Rancher.

**Static checks** ([`scripts/validate.sh`](scripts/validate.sh)), no cluster needed:

* **kubeconform** validates every manifest against the Kubernetes schemas, and the AppProjects and Rancher resources against their CRD schemas
* **[`check-access-model.py`](scripts/check-access-model.py)** reads the ArgoCD config, AppProjects, Rancher projects and bindings, the namespace policy and the Keycloak realm together and fails if they drift apart. For example: a project with more than one repo, a destination other than the team's own namespaces, a wildcard, any cluster-scoped kind, a platform guardrail (Role, NetworkPolicy, ResourceQuota...) in a team's allow-list, a group that doesn't exist in Keycloak, a policy that reaches into another project, an RBAC default other than "nothing", an OIDC client that is public or allows the password grant, an AppProject without its Rancher project, a Rancher project bound to another team's group or missing its quota, a Rancher role that can do more than create namespaces, Rancher admins who aren't ArgoCD admins, two Keycloak groups with the same name, or a namespace policy whose team list doesn't match the projects
* **`argocd admin settings rbac`** parses the global policy and checks that `/Admin` gets admin and team groups get nothing from it (their access comes only from their own project)

**End-to-end test** ([`scripts/kind-up.sh`](scripts/kind-up.sh), [`scripts/smoke-test.sh`](scripts/smoke-test.sh)) on a kind cluster:

1. Installs Keycloak with `realm-export.json` and ArgoCD with `argocd-cm`, `argocd-rbac-cm`, the AppProjects and the namespace policy from this repo. Only the hostnames are changed, plus four test users and a password grant on a copy of the realm so the test can get tokens without a browser
2. Gets an ID token from Keycloak for `platform-admin` (/Admin), `data-dev` (/Users/Data), `etl-dev` (/Users/ETL) and `no-group`, and calls the ArgoCD API with it
3. Checks what each user can do: the data team can create, sync and roll back its own apps and nothing else; it cannot see, sync or delete the ETL team's app; `no-group` sees nothing; the admin sees everything
4. Namespace first: the data team's first sync of [`ci/fixtures/team-app`](ci/fixtures/team-app) fails because namespace `data` doesn't exist, and a sync with `CreateNamespace=true` doesn't create one either. Then namespace `data` is created in Rancher project `p-data` (in this workflow with kubectl, as Rancher would), and the same sync succeeds
5. Checks the namespace policy: no team-named namespace outside its project, no other team's prefix inside a project, no privileged Pod Security, no namespaces from ArgoCD
6. Checks the project boundaries: the data project cannot target the `etl` namespace or use any repo but its own, and ArgoCD refuses to sync a ClusterRole or a NetworkPolicy from the data team's repo

**Rancher end-to-end test** ([`rancher-e2e.yaml`](.github/workflows/rancher-e2e.yaml), [`scripts/rancher-test.sh`](scripts/rancher-test.sh)): the same cluster plus Rancher with this repo's `manifests/rancher`. The data team logs in to Rancher through Keycloak (the real browser code flow, form and all) and creates namespace `data` there before deploying. Then each user logs in to Rancher and the test checks: each team sees only its own project, `no-group` cannot log in, the data team can create and delete `data-*` namespaces in `p-data` and they get the project's quota and limits, but cannot create namespaces in `p-etl` or outside a project, cannot create privileged namespaces, and cannot create Deployments or RoleBindings through Rancher. Rancher roughly doubles the run time (about 6 minutes against 3 in CI) and adds a large moving part, so this is its own workflow and a Rancher hiccup never turns the main badge red: it runs when the manifests or scripts change, weekly, and on demand.

---

# 📂 Repository Structure

```
argocd-self-service-platform/

├── README.md
├── .github/workflows/
│   ├── validate.yaml             # CI: static checks + kind end-to-end test
│   └── rancher-e2e.yaml          # CI: the same through a real Rancher
│
├── manifests/
│   ├── argocd/
│   │   ├── argocd-cm.yaml
│   │   ├── argocd-rbac-cm.yaml
│   │   └── project.yaml          # one AppProject per team
│   │
│   ├── rancher/
│   │   ├── auth-config.yaml      # Keycloak login, restricted
│   │   ├── role-template.yaml    # namespace-self-service
│   │   ├── projects.yaml         # one Rancher project per team, with quotas
│   │   ├── project-role-bindings.yaml
│   │   └── global-role-bindings.yaml
│   │
│   ├── policies/
│   │   └── team-namespaces.yaml  # admission policy: who may create which namespace
│   │
│   └── keycloak/
│       └── realm-export.json     # realm "platform": groups, argocd and rancher clients
│
├── scripts/
│   ├── validate.sh               # static checks
│   ├── check-access-model.py     # cross-file access model rules
│   ├── kind-up.sh                # kind + Keycloak + ArgoCD (+ Rancher) with this config
│   ├── smoke-test.sh             # log in as each team, create the namespace, deploy
│   ├── rancher-test.sh           # log in to Rancher as each team and check access
│   └── rancher-lib.sh            # Rancher login through Keycloak's code flow
│
├── ci/
│   ├── kind-config.yaml
│   ├── keycloak.yaml             # dev-mode Keycloak for the test only
│   └── fixtures/                 # a team app, and two things a team must not deploy
│
└── docs/
    ├── deployment-guide.md
    ├── access-model.md
    ├── onboarding.md
    └── design-decisions.md
```

---

# 🧩 Components

| Component       | Purpose                                |
| --------------- | -------------------------------------- |
| ArgoCD          | GitOps deployment engine               |
| Rancher         | Namespace self-service, cluster UI     |
| Keycloak        | Authentication and identity management |
| OIDC            | Single Sign-On integration             |
| ArgoCD Projects | Team isolation for deployments         |
| Rancher Projects | Team isolation for namespaces, quotas |
| ValidatingAdmissionPolicy | Namespace naming and ownership rules |
| ArgoCD RBAC     | Authorization control                  |
| Kubernetes      | Application runtime                    |
| Git             | Deployment source of truth             |

---

# ⚖️ Security Principles

The platform follows:

* Least privilege access
* Separation of duties
* Team isolation
* Identity-based authorization
* Centralized authentication
* Git-based auditing
* Controlled deployment boundaries

Platform administrators manage the platform.

Development teams manage only their applications.

---

# 🧠 Design Decisions

## Centralized Identity

Authentication is delegated to Keycloak to simplify identity lifecycle management.

---

## Project Isolation

Each team receives a dedicated ArgoCD Project providing logical ownership boundaries.

---

## GitOps Deployment Model

All application changes originate from Git repositories, providing:

* Version history
* Auditability
* Repeatable deployments

---

## No Direct Cluster Administration

Developers interact through ArgoCD rather than directly managing Kubernetes resources.

This reduces operational risk while maintaining developer autonomy.

---

## Namespaces First, Created by the Team

ArgoCD is not allowed to create namespaces, and the platform team doesn't create them either. Each team creates its own in its Rancher project, which is where the quota, the limits and the Pod Security level come from. Namespace creation stays a deliberate step by a person who owns it, not a side effect of a sync, and it needs no ticket. The reasoning is in the handbook: [Namespace-first self-service](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/namespace-first-self-service.md).

---

Detailed documentation:

* `docs/deployment-guide.md`
* `docs/design-decisions.md`
* `docs/access-model.md`
* `docs/onboarding.md`

---

# 📚 Lessons Learned

Building secure self-service platforms requires balancing developer autonomy with operational governance.

Key lessons:

* Identity should be centralized.
* Authorization should follow ownership boundaries.
* Developers should manage applications, not platform infrastructure.
* Let teams create namespaces, but only inside a boundary the platform owns (a Rancher project with a quota), and never as a side effect of a deploy.
* One identity realm for every tool keeps access in one place: a group change in Keycloak applies to Rancher and ArgoCD at once.
* GitOps provides consistency and auditability.
* Clear project boundaries simplify Kubernetes operations.

---

## 🧾 References

The following resources were used as references while designing and implementing this solution:

* [ArgoCD User Management – Keycloak Integration](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/keycloak/)
* [ArgoCD Role-Based Access Control (RBAC)](https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/)
* [ArgoCD Projects Documentation](https://argo-cd.readthedocs.io/en/stable/user-guide/projects/)
* [Rancher: Configure Keycloak (OIDC)](https://ranchermanager.docs.rancher.com/how-to-guides/new-user-guides/authentication-permissions-and-global-configuration/authentication-config/configure-keycloak-oidc)
* [Rancher: Projects and namespaces](https://ranchermanager.docs.rancher.com/how-to-guides/new-user-guides/manage-clusters/projects-and-namespaces)
* [Kubernetes: Validating Admission Policy](https://kubernetes.io/docs/reference/access-authn-authz/validating-admission-policy/)
* [ArgoCD OIDC Configuration](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/)
* [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/)
* [Keycloak LDAP User Federation](https://www.keycloak.org/docs/latest/server_admin/#_ldap)
* [Keycloak Group Mapper Guide](https://www.keycloak.org/docs/latest/server_admin/#_ldap_mappers)
* [OpenID Connect (OIDC) Core Specification](https://openid.net/specs/openid-connect-core-1_0.html)
* [Kubernetes Role-Based Access Control (RBAC)](https://kubernetes.io/docs/reference/access-authn-authz/rbac/)
* [Kubernetes Namespaces](https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/)


---

# 👤 Author

**Charlmex**

Platform Engineer specializing in:

* Kubernetes
* GitOps
* ArgoCD
* Cloud-native infrastructure
* Platform engineering
* Secure application delivery

## Motivation

A common way to cut cluster sprawl is to run one large cluster and create dev, test and prod as tenants instead of separate clusters. That saves a lot of maintenance, but separate dev clusters were also a safe place to try out new tools, operators and upgrades. This lab tests that trade-off on kind. It shows what Capsule tenants really isolate, what still leaks through cluster-wide resources like CRDs and webhooks, and how vcluster gives experiments a safe place inside a shared cluster.
