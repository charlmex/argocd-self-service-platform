#!/usr/bin/env python3
"""Check that the ArgoCD config, the AppProjects, the team namespaces and the
Keycloak realm agree with each other and with the access model in
docs/access-model.md.

kubeconform checks each file on its own. This checks what only shows up when
the files are read together: a group named in an AppProject that does not
exist in Keycloak, a project that can deploy into another team's namespace,
an RBAC default that hands out read-only access, and so on.

Run from anywhere: scripts/check-access-model.py
Needs: python3 with PyYAML
"""
import json
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
M = ROOT / "manifests"

IN_CLUSTER = "https://kubernetes.default.svc"
# Kinds a team must not manage itself: these are the platform's guardrails.
PLATFORM_OWNED = {"Role", "RoleBinding", "ResourceQuota", "LimitRange", "NetworkPolicy"}
# What a team developer may do to its own applications, and nothing more.
DEV_ACTIONS = {"get", "create", "update", "delete", "sync", "rollback", "action/*", "delete/*/Pod/*/*"}

errors = []


def fail(msg):
    errors.append(msg)


def load_all(path):
    with open(path) as f:
        return [d for d in yaml.safe_load_all(f) if d]


def by_kind(docs, kind):
    return [d for d in docs if d.get("kind") == kind]


def group_paths(groups):
    for g in groups:
        yield g["path"]
        yield from group_paths(g.get("subGroups", []))


realm = json.loads((M / "keycloak/realm-export.json").read_text())
realm_groups = set(group_paths(realm.get("groups", [])))
clients = {c["clientId"]: c for c in realm.get("clients", [])}

argocd_cm = load_all(M / "argocd/argocd-cm.yaml")[0]
rbac_cm = load_all(M / "argocd/argocd-rbac-cm.yaml")[0]
projects = by_kind(load_all(M / "argocd/project.yaml"), "AppProject")
namespaces = {n["metadata"]["name"]: n for n in by_kind(load_all(M / "namespaces/team-namespaces.yaml"), "Namespace")}

# --- Keycloak realm --------------------------------------------------------
if realm.get("registrationAllowed"):
    fail("realm: self-registration is on; anyone could create an account")
if realm.get("sslRequired") not in ("external", "all"):
    fail(f"realm: sslRequired is {realm.get('sslRequired')!r}, want 'external' or 'all'")
if "users" in realm:
    fail("realm: the export contains users; users are created per environment, not kept in git")

# --- argocd-cm: OIDC -------------------------------------------------------
cm = argocd_cm["data"]
url = cm["url"].rstrip("/")
oidc = yaml.safe_load(cm["oidc.config"])
m = re.fullmatch(r"https?://[^/]+/realms/([^/]+)", oidc["issuer"])
if not m:
    fail(f"argocd-cm: issuer {oidc['issuer']!r} is not a Keycloak realm URL")
elif m.group(1) != realm["realm"]:
    fail(f"argocd-cm: issuer points at realm {m.group(1)!r}, the export is realm {realm['realm']!r}")
if not str(oidc.get("clientSecret", "")).startswith("$"):
    fail("argocd-cm: clientSecret is inline; it must be a $reference to argocd-secret")

client = clients.get(oidc["clientID"])
if client is None:
    fail(f"argocd-cm: clientID {oidc['clientID']!r} is not a client in the realm export")
else:
    if client.get("publicClient", False):
        fail("realm: the argocd client is public; it must be confidential")
    if client.get("implicitFlowEnabled") or client.get("directAccessGrantsEnabled"):
        fail("realm: the argocd client allows the implicit or password grant; it should only use the code flow")
    if f"{url}/auth/callback" not in client.get("redirectUris", []):
        fail(f"realm: the argocd client has no redirect URI {url}/auth/callback (argocd-cm url)")
    mappers = [p for p in client.get("protocolMappers", []) if p["protocolMapper"] == "oidc-group-membership-mapper"]
    if not mappers:
        fail("realm: the argocd client has no group membership mapper, so no groups claim")
    for p in mappers:
        c = p["config"]
        if c.get("claim.name") != "groups":
            fail(f"realm: group mapper writes claim {c.get('claim.name')!r}, ArgoCD reads 'groups'")
        if c.get("full.path") != "true":
            fail("realm: group mapper must use the full path (/Users/Data), which is what RBAC matches on")
        if c.get("id.token.claim") != "true":
            fail("realm: groups claim must be in the ID token, which is what ArgoCD reads")

# --- argocd-rbac-cm --------------------------------------------------------
rbac = rbac_cm["data"]
if rbac.get("policy.default", "") != "":
    fail(f"argocd-rbac-cm: policy.default is {rbac['policy.default']!r}; logged-in users with no group must get nothing")
if "groups" not in rbac.get("scopes", ""):
    fail("argocd-rbac-cm: scopes must include groups")
