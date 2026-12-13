# 🔐 ArgoCD Access Model

## Overview

The ArgoCD self-service platform uses identity-based access control to provide developers with controlled application management capabilities while maintaining platform security and governance.

Access is managed through:

* Keycloak groups, in one realm (`platform`) shared by ArgoCD and Rancher
* OIDC authentication
* Rancher Projects, where teams create their namespaces
* ArgoCD RBAC
* ArgoCD Projects, which deploy into those namespaces
* A namespace admission policy that ties the two together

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

OIDC Authentication (rancher client: groups by name; argocd client: groups by path)

↓                                   ↓

Rancher Project                     ArgoCD RBAC → ArgoCD Project

↓                                   ↓

1. Team creates the namespace  →    2. Team deploys into it
   (quota and limits from the
    project, Pod Security
    baseline or restricted)
```

ArgoCD cannot create the namespace in step 2. Until the team has done step 1, the deploy fails.

---

# Team Access Model

Each team receives:

* A Keycloak group
* An ArgoCD role
* An ArgoCD Project
* Scoped application permissions

Example:

| Team            | Keycloak Group         | Rancher Project   | Namespaces                         | ArgoCD Project | Scope                      |
| --------------- | ---------------------- | ----------------- | ---------------------------------- | -------------- | -------------------------- |
| Data            | `/Users/Data`          | p-data            | `data`, `data-*`                   | data           | Data applications          |
| ETL             | `/Users/ETL`           | p-etl             | `etl`, `etl-*`                     | etl            | ETL applications           |
| DevOps          | `/Users/Devops`        | p-devops          | `devops`, `devops-*`               | devops         | DevOps applications        |
| Collaboration   | `/Users/Collaboration` | p-collaboration   | `collaboration`, `collaboration-*` | collaboration  | Collaboration applications |
| Platform Admins | `/Admin`               | all (admin)       | any                                | all (role:admin) | Full platform access     |

In Rancher each team group has the `namespace-self-service` role in its own project: create namespaces there, set their Pod Security level, and read everything in the project.

---

# Authorization Principles

## Least Privilege

Users receive only the permissions required for their responsibilities.

Developers can, in their own Rancher project:

* Create, label and delete namespaces named `<team>` or `<team>-*`
* Choose Pod Security `baseline` or `restricted` for them
* View the workloads, logs and events in them

Developers can, within their own ArgoCD project:

* Create, update and delete applications
* Sync and roll back deployments
* Run resource actions such as restarting a Deployment
* Delete Pods and read Pod logs

Developers cannot:

* Use any Git repository other than their team's
* Deploy to any namespace other than their team's
* Have ArgoCD create a namespace, even with `CreateNamespace=true`
* Create namespaces in another team's Rancher project, outside a project, or with privileged Pod Security
* Create or change workloads through Rancher (that is ArgoCD's job)
* Create cluster-scoped resources (ClusterRoles, ClusterRoleBindings, CRDs, Namespaces) through ArgoCD
* Create Roles, RoleBindings, ResourceQuotas, LimitRanges or NetworkPolicies
* Access unrelated team applications
* Manage platform components

Users who log in without a recognised group get no access at all: nothing in ArgoCD (`policy.default` is empty), and no Rancher login (Rancher's auth runs in `restricted` mode).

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
    - namespace: data-*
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
