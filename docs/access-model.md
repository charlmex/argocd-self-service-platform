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
| Platform Admins | `/Admin`               | all (role:admin) | Full platform access     |

---

# Authorization Principles

## Least Privilege

Users receive only the permissions required for their responsibilities.

Developers can, within their own project:

* Create, update and delete applications
* Sync and roll back deployments
* Run resource actions such as restarting a Deployment
* Delete Pods and read Pod logs

Developers cannot:

* Use any Git repository other than their team's
* Deploy to any namespace other than their team's
* Create cluster-scoped resources (ClusterRoles, ClusterRoleBindings, CRDs, Namespaces)
* Create Roles, RoleBindings, ResourceQuotas, LimitRanges or NetworkPolicies
* Access unrelated team applications
* Manage platform components

Users who log in without a recognised group get no access at all (`policy.default` is empty).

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
  sourceRepos:
    - https://github.com/example-org/data-apps.git
  destinations:
    - namespace: data
      server: https://kubernetes.default.svc
  clusterResourceWhitelist: []
  roles:
    - name: developer
      groups:
        - /Users/Data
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
