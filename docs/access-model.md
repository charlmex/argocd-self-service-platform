# 🔐 ArgoCD Access Model

## Overview

The ArgoCD self-service platform uses identity-based access control to provide developers with controlled application management capabilities while maintaining platform security and governance.

Access is managed through:

* Keycloak groups
* OIDC authentication
* ArgoCD RBAC
* ArgoCD Projects
* Kubernetes namespaces

The goal is to allow teams to manage their own applications without requiring direct Kubernetes cluster access.

---

# Access Flow

```text
User

↓

Enterprise Identity Provider (LDAP)

↓

Keycloak Groups

↓

OIDC Authentication

↓

ArgoCD RBAC

↓

ArgoCD Project

↓

Kubernetes Namespace

↓

Application Deployment
```

---

# Team Access Model

Each team receives:

* A Keycloak group
* An ArgoCD role
* An ArgoCD Project
* Scoped application permissions

Example:

| Team            | Keycloak Group         | ArgoCD Project | Scope                      |
| --------------- | ---------------------- | -------------- | -------------------------- |
| Data            | `/Users/Data`          | data           | Data applications          |
| ETL             | `/Users/ETL`           | etl            | ETL applications           |
| DevOps          | `/Users/Devops`        | devops         | DevOps applications        |
| Collaboration   | `/Users/Collaboration` | collaboration  | Collaboration applications |
| Platform Admins | `/Admin`               | admin          | Full platform access       |

---

# Authorization Principles

## Least Privilege

Users receive only the permissions required for their responsibilities.

Developers can:

* Create applications
* Synchronize deployments
* Update application configuration
* Delete applications within their assigned project

Developers cannot:

* Modify cluster configuration
* Access unrelated team applications
* Manage platform components

---

# Why Use ArgoCD Projects?

ArgoCD Projects provide boundaries for:

* Application ownership
* Repository restrictions
* Destination namespaces
* Resource permissions

Example:

```yaml
spec:
  destinations:
    - namespace: data
      server: https://kubernetes.example.com
```

This ensures applications remain within approved boundaries.

---

# Benefits

This access model provides:

✅ Developer autonomy
✅ Centralized identity management
✅ Auditability through Git history
✅ Separation of responsibilities
✅ Reduced platform team workload
