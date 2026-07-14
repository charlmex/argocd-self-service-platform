# 🚀 ArgoCD Self-Service for Multi-Team Kubernetes Environments

A reference implementation demonstrating how **ArgoCD**, **Keycloak**, and **Kubernetes** can be combined to provide secure self-service application deployments for multiple development teams using GitOps.

The objective is to enable development teams to deploy and manage their own applications without granting unrestricted ArgoCD administrator access, while maintaining centralized authentication, authorization, and governance.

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
        LDAP["Enterprise Identity / LDAP"]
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

    LDAP --> KC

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

The repository contains a Keycloak realm export:

```
manifests/keycloak/realm-export.json
```

The realm configuration contains:

* Groups
* Roles
* OIDC client configuration
* User mappings

Import the realm configuration into Keycloak.

Example:

```bash
kubectl create namespace keycloak

kubectl create configmap argocd-realm \
--from-file=manifests/keycloak/realm-export.json \
-n keycloak
```

Create users and assign them to groups:

```
/Users/Data
/Users/ETL
/Users/Devops
/Users/Collaboration
```

---

# 3. Configure ArgoCD OIDC Authentication

The ArgoCD configuration is located at:

```
manifests/argocd/values.yaml
```

This contains:

* OIDC provider configuration
* Keycloak integration
* Group claims
* RBAC mappings

Apply the configuration:

```bash
kubectl apply -f manifests/argocd/values.yaml
```

---

# 4. Create ArgoCD Projects

Apply the team project definitions:

```bash
kubectl apply -f manifests/argocd/project.yaml
```

This creates:

```
data
etl
devops
collaboration
```

Each project represents a team ownership boundary.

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

---

# 📂 Repository Structure

```
argocd-self-service-platform/

├── README.md
│
├── manifests/
│   ├── argocd/
│   │   ├── project.yaml
│   │   └── values.yaml
│   │
│   └── keycloak/
│       └── realm-export.json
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