for line in rbac.get("policy.csv", "").splitlines():
    line = line.strip()
    if not line or line.startswith("#"):
        continue
    parts = [p.strip() for p in line.split(",")]
    if parts[0] == "g":
        if parts[1] not in realm_groups:
            fail(f"argocd-rbac-cm: group {parts[1]!r} does not exist in the realm")
    elif parts[0] == "p":
        # Team access belongs in the AppProject roles, not in the global policy.
        fail(f"argocd-rbac-cm: global policy line {line!r}; team permissions go in the AppProject roles")

# --- AppProjects -----------------------------------------------------------
seen_repos, seen_groups = {}, {}
for p in projects:
    name = p["metadata"]["name"]
    spec = p["spec"]
    where = f"AppProject {name}"

    if p["metadata"].get("namespace") != "argocd":
        fail(f"{where}: must be in the argocd namespace")
    if "resources-finalizer.argocd.argoproj.io" not in p["metadata"].get("finalizers", []):
        fail(f"{where}: missing the resources finalizer")

    repos = spec.get("sourceRepos", [])
    if len(repos) != 1 or "*" in repos[0]:
        fail(f"{where}: sourceRepos must be exactly one repo, no wildcards (got {repos})")
    for r in repos:
        if r in seen_repos:
            fail(f"{where}: source repo {r} is also used by project {seen_repos[r]}")
        seen_repos[r] = name

    dests = spec.get("destinations", [])
    if dests != [{"namespace": name, "server": IN_CLUSTER}]:
        fail(f"{where}: destinations must be only namespace {name!r} on {IN_CLUSTER} (got {dests})")
    if name not in namespaces:
        fail(f"{where}: no Namespace {name!r} in manifests/namespaces/team-namespaces.yaml")

    if spec.get("clusterResourceWhitelist") != []:
        fail(f"{where}: clusterResourceWhitelist must be an empty list")
    if spec.get("clusterResourceBlacklist") or spec.get("namespaceResourceBlacklist"):
        fail(f"{where}: use allow-lists, not deny-lists")
    allowed = spec.get("namespaceResourceWhitelist")
    if not allowed:
        fail(f"{where}: namespaceResourceWhitelist must be an explicit list")
    for k in allowed or []:
        if k.get("kind") == "*" or k.get("group") == "*":
            fail(f"{where}: wildcard in namespaceResourceWhitelist: {k}")
        if k.get("kind") in PLATFORM_OWNED:
            fail(f"{where}: {k['kind']} is a platform guardrail and must not be in the allow-list")
    if not spec.get("orphanedResources", {}).get("warn"):
        fail(f"{where}: orphanedResources.warn should be on")

    for role in spec.get("roles", []):
        subject = f"proj:{name}:{role['name']}"
        if role.get("jwtTokens") or role.get("jwtTokenIDs"):
            fail(f"{where}: role {role['name']} has long-lived JWT tokens")
        for g in role.get("groups", []):
            if g not in realm_groups:
                fail(f"{where}: group {g!r} does not exist in the realm")
            if g in seen_groups and seen_groups[g] != name:
                fail(f"{where}: group {g} is also mapped in project {seen_groups[g]}")
            seen_groups[g] = name
        for pol in role.get("policies", []):
            parts = [x.strip() for x in pol.split(",")]
            if len(parts) != 6 or parts[0] != "p":
                fail(f"{where}: malformed policy {pol!r}")
                continue
            _, sub, res, act, obj, eff = parts
            if sub != subject:
                fail(f"{where}: policy subject {sub!r}, want {subject!r}")
            if obj != f"{name}/*":
                fail(f"{where}: policy reaches outside the project: {pol!r}")
            if res not in ("applications", "logs", "exec"):
                fail(f"{where}: policy on {res!r}; project roles only cover applications and logs")
            if res == "exec":
                fail(f"{where}: exec into pods is not part of the developer role: {pol!r}")
            if res == "applications" and act not in DEV_ACTIONS:
                fail(f"{where}: action {act!r} is not in the developer role: {pol!r}")
            if eff != "allow":
                fail(f"{where}: deny rules make the model hard to reason about: {pol!r}")

# --- Namespaces ------------------------------------------------------------
project_names = {p["metadata"]["name"] for p in projects}
for name, ns in namespaces.items():
    labels = ns["metadata"].get("labels", {})
    if name not in project_names:
        fail(f"Namespace {name}: no AppProject deploys to it")
    if labels.get("team") != name:
        fail(f"Namespace {name}: label team={labels.get('team')!r}, want {name!r}")
    if labels.get("pod-security.kubernetes.io/enforce") not in ("baseline", "restricted"):
        fail(f"Namespace {name}: Pod Security must be enforced at baseline or restricted")

if errors:
    print("Access model check failed:")
    for e in errors:
        print(f"  - {e}")
    sys.exit(1)
print(f"Access model OK: {len(projects)} projects, {len(namespaces)} namespaces, "
      f"{len(realm_groups)} Keycloak groups, client {oidc['clientID']!r}")
