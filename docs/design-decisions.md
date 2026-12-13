# 🧠 Platform Design Decisions

## Overview

This document explains the main architectural decisions behind the ArgoCD self-service platform.

The goal was to provide developer autonomy while maintaining security, governance, and operational simplicity.

---

# Decision 1: Use GitOps as the Deployment Model

## Context

Traditional deployment approaches often require developers to access Kubernetes directly or depend heavily on platform teams.

## Decision

Use ArgoCD as the application delivery layer.

## Reasoning

GitOps provides:

* Declarative infrastructure
* Version-controlled deployments
* Audit history
* Automated synchronization
* Easier rollback

---

# Decision 2: Use Keycloak for Identity Management

## Context

User management directly inside ArgoCD does not scale well.

## Decision

Integrate ArgoCD with Keycloak using OIDC.

## Reasoning

Benefits:

* Centralized authentication
* Existing identity integration
* Group-based authorization
* Easier user lifecycle management

---

# Decision 3: Use ArgoCD Projects for Isolation

## Context

Multiple teams share the same Kubernetes platform.

## Decision

Create separate ArgoCD Projects for each team.

## Reasoning

Projects provide:

* Application ownership boundaries
* Repository restrictions
* Namespace restrictions
* Controlled permissions

---

# Decision 4: Avoid Direct Kubernetes Access

## Context

Giving every developer Kubernetes access increases operational risk.

## Decision

Developers interact through ArgoCD instead.

## Benefits

This reduces:

* Accidental cluster changes
* Excessive privileges
* Security exposure

The platform team maintains control over:

* Cluster configuration
* Security policies
* Infrastructure components

---

# Decision 5: Incremental IDP Adoption

## Context

Building a complete Internal Developer Platform requires significant investment.

## Decision

Start with GitOps self-service capabilities.

Evolution path:

```text
ArgoCD Self-Service

↓

Namespace Self-Service in Rancher (done, Decision 6)

↓

Application Templates

↓

Developer Portal

↓

Complete Internal Developer Platform
```

---

# Decision 6: Teams Create Namespaces in Rancher, ArgoCD Never Does

## Context

Each AppProject has no cluster-scoped resources, so a team's ArgoCD project cannot create the namespace it deploys to. Something else has to. The two obvious answers both hurt: the platform team creating every namespace turns each new namespace into a ticket, and letting ArgoCD create them (`CreateNamespace=true` plus `Namespace` in the allow-list) lets any team create any namespace with any labels, Pod Security included, as a side effect of a sync.

## Decision

Teams create their own namespaces, in Rancher, inside a Rancher project that mirrors their AppProject. Rancher and ArgoCD log in through the same Keycloak realm and match the same groups, so one group membership grants both. ArgoCD can never create a namespace, enforced by a `ValidatingAdmissionPolicy`, and the AppProject's destinations (`<team>`, `<team>-*`) only match namespaces the policy lets exist in that team's Rancher project.

## Reasoning

* Creating a namespace stays a deliberate act by the team that owns it, not a side effect of a deploy, and needs no ticket.
* The Rancher project is the platform-owned boundary around the team's namespaces: every new namespace gets the project's quota and default limits, so teams never write ResourceQuotas or LimitRanges.
* Teams choose their Pod Security level, but only `baseline` or `restricted`.
* The admission policy runs in the API server for everyone, so the naming and ownership rules hold whether the namespace comes from Rancher's UI, kubectl or a controller.

## Trade-offs

* Rancher is one more system to run and upgrade. On a kind cluster it is heavy enough that its CI test runs as a separate workflow.
* Rancher matches Keycloak groups by name, ArgoCD by path, so group names must be unique across the realm.
* A team's first deploy fails until the namespace exists. That is intended, and the sync error says what to do.

The longer argument is in the handbook: [Namespace-first self-service](https://github.com/charlmex/platform-engineering-handbook/blob/main/docs/architecture/namespace-first-self-service.md).

---

# Lessons Learned

## Identity is the foundation

A scalable platform requires a reliable identity model.

## Self-service requires boundaries

Developer autonomy works best when combined with clear ownership boundaries.

## Platforms evolve gradually

A complete IDP does not need to be built on day one. Incremental improvements can deliver value early.

---

# Future Considerations

Potential next steps:

* Backstage integration
* Automated golden paths
* Policy as Code with Kyverno
* Environment lifecycle automation
* Service catalog integration
