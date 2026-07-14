# 🚀 ArgoCD + Keycloak Self-Service Kubernetes Platform

This project demonstrates how to design and implement a **self-service developer platform** using:

- [ArgoCD](https://argo-cd.readthedocs.io/) for GitOps-based application deployment
- [Keycloak](https://www.keycloak.org/) for authentication and group-based RBAC
- [Grafana](https://grafana.com/) for read-only access to cluster observability dashboards

It enables development teams to deploy and manage their applications within Kubernetes **without cluster-admin privileges**, maintaining security, isolation, and auditability.

---

## 🧠 Overview

ArgoCD is integrated with **Keycloak** for SSO authentication (backed by LDAP).  
Access to ArgoCD resources is managed through **Keycloak groups** mapped to ArgoCD **roles and projects**.

Each team — *Data*, *ETL*, *DevOps*, and *Collaboration* — is mapped to:
- A **Keycloak group** (via LDAP)
- A corresponding **ArgoCD project and role**
- Limited permissions according to the principle of least privilege

---

## 🧩 Architecture Diagram (Mermaid)

```mermaid
flowchart TD
    A[Developer Login via LDAP] --> B[Keycloak Realm (OIDC Provider)]
    B --> C[ArgoCD SSO (OIDC Integration)]
    C --> D[ArgoCD RBAC Policy Engine]
    D --> E[ArgoCD Projects]
    E --> F[Team Namespaces in Kubernetes]
    F --> G[Application Deployments (GitOps)]
    E --> H[Grafana (Read-only via Keycloak Group)]



---

## ⚙️ Key Components

| Component              | Purpose                                   |
| ---------------------- | ----------------------------------------- |
| **ArgoCD**             | GitOps engine to manage deployments       |
| **Keycloak**           | Centralized SSO and group-based RBAC      |
| **Grafana**            | Observability and monitoring dashboards   |
| **Velero**             | Backup and restore for cluster management |
| **Rancher (Optional)** | UI management and namespace provisioning  |


## Prerequisites

This assumes you have **ArgoCD**, **Rancher**, and **Keycloak** installed.
Both ArgoCD and Rancher must use the same Keycloak realm and group structure.

### Install ArgoCD
```bash
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

## Install Rancher

Follow the official guide:
[Rancher Install Docs](https://rancher.com/docs/rancher/v2.6/en/installation/)

---

## Install Keycloak

Follow the official guide:
[Keycloak Install Docs](https://www.keycloak.org/docs/latest/server_installation/)


---

## 📦 Example Configuration

### 🧱 ArgoCD Projects and Roles

In this setup, all projects and roles are defined within a **single YAML file** for simplicity and maintainability.

```yaml
# ---------------------------- Data Team Project ----------------------------
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata:
  name: data
  namespace: argocd
spec:
  description: "Data team project"
  sourceRepos:
    - "*"
  destinations:
    - namespace: "*"
      server: https://kubernetes.example.com:6443
  clusterResourceWhitelist:
    - group: apiextensions.k8s.io
      kind: CustomResourceDefinition
    - group: rbac.authorization.k8s.io
      kind: ClusterRole
    - group: rbac.authorization.k8s.io
      kind: ClusterRoleBinding
  namespaceResourceWhitelist:
    - group: "*"
      kind: "*"
  namespaceResourceBlacklist:
    - group: ""
      kind: Namespace
  roles:
    - name: data
      description: "Role for Data team apps"
      policies:
        - p, proj:data:data, applications, get, data/*, allow
        - p, proj:data:data, applications, create, data/*, allow
        - p, proj:data:data, applications, update, data/*, deny
        - p, proj:data:data, applications, delete, data/*, allow
        - p, proj:data:data, applications, sync, data/*, allow
        - p, proj:data:data, applications, override, data/*, allow
---
# ---------------------------- ETL Team Project ----------------------------
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata:
  name: etl
  namespace: argocd
spec:
  description: "ETL team project"
  sourceRepos:
    - "*"
  destinations:
    - namespace: "*"
      server: https://kubernetes.example.com:6443
  clusterResourceWhitelist:
    - group: apiextensions.k8s.io
      kind: CustomResourceDefinition
    - group: rbac.authorization.k8s.io
      kind: ClusterRole
    - group: rbac.authorization.k8s.io
      kind: ClusterRoleBinding
  namespaceResourceWhitelist:
    - group: "*"
      kind: "*"
  namespaceResourceBlacklist:
    - group: ""
      kind: Namespace
  roles:
    - name: etl
      description: "Role for ETL team apps"
      policies:
        - p, proj:etl:etl, applications, get, etl/*, allow
        - p, proj:etl:etl, applications, create, etl/*, allow
        - p, proj:etl:etl, applications, update, etl/*, deny
        - p, proj:etl:etl, applications, delete, etl/*, allow
        - p, proj:etl:etl, applications, sync, etl/*, allow
        - p, proj:etl:etl, applications, override, etl/*, allow
---
# ---------------------------- Collaboration Team Project ----------------------------
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata:
  name: collaboration
  namespace: argocd
spec:
  description: "Collaboration team project"
  sourceRepos:
    - "*"
  destinations:
    - namespace: "*"
      server: https://kubernetes.example.com:6443
  clusterResourceWhitelist:
    - group: apiextensions.k8s.io
      kind: CustomResourceDefinition
    - group: rbac.authorization.k8s.io
      kind: ClusterRole
    - group: rbac.authorization.k8s.io
      kind: ClusterRoleBinding
  namespaceResourceWhitelist:
    - group: "*"
      kind: "*"
  namespaceResourceBlacklist:
    - group: ""
      kind: Namespace
  roles:
    - name: collaboration
      description: "Role for Collaboration team apps"
      policies:
        - p, proj:collaboration:collaboration, applications, get, collaboration/*, allow
        - p, proj:collaboration:collaboration, applications, create, collaboration/*, allow
        - p, proj:collaboration:collaboration, applications, update, collaboration/*, deny
        - p, proj:collaboration:collaboration, applications, delete, collaboration/*, allow
        - p, proj:collaboration:collaboration, applications, sync, collaboration/*, allow
        - p, proj:collaboration:collaboration, applications, override, collaboration/*, allow
---
# ---------------------------- DevOps Team Project ----------------------------
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata:
  name: devops
  namespace: argocd
spec:
  description: "DevOps team project"
  sourceRepos:
    - "*"
  destinations:
    - namespace: "*"
      server: https://kubernetes.example.com:6443
  clusterResourceWhitelist:
    - group: apiextensions.k8s.io
      kind: CustomResourceDefinition
    - group: rbac.authorization.k8s.io
      kind: ClusterRole
    - group: rbac.authorization.k8s.io
      kind: ClusterRoleBinding
  namespaceResourceWhitelist:
    - group: "*"
      kind: "*"
  namespaceResourceBlacklist:
    - group: ""
      kind: Namespace
  roles:
    - name: devops
      description: "Role for DevOps team apps"
      policies:
        - p, proj:devops:devops, applications, get, devops/*, allow
        - p, proj:devops:devops, applications, create, devops/*, allow
        - p, proj:devops:devops, applications, update, devops/*, deny
        - p, proj:devops:devops, applications, delete, devops/*, allow
        - p, proj:devops:devops, applications, sync, devops/*, allow
        - p, proj:devops:devops, applications, override, devops/*, allow
```

### 🧱 ArgoCD Helm Values (Configuration Snippet)

```yaml
applicationSet:
  replicas: 2

configs:
  params:
    server.insecure: true

  repositories:
    private-argo-git-repo:
      name: medic-argo
      password: <REDACTED_TOKEN>
      type: git
      url: https://gitlab.example.com/infrastructure/automation/argocd.git
      username: <REDACTED_USER>

  cm:
    oidc.config: |
      name: Keycloak
      issuer: https://keycloak.example.com/auth/realms/Platform
      clientID: rancher-client
      clientSecret: <REDACTED_SECRET>
      requestedScopes:
        - openid
        - profile
        - email
        - groups
      groupsClaim: groups
      rootCA: |
        -----BEGIN CERTIFICATE-----
        [REDACTED CERTIFICATE DATA]
        -----END CERTIFICATE-----

  rbac:
    policy.csv: |
      # --- General Admin Role ---
      p, role:admin, *, *, *, allow

      # --- Data Role ---
      p, role:data, clusters, get, https://kubernetes.example.com:6443, allow
      p, role:data, clusters, list, https://kubernetes.example.com:6443, allow
      p, role:data, repositories, get, *, allow
      p, role:data, repositories, list, *, allow

      # --- ETL Role ---
      p, role:etl, clusters, get, https://kubernetes.example.com:6443, allow
      p, role:etl, clusters, list, https://kubernetes.example.com:6443, allow
      p, role:etl, repositories, get, *, allow
      p, role:etl, repositories, list, *, allow

      # --- Collaboration Role ---
      p, role:collaboration, clusters, get, https://kubernetes.example.com:6443, allow
      p, role:collaboration, clusters, list, https://kubernetes.example.com:6443, allow
      p, role:collaboration, repositories, get, *, allow
      p, role:collaboration, repositories, list, *, allow

      # --- DevOps Role ---
      p, role:devops, clusters, get, https://kubernetes.example.com:6443, allow
      p, role:devops, clusters, list, https://kubernetes.example.com:6443, allow
      p, role:devops, repositories, get, *, allow
      p, role:devops, repositories, list, *, allow

      # --- Group to Role / Project Mapping ---
      g, /Admin, role:admin
      g, /Users/Data, role:data
      g, /Users/ETL, role:etl
      g, /Users/Devops, role:devops
      g, /Users/Collaboration, role:collaboration
      g, /Users/Data, proj:data:data
      g, /Users/ETL, proj:etl:etl
      g, /Users/Devops, proj:devops:devops
      g, /Users/Collaboration, proj:collaboration:collaboration

controller:
  replicas: 1

global:
  domain: argocd.example.com

redis-ha:
  enabled: true

repoServer:
  replicas: 2

server:
  ingress:
    enabled: true
    ingressClassName: nginx
  metrics:
    enabled: true
  replicas: 2
```

### 🧱 Access Model Summary

| Keycloak Group         | ArgoCD Role     | Permissions                                                        |
| ---------------------- | --------------- | ------------------------------------------------------------------ |
| `/Admin`               | `admin`         | Full control of ArgoCD (all projects, configs, repos, RBAC, TLS)   |
| `/Users/Data`          | `data`          | Manage apps in **Data** project — create/sync/delete apps          |
| `/Users/ETL`           | `etl`           | Manage apps in **ETL** project — create/sync/delete apps           |
| `/Users/Devops`        | `devops`        | Manage apps in **DevOps** project — create/sync/delete apps        |
| `/Users/Collaboration` | `collaboration` | Manage apps in **Collaboration** project — create/sync/delete apps |

⚙️ Each team can deploy independently once its namespace is provisioned in Rancher or via automation.


## 🧠 Lessons Learned

- Centralized access control through Keycloak simplifies user and group management.

- Defining projects and roles together provides clarity and scalability.

- RBAC policies enforce least-privilege principles effectively.

- OIDC groupsClaim is essential for accurate Keycloak-to-ArgoCD mapping.



## 🚀 Future Enhancements

- Automate namespace + project provisioning via ArgoCD ApplicationSets.

- Integrate Backstage for a developer portal experience.

- Introduce Kyverno or OPA for policy enforcement.


## 🧾 References

- [ArgoCD SSO with Keycloak](https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/keycloak/)
- [Keycloak Group Mapper Guide](https://www.keycloak.org/docs/latest/server_admin/#_ldap_mappers)
- [Grafana Auth with Keycloak](https://grafana.com/docs/grafana/latest/setup-grafana/configure-security/configure-authentication/keycloak/)
- [ArgoCD RBAC Documentation](https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/)

