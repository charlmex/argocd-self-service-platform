# 🚀 ArgoCD Developer Self-Service Platform

A lightweight Internal Developer Platform (IDP) approach using **ArgoCD, Keycloak, Kubernetes RBAC, and GitOps principles** to enable developer self-service deployments while maintaining security, governance, and operational control.

---

# 📌 Problem Statement

As Kubernetes adoption grows within engineering teams, developers need faster and safer ways to deploy applications without depending on the platform team for every change.

However, providing direct Kubernetes access introduces challenges:

* Excessive permissions
* Risk of accidental cluster changes
* Inconsistent deployment practices
* Limited visibility and auditability
* Increased operational workload for platform teams

Building a full Internal Developer Platform (IDP) requires significant investment and organizational maturity.

This project explores an incremental approach:

> Enable developer self-service capabilities through ArgoCD while maintaining centralized governance and security controls.

---

# 💡 Solution Overview

This platform provides developers with self-service application management through:

* **ArgoCD** for GitOps-based application delivery
* **Keycloak** for centralized authentication and identity management
* **OIDC integration** for SSO authentication
* **ArgoCD Projects and RBAC** for authorization boundaries
* **Kubernetes namespaces** for workload isolation
* **Grafana access** for application and platform visibility

Developers can deploy and manage applications without requiring Kubernetes administrator privileges.

---

# 🏗️ Architecture

```mermaid
flowchart LR

Developer[Developer]

LDAP[Enterprise LDAP]

Keycloak[Keycloak Identity Provider]

ArgoCD[ArgoCD GitOps Platform]

RBAC[ArgoCD RBAC Engine]

Projects[ArgoCD Projects]

Namespaces[Kubernetes Namespaces]

Apps[Application Deployments]

Grafana[Grafana Dashboards]


Developer --> Keycloak

LDAP --> Keycloak

Keycloak --> ArgoCD

ArgoCD --> RBAC

RBAC --> Projects

Projects --> Namespaces

Namespaces --> Apps

Keycloak --> Grafana
```

---

# 🔐 Access Control Model

The platform uses identity groups to map users into controlled ArgoCD roles.

Each engineering team receives:

* A Keycloak group
* An ArgoCD role
* An ArgoCD project
* Scoped application permissions

Example:

| Team            | Identity Group         | ArgoCD Project | Permissions                       |
| --------------- | ---------------------- | -------------- | --------------------------------- |
| Data            | `/Users/Data`          | data           | Manage Data applications          |
| ETL             | `/Users/ETL`           | etl            | Manage ETL applications           |
| DevOps          | `/Users/Devops`        | devops         | Manage DevOps applications        |
| Collaboration   | `/Users/Collaboration` | collaboration  | Manage Collaboration applications |
| Platform Admins | `/Admin`               | admin          | Full platform access              |

---

# 🧩 Components

| Component          | Purpose                                |
| ------------------ | -------------------------------------- |
| ArgoCD             | GitOps continuous delivery platform    |
| Keycloak           | Identity provider and group management |
| OIDC               | Authentication integration             |
| ArgoCD Projects    | Application isolation and governance   |
| ArgoCD RBAC        | Authorization control                  |
| Kubernetes         | Application execution platform         |
| Grafana            | Read-only observability access         |
| Rancher (Optional) | Cluster and namespace management       |

---

# 📂 Repository Structure

```text
argocd-self-service-platform/

├── README.md
│
├── architecture/
│   └── diagrams
│
├── manifests/
│   │
│   ├── argocd/
│   │   ├── project.yaml
│   │   └── values.yaml
│   │
│   └── keycloak/
│       └── realm-export.json
│
├── docs/
│   ├── access-model.md
│   ├── onboarding.md
│   └── design-decisions.md
│
└── examples/
    └── sample-application/
```

---

# ⚙️ Installation Overview

## Prerequisites

The following components should already be available:

* Kubernetes cluster
* ArgoCD installation
* Keycloak instance
* LDAP identity source (optional)
* Ingress controller
* Git repository containing applications

---

# Install ArgoCD

Example installation:

```bash
kubectl create namespace argocd

kubectl apply \
-n argocd \
-f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

---

# Configure Identity Provider

ArgoCD is configured with Keycloak through OIDC.

Example:

```yaml
oidc.config: |
  name: Keycloak
  issuer: https://keycloak.example.com/realms/platform
  clientID: argocd
  requestedScopes:
    - openid
    - profile
    - email
    - groups
```

Users authenticate through Keycloak and their group memberships determine their ArgoCD permissions.

---

# ArgoCD Project Model

Each team receives an isolated ArgoCD project.

Example:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AppProject

metadata:
  name: data
  namespace: argocd

spec:

  description: Data team applications

  sourceRepos:
    - "*"

  destinations:

    - namespace: data
      server: https://kubernetes.example.com
```

---

# RBAC Model

Example authorization flow:

```text
User

↓

Keycloak Group

↓

OIDC Groups Claim

↓

ArgoCD Role

↓

ArgoCD Project

↓

Kubernetes Namespace

↓

Application Deployment
```

This ensures:

* Developers manage their own applications
* Teams cannot access unrelated workloads
* Cluster administration remains controlled

---

# 🧠 Design Decisions

## Why ArgoCD?

ArgoCD provides:

* Declarative deployments
* Git-based audit history
* Kubernetes-native workflows
* Automated synchronization

---

## Why Keycloak?

Keycloak was selected because:

* It integrates with existing identity providers
* Supports OIDC authentication
* Provides group-based authorization
* Separates identity management from Kubernetes

---

## Why not provide Kubernetes access directly?

Direct Kubernetes access exposes developers to:

* Cluster-level resources
* Security risks
* Configuration drift

Instead, developers interact with the application delivery layer.

---

# 🚀 Evolution Towards a Full IDP

This project represents an incremental approach toward a complete Internal Developer Platform.

Possible evolution:

```text
Phase 1

ArgoCD + RBAC Self-Service

        ↓

Phase 2

Automated Namespace Provisioning

        ↓

Phase 3

Application Templates

        ↓

Phase 4

Developer Portal

(Backstage / Custom Portal)
```

---

# 🔒 Security Principles

The platform follows:

✅ Least privilege access
✅ Separation of duties
✅ Identity-based authorization
✅ Git-based audit trails
✅ Controlled deployment boundaries
✅ No direct cluster administration for developers

---

# 🧪 Future Improvements

Planned enhancements:

* Automated namespace provisioning
* ApplicationSet-based onboarding
* Backstage developer portal integration
* Kyverno policy enforcement
* Automated application templates
* Self-service environment creation

---

# 📚 Lessons Learned

* Self-service does not require a complete IDP from day one.
* GitOps provides a strong foundation for developer autonomy.
* Identity integration is critical for scalable platform access.
* RBAC design should reflect team ownership boundaries.
* Platform engineering is about enabling teams while maintaining operational safety.

---
# 📚 References

- [ArgoCD SSO with Keycloak](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/keycloak/)
- [Keycloak Group Mapper Guide](https://www.keycloak.org/docs/latest/server_admin/#_ldap_mappers)
- [Grafana Authentication with Keycloak](https://grafana.com/docs/grafana/latest/setup-grafana/configure-security/configure-authentication/keycloak/)
- [ArgoCD RBAC Documentation](https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/)
---

# Author

**Charlmex**

Platform Engineer focused on:

* Kubernetes platforms
* GitOps
* Cloud-native infrastructure
* Secure automation
* Healthcare technology platforms

---

