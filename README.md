# 🚀 ArgoCD Self-Service for Multi-Team Kubernetes Environments

A reference implementation demonstrating how **ArgoCD**, **Keycloak**, and **Kubernetes** can be combined to provide secure, self-service application deployments for multiple development teams using GitOps.

The objective is to enable development teams to deploy and manage their own applications without granting unrestricted ArgoCD administrator access, while maintaining centralized authentication, authorization, and governance.

---

# 📌 Problem Statement

ArgoCD makes GitOps deployments simple, but in shared Kubernetes environments a common challenge quickly emerges:

* Developers need the ability to deploy and manage their own applications.
* Platform teams must prevent unrestricted access to the Kubernetes cluster.
* Teams should only see and manage their own applications.
* Authentication should integrate with the organization's existing identity provider.
* Access should be auditable and centrally managed.

Granting every developer administrator privileges in ArgoCD is neither scalable nor secure.

This project demonstrates one approach to solving that problem using **Keycloak**, **OIDC**, **ArgoCD Projects**, and **Role-Based Access Control (RBAC)**.

---

# 💡 Solution Overview

The solution combines identity management with GitOps to provide secure self-service deployments.

Each development team receives:

* A Keycloak group
* A dedicated ArgoCD Project
* Team-specific RBAC policies
* Isolated Kubernetes namespaces

Developers authenticate using their corporate identity through Keycloak. Their group membership determines which ArgoCD Project they can access and which applications they are allowed to manage.

Platform administrators retain control over cluster-wide resources while development teams independently manage their own workloads.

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

    subgraph Identity["Identity & Authentication"]
        LDAP["LDAP / Enterprise Identity"]
        KC["Keycloak"]
    end

    subgraph GitOps["GitOps Platform"]
        ARGO["ArgoCD"]
        RBAC["RBAC Policies"]
        PROJECTS["ArgoCD Projects"]
    end

    subgraph Cluster["Kubernetes Cluster"]
        NS1["Data Namespace"]
        NS2["ETL Namespace"]
        NS3["DevOps Namespace"]
        NS4["Collaboration Namespace"]
    end

    DATA --> KC
    ETL --> KC
    DEVOPS --> KC
    COLLAB --> KC

    LDAP --> KC

    KC -->|OIDC| ARGO

    ARGO --> RBAC

    RBAC --> PROJECTS

    PROJECTS --> NS1
    PROJECTS --> NS2
    PROJECTS --> NS3
    PROJECTS --> NS4
```

---

# 🔐 Access Control Model

Authentication is performed through Keycloak using OpenID Connect (OIDC).

Authorization is enforced through ArgoCD RBAC and ArgoCD Projects.

| Team                    | Keycloak Group         | ArgoCD Project  | Access                            |
| ----------------------- | ---------------------- | --------------- | --------------------------------- |
| Data                    | `/Users/Data`          | `data`          | Manage Data applications          |
| ETL                     | `/Users/ETL`           | `etl`           | Manage ETL applications           |
| DevOps                  | `/Users/Devops`        | `devops`        | Manage DevOps applications        |
| Collaboration           | `/Users/Collaboration` | `collaboration` | Manage Collaboration applications |
| Platform Administrators | `/Admin`               | Administrator   | Full platform administration      |

Each team's permissions are restricted to their own project and application resources.

---

# ⚙️ Platform Capabilities

This implementation demonstrates:

* ✅ GitOps-based application delivery
* ✅ Single Sign-On (SSO) with Keycloak
* ✅ OIDC authentication
* ✅ Team-based access control
* ✅ ArgoCD Project isolation
* ✅ Role-Based Access Control (RBAC)
* ✅ Namespace isolation
* ✅ Centralized identity management
* ✅ Git-based deployment auditing
* ✅ Multi-team application management

---

# 📂 Repository Structure

```text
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
    ├── access-model.md
    ├── onboarding.md
    └── design-decisions.md
```

---

# 🧩 Components

| Component       | Purpose                                |
| --------------- | -------------------------------------- |
| ArgoCD          | GitOps application deployment          |
| Keycloak        | Authentication and identity management |
| OIDC            | Single Sign-On integration             |
| ArgoCD Projects | Team isolation                         |
| ArgoCD RBAC     | Authorization and permissions          |
| Kubernetes      | Application runtime                    |
| Git Repository  | Source of truth for deployments        |

---

# ⚖️ Security Principles

The platform follows several core security principles:

* Least privilege access
* Separation of duties
* Team isolation
* Identity-based authorization
* Centralized authentication
* Git-based audit trail
* Controlled deployment boundaries

Platform administrators manage the platform.

Development teams manage only their own applications.

---

# 🧠 Design Decisions

The architecture is intentionally designed around several principles:

### Centralized Identity

Authentication is delegated to Keycloak to simplify user lifecycle management and integrate with existing enterprise identity providers.

### Project Isolation

Each team receives a dedicated ArgoCD Project, providing logical boundaries between application ownership and deployment permissions.

### GitOps as the Deployment Model

All deployments originate from Git repositories, providing version control, auditability, and repeatable deployments.

### No Direct Cluster Administration

Developers interact with ArgoCD rather than Kubernetes directly, reducing operational risk while preserving deployment autonomy.

Additional implementation details are available in:

* `docs/design-decisions.md`
* `docs/access-model.md`
* `docs/onboarding.md`

---

# 🚀 Getting Started

This repository provides a reference implementation.

The manifests included demonstrate how to configure:

* ArgoCD Projects
* Team RBAC
* Keycloak realm configuration
* OIDC authentication
* Group-to-role mappings

Adapt the configuration to your own Kubernetes environment, identity provider, and organizational structure.

---

# 📚 Lessons Learned

Building secure self-service platforms requires balancing developer autonomy with operational governance.

Some key takeaways from this implementation include:

* Identity should be centralized.
* Authorization should be based on team ownership.
* Developers should manage applications, not platform infrastructure.
* GitOps provides both operational consistency and deployment auditability.
* Well-defined project boundaries simplify multi-team Kubernetes operations.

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
