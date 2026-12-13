# 🚀 ArgoCD Self-Service for Multi-Team Kubernetes Environments

[![validate](https://github.com/charlmex/argocd-self-service-platform/actions/workflows/validate.yaml/badge.svg)](https://github.com/charlmex/argocd-self-service-platform/actions/workflows/validate.yaml)

**Let development teams deploy their own apps through ArgoCD, logged in with Keycloak, without giving anyone ArgoCD admin.** Each team's Keycloak group maps to one ArgoCD project that can only read the team's repo and deploy into the team's namespace.

A reference implementation demonstrating how **ArgoCD**, **Keycloak**, and **Kubernetes** can be combined to provide secure self-service application deployments for multiple development teams using GitOps.

## At a glance

| | |
|---|---|
| **What it shows** | SSO (Keycloak OIDC) for ArgoCD, deny-by-default RBAC, and one locked-down AppProject per team: one source repo, one namespace, no cluster-scoped resources, an allow-list of workload kinds |
| **What's in the repo** | ArgoCD config (`argocd-cm`, `argocd-rbac-cm`, four AppProjects), a Keycloak realm export with the team groups and OIDC client, team namespaces, and docs for onboarding a new team |
| **The reasoning** | [Self-service deployments with ArgoCD](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/self-service-deployments-with-argocd.md), [ADR-0002 Keycloak realm design](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0002-keycloak-realm-design.md) and [ADR-0003 Tenant isolation with AppProjects](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/decisions/0003-tenant-isolation-with-argocd-appprojects.md) in the platform engineering handbook |
| **Tested in CI** | Every push logs in to a real ArgoCD through a real Keycloak on kind, as each team, and checks what they can and cannot do ([how](#-continuous-integration)) |
| **See it in a full platform** | [k8s-platform-bootstrap](https://github.com/charlmex/k8s-platform-bootstrap) applies the same model to a running tenant, with SSO checked in CI |

### Quickstart

On a cluster that already runs ArgoCD and Keycloak (full steps in the [Deployment Guide](#-deployment-guide) below):

```bash
# 1. Import manifests/keycloak/realm-export.json into Keycloak
# 2. Set your Keycloak URL in manifests/argocd/argocd-cm.yaml, then:
kubectl -n argocd patch secret argocd-secret \
  --patch='{"stringData": {"oidc.keycloak.clientSecret": "<CLIENT_SECRET>"}}'
kubectl apply -f manifests/argocd/argocd-cm.yaml -f manifests/argocd/argocd-rbac-cm.yaml
kubectl apply -f manifests/namespaces/team-namespaces.yaml -f manifests/argocd/project.yaml
```

---

# 📌 Problem Statement

ArgoCD makes GitOps deployments simple, but in shared Kubernetes environments a common challenge quickly emerges:

* Developers need the ability to deploy and manage their own applications.
* Platform teams must prevent unrestricted access to Kubernetes resources.
* Teams should only see and manage applications they own.
* Authentication should integrate with an existing identity provider.
* Access should be centrally managed and auditable.

Granting every developer administrator privileges in ArgoCD is neither scalable nor secure.

This project demonstrates an approach to solving this challenge using:

* **Keycloak** for identity management
* **OpenID Connect (OIDC)** for authentication
* **ArgoCD Projects** for team boundaries
* **ArgoCD RBAC** for authorization

---

# 💡 Solution Overview

The solution combines enterprise identity management with GitOps workflows to provide controlled self-service deployments.

Each development team receives:

* A dedicated Keycloak group
* A dedicated ArgoCD Project
* Team-specific RBAC permissions
* Application ownership boundaries

Developers authenticate through Keycloak. Their group membership determines:

* Which ArgoCD projects they can access
* Which applications they can manage
* Which actions they are allowed to perform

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
        KC["Keycloak"]
    end

    subgraph GitOps["GitOps Platform"]
        ARGO["ArgoCD"]
        RBAC["ArgoCD RBAC"]
        PROJECTS["ArgoCD Projects"]
    end

    subgraph Kubernetes["Kubernetes Cluster"]
        DATA_NS["Data Namespace"]
        ETL_NS["ETL Namespace"]
        DEVOPS_NS["DevOps Namespace"]
        COLLAB_NS["Collaboration Namespace"]
    end

    DATA --> KC
    ETL --> KC
    DEVOPS --> KC
    COLLAB --> KC

    LDAP -.-> KC

    KC -->|OIDC Authentication| ARGO

    ARGO --> RBAC
    RBAC --> PROJECTS

    PROJECTS --> DATA_NS
    PROJECTS --> ETL_NS
    PROJECTS --> DEVOPS_NS
    PROJECTS --> COLLAB_NS
```

---

# 🔐 Access Control Model

Authentication is handled through Keycloak using OpenID Connect (OIDC).

Authorization is enforced using ArgoCD Projects and RBAC policies.

| Team                    | Keycloak Group         | ArgoCD Project  | Access                            |
| ----------------------- | ---------------------- | --------------- | --------------------------------- |
| Data                    | `/Users/Data`          | `data`          | Manage Data applications          |
| ETL                     | `/Users/ETL`           | `etl`           | Manage ETL applications           |
| DevOps                  | `/Users/Devops`        | `devops`        | Manage DevOps applications        |
| Collaboration           | `/Users/Collaboration` | `collaboration` | Manage Collaboration applications |
| Platform Administrators | `/Admin`               | Administrator   | Full platform administration      |

Each team is restricted to their own application boundaries.

---

# ⚙️ Platform Capabilities

This implementation demonstrates:

* ✅ GitOps-based application delivery
* ✅ Single Sign-On (SSO) with Keycloak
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

It creates an `argocd` realm with:

* The team groups (`/Admin`, `/Users/Data`, `/Users/ETL`, `/Users/Devops`, `/Users/Collaboration`)
* A confidential OIDC client called `argocd`
* A group membership mapper that puts the full group path into a `groups` claim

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

# 4. Create Team Namespaces and ArgoCD Projects

Teams cannot create namespaces themselves, so the platform team creates them first:

```bash
kubectl apply -f manifests/namespaces/team-namespaces.yaml
kubectl apply -f manifests/argocd/project.yaml
```

This creates the `data`, `etl`, `devops` and `collaboration` projects. Each one:

* Accepts a single source repo (`https://github.com/example-org/<team>-apps.git`)
* Deploys to a single namespace (`<team>`)
* Allows no cluster-scoped resources, so a team cannot create ClusterRoles, ClusterRoleBindings, CRDs or Namespaces
* Allows only an explicit list of namespaced workload kinds
* Maps the team's Keycloak group to a `developer` role that can create, update, sync, roll back and delete the team's applications

---

# 5. Validate Access Model

Login to ArgoCD using different team accounts.

Expected behaviour:

| User           | Expected Access          |
| -------------- | ------------------------ |
| Data User      | Only Data applications   |
| ETL User       | Only ETL applications    |
| DevOps User    | Only DevOps applications |
| Platform Admin | Full access              |

Developers can deploy and manage applications without having administrator privileges.

CI checks this table on every push; see [Continuous Integration](#-continuous-integration). To run the same checks on your laptop:

```bash
scripts/kind-up.sh      # kind cluster with Keycloak, ArgoCD and this repo's config
scripts/smoke-test.sh   # log in as each test user and check their access
```

---

# ✅ Continuous Integration

[`.github/workflows/validate.yaml`](.github/workflows/validate.yaml) runs two jobs on every push.

**Static checks** ([`scripts/validate.sh`](scripts/validate.sh)), no cluster needed:

* **kubeconform** validates every manifest against the Kubernetes schemas, and the AppProjects against the ArgoCD CRD schema
* **[`check-access-model.py`](scripts/check-access-model.py)** reads the ArgoCD config, AppProjects, namespaces and Keycloak realm together and fails if they drift apart. For example: a project with more than one repo or namespace, a wildcard, any cluster-scoped kind, a platform guardrail (Role, NetworkPolicy, ResourceQuota...) in a team's allow-list, a group that doesn't exist in Keycloak, a policy that reaches into another project, an RBAC default other than "nothing", or an OIDC client that is public or allows the password grant
* **`argocd admin settings rbac`** parses the global policy and checks that `/Admin` gets admin and team groups get nothing from it (their access comes only from their own project)

**End-to-end test** ([`scripts/kind-up.sh`](scripts/kind-up.sh), [`scripts/smoke-test.sh`](scripts/smoke-test.sh)) on a kind cluster:

1. Installs Keycloak with `realm-export.json` and ArgoCD with `argocd-cm`, `argocd-rbac-cm`, the namespaces and the AppProjects from this repo. Only the hostnames are changed, plus four test users and a password grant on a copy of the realm so the test can get tokens without a browser
2. Gets an ID token from Keycloak for `platform-admin` (/Admin), `data-dev` (/Users/Data), `etl-dev` (/Users/ETL) and `no-group`, and calls the ArgoCD API with it
3. Checks what each user can do: the data team can create, sync and roll back its own apps and nothing else; it cannot see, sync or delete the ETL team's app; `no-group` sees nothing; the admin sees everything
4. Deploys [`ci/fixtures/team-app`](ci/fixtures/team-app) as the data team and waits for it to run
5. Checks the project boundaries: the data project cannot target the `etl` namespace or use any repo but its own, and ArgoCD refuses to sync a ClusterRole or a NetworkPolicy from the data team's repo

---

# 📂 Repository Structure

```
argocd-self-service-platform/

├── README.md
├── .github/workflows/validate.yaml   # CI: static checks + kind end-to-end test
│
├── manifests/
│   ├── argocd/
│   │   ├── argocd-cm.yaml
│   │   ├── argocd-rbac-cm.yaml
│   │   └── project.yaml
│   │
│   ├── keycloak/
│   │   └── realm-export.json
│   │
│   └── namespaces/
│       └── team-namespaces.yaml
│
├── scripts/
│   ├── validate.sh               # static checks
│   ├── check-access-model.py     # cross-file access model rules
│   ├── kind-up.sh                # kind + Keycloak + ArgoCD with this config
│   └── smoke-test.sh             # log in as each team and check access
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
| Keycloak        | Authentication and identity management |
| OIDC            | Single Sign-On integration             |
| ArgoCD Projects | Team isolation                         |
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
* GitOps provides consistency and auditability.
* Clear project boundaries simplify Kubernetes operations.

---

## 🧾 References

The following resources were used as references while designing and implementing this solution:

* [ArgoCD User Management – Keycloak Integration](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/keycloak/)
* [ArgoCD Role-Based Access Control (RBAC)](https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/)
* [ArgoCD Projects Documentation](https://argo-cd.readthedocs.io/en/stable/user-guide/projects/)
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
