# 🚀 Developer Onboarding Workflow

## Overview

This document describes how a development team is onboarded onto the self-service platform, and what the team does itself afterwards.

The onboarding process enables teams to create their own namespaces in Rancher and deploy Kubernetes applications through ArgoCD, without requiring direct cluster administration access. The platform team sets up the boundaries once; it does not create namespaces.

---

# Onboarding Flow

```text
Team Request

↓

Identity Group Creation                    (platform team)

↓

Rancher Project + ArgoCD Project Creation  (platform team, one pull request)

↓

Namespace Creation in Rancher              (the team, whenever it needs one)

↓

Repository Configuration                   (the team)

↓

Application Deployment

```

---

# Step 1: Create Identity Group

A platform administrator creates a Keycloak group for the team.

Example:

```text
/Users/Payments
```

Users are added to the appropriate group based on their team membership.

---

# Step 2: Create ArgoCD Project

A dedicated ArgoCD Project and a Rancher Project of the same name are created, in one pull request.

Example:

```yaml
# manifests/argocd/project.yaml
metadata:
  name: payments
spec:
  destinations:
    - namespace: payments
      server: https://kubernetes.default.svc
    - namespace: payments-*
      server: https://kubernetes.default.svc
---
# manifests/rancher/projects.yaml
metadata:
  name: p-payments
  namespace: local
spec:
  displayName: payments
---
# manifests/rancher/project-role-bindings.yaml
projectName: local:p-payments
roleTemplateName: namespace-self-service
groupPrincipalName: keycloakoidc_group://Payments
```

and `'local:p-payments': 'payments'` is added to `teams` in `manifests/policies/team-namespaces.yaml`.

The ArgoCD project defines:

* Allowed repositories
* Allowed namespaces (the ones the team can create in Rancher)
* Allowed Kubernetes resources
* Team permissions

The Rancher project defines:

* Who may create namespaces in it (the team's Keycloak group)
* The quota shared by its namespaces, and the default quota and container limits of each one

---

# Step 3: The Team Creates Its Namespaces

A team member logs in to Rancher with their Keycloak account, opens project `payments`, and creates the namespaces they need, choosing a Pod Security level (`baseline` or `restricted`).

Example:

```text
payments
payments-dev
payments-reports
```

Rancher adds the project's ResourceQuota and LimitRange to each one. The admission policy refuses names without the `payments` prefix, and `payments-*` names anywhere but in this project.

ArgoCD cannot do this step. If the team deploys first, the sync fails until the namespace exists. That is the point: a namespace is a deliberate act by its owner, not a side effect of a deploy, and there is no ticket for the platform team.

---

# Step 4: Configure Application Repository

The development team creates an application repository containing Kubernetes manifests or Helm charts.

Example:

```text
application-repository

├── helm/
├── values.yaml
└── manifests/
```

---

# Step 5: Deploy Through ArgoCD

The developer creates an ArgoCD Application.

Example workflow:

```text
Developer commits code

↓

CI pipeline builds image

↓

Manifest updated in Git

↓

ArgoCD detects change

↓

Application deployed to Kubernetes
```

---

# Developer Experience

Developers interact with:

* Git repositories
* Rancher, to create namespaces and look at their workloads
* ArgoCD UI/API, to deploy
* Application dashboards

Developers do not require:

* kubeconfig access
* cluster-admin permissions
* direct Kubernetes API access

---

# Future Improvements

Possible improvements:

* Application templates
* Developer portal integration
* Automated project creation
* Environment provisioning workflows
