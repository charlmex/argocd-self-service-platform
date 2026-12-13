#!/usr/bin/env python3
"""Check that the ArgoCD config, the AppProjects, the Rancher projects and
bindings, the namespace admission policy and the Keycloak realm agree with each
other and with the access model in docs/access-model.md.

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
# The Rancher project role: create namespaces, set their Pod Security level, view.
NS_ROLE = "namespace-self-service"
NS_ROLE_RULES = [
    {"apiGroups": [""], "resources": ["namespaces"], "verbs": ["create"]},
    {"apiGroups": ["management.cattle.io"], "resources": ["projects"], "verbs": ["updatepsa"]},
]
RANCHER_CLUSTER = "local"
RANCHER_SECRET = "cattle-global-data:keycloakoidcconfig-clientsecret"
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


def realm_issuer(where, issuer):
    m = re.fullmatch(r"https?://[^/]+/realms/([^/]+)", issuer)
    if not m:
        fail(f"{where}: issuer {issuer!r} is not a Keycloak realm URL")
    elif m.group(1) != realm["realm"]:
        fail(f"{where}: issuer points at realm {m.group(1)!r}, the export is realm {realm['realm']!r}")


def group_mappers(where, client, full_path):
    mappers = [p for p in client.get("protocolMappers", []) if p["protocolMapper"] == "oidc-group-membership-mapper"]
    if len(mappers) != 1:
        fail(f"realm: the {where} client needs exactly one group membership mapper (has {len(mappers)})")
    for p in mappers:
        c = p["config"]
        if c.get("claim.name") != "groups":
            fail(f"realm: {where} group mapper writes claim {c.get('claim.name')!r}, want 'groups'")
        if c.get("full.path") != full_path:
            fail(f"realm: {where} group mapper must have full.path={full_path}")
    return mappers


realm = json.loads((M / "keycloak/realm-export.json").read_text())
realm_groups = set(group_paths(realm.get("groups", [])))
# Rancher sees a group by its name only (Data), ArgoCD by its full path
# (/Users/Data). Two groups with the same name would be one group to Rancher.
leaf_names = [p.rsplit("/", 1)[1] for p in realm_groups]
for n in sorted({n for n in leaf_names if leaf_names.count(n) > 1}):
    fail(f"realm: more than one group is named {n!r}; Rancher matches groups by name")
leaf = {p: p.rsplit("/", 1)[1] for p in realm_groups}
clients = {c["clientId"]: c for c in realm.get("clients", [])}

argocd_cm = load_all(M / "argocd/argocd-cm.yaml")[0]
rbac_cm = load_all(M / "argocd/argocd-rbac-cm.yaml")[0]
projects = by_kind(load_all(M / "argocd/project.yaml"), "AppProject")
rancher_projects = {p["metadata"]["name"]: p for p in by_kind(load_all(M / "rancher/projects.yaml"), "Project")}
prtbs = by_kind(load_all(M / "rancher/project-role-bindings.yaml"), "ProjectRoleTemplateBinding")
role_templates = {r["metadata"]["name"]: r for r in by_kind(load_all(M / "rancher/role-template.yaml"), "RoleTemplate")}
auth_config = by_kind(load_all(M / "rancher/auth-config.yaml"), "AuthConfig")[0]
grbs = by_kind(load_all(M / "rancher/global-role-bindings.yaml"), "GlobalRoleBinding")
policy_docs = load_all(M / "policies/team-namespaces.yaml")
vap = by_kind(policy_docs, "ValidatingAdmissionPolicy")[0]
vap_bindings = by_kind(policy_docs, "ValidatingAdmissionPolicyBinding")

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
realm_issuer("argocd-cm", oidc["issuer"])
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
    # Full path (/Users/Data), which is what the RBAC and AppProject roles match on.
    for p in group_mappers("argocd", client, "true"):
        if p["config"].get("id.token.claim") != "true":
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

    # Exactly the namespaces the team can create in its Rancher project.
    dests = spec.get("destinations", [])
    want = [{"namespace": name, "server": IN_CLUSTER}, {"namespace": f"{name}-*", "server": IN_CLUSTER}]
    if dests != want:
        fail(f"{where}: destinations must be namespaces {name!r} and '{name}-*' on {IN_CLUSTER} (got {dests})")
    if f"p-{name}" not in rancher_projects:
        fail(f"{where}: no Rancher project p-{name} in manifests/rancher/projects.yaml")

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

# --- Rancher: login -------------------------------------------------------
ac = auth_config
if ac["metadata"]["name"] != "keycloakoidc" or ac.get("type") != "keyCloakOIDCConfig":
    fail("AuthConfig: must be keycloakoidc / keyCloakOIDCConfig")
if not ac.get("enabled"):
    fail("AuthConfig: keycloakoidc is not enabled")
realm_issuer("AuthConfig", ac["issuer"])
for k in ("authEndpoint", "tokenEndpoint", "userInfoEndpoint", "jwksUrl"):
    if not ac.get(k, "").startswith(ac["issuer"] + "/protocol/openid-connect/"):
        fail(f"AuthConfig: {k} {ac.get(k)!r} is not an endpoint of the issuer {ac['issuer']}")
if ac.get("clientSecret") != RANCHER_SECRET:
    fail(f"AuthConfig: clientSecret must be the reference {RANCHER_SECRET!r}, not a value")
if ac.get("accessMode") != "restricted":
    fail(f"AuthConfig: accessMode is {ac.get('accessMode')!r}; want 'restricted' so users in no team cannot log in")
if ac.get("groupSearchEnabled") is not False:
    fail("AuthConfig: groupSearchEnabled must be false (no Keycloak service account)")
rclient = clients.get(ac["clientId"])
if rclient is None:
    fail(f"AuthConfig: clientId {ac['clientId']!r} is not a client in the realm export")
else:
    if rclient.get("publicClient", False):
        fail("realm: the rancher client is public; it must be confidential")
    if rclient.get("implicitFlowEnabled") or rclient.get("directAccessGrantsEnabled"):
        fail("realm: the rancher client allows the implicit or password grant; it should only use the code flow")
    if not ac["rancherUrl"].endswith("/verify-auth"):
        fail(f"AuthConfig: rancherUrl {ac['rancherUrl']!r} must be Rancher's /verify-auth callback")
    if ac["rancherUrl"] not in rclient.get("redirectUris", []):
        fail(f"realm: the rancher client has no redirect URI {ac['rancherUrl']} (AuthConfig rancherUrl)")
    # Rancher matches groups by name; a full path would not match the bindings.
    group_mappers("rancher", rclient, "false")
    for p in rclient.get("protocolMappers", []):
        if p["config"].get("claim.name") == "full_group_path":
            fail("realm: rancher client has a full_group_path claim; Rancher would split it into one group per path element")
    aud = [p for p in rclient.get("protocolMappers", []) if p["protocolMapper"] == "oidc-audience-mapper"]
    if not any(p["config"].get("included.client.audience") == ac["clientId"] for p in aud):
        fail("realm: the rancher client needs an audience mapper for itself")

admin_groups = {l.split(",")[1].strip() for l in rbac.get("policy.csv", "").splitlines()
                if l.strip().startswith("g,") and l.split(",")[2].strip() == "role:admin"}
admin_principals = {f"keycloakoidc_group://{leaf[g]}" for g in admin_groups if g in leaf}
if set(ac.get("allowedPrincipalIds", [])) != admin_principals:
    fail(f"AuthConfig: allowedPrincipalIds must be the ArgoCD admin groups {sorted(admin_principals)}, "
         f"got {ac.get('allowedPrincipalIds')}")
for b in grbs:
    if b.get("globalRoleName") == "admin" and b.get("groupPrincipalName") not in admin_principals:
        fail(f"GlobalRoleBinding {b['metadata']['name']}: gives Rancher admin to {b.get('groupPrincipalName')}, "
             f"who is not an ArgoCD admin")
    if b.get("userPrincipalName") or b.get("userName"):
        fail(f"GlobalRoleBinding {b['metadata']['name']}: bind groups, not single users")
if {b.get("groupPrincipalName") for b in grbs if b.get("globalRoleName") == "admin"} != admin_principals:
    fail(f"GlobalRoleBinding: the ArgoCD admin groups {sorted(admin_principals)} must be Rancher admins")

# --- Rancher: the project role ---------------------------------------------
rt = role_templates.get(NS_ROLE)
if rt is None:
    fail(f"RoleTemplate {NS_ROLE} is missing from manifests/rancher/role-template.yaml")
else:
    if rt.get("context") != "project":
        fail(f"RoleTemplate {NS_ROLE}: context must be 'project'")
    if rt.get("rules") != NS_ROLE_RULES:
        fail(f"RoleTemplate {NS_ROLE}: rules must be exactly namespaces/create and projects/updatepsa "
             f"(workloads go through ArgoCD), got {rt.get('rules')}")
    if rt.get("roleTemplateNames") != ["read-only"]:
        fail(f"RoleTemplate {NS_ROLE}: may only inherit read-only, got {rt.get('roleTemplateNames')}")

# --- Rancher: one project per AppProject ---------------------------------
project_names = {p["metadata"]["name"] for p in projects}
project_group = {p["metadata"]["name"]: g for p in projects for r in p["spec"].get("roles", []) for g in r.get("groups", [])}
if set(rancher_projects) != {f"p-{n}" for n in project_names}:
    fail(f"Rancher projects {sorted(rancher_projects)} must be exactly p-<AppProject> for {sorted(project_names)}")
for pname, rp in rancher_projects.items():
    where = f"Rancher project {pname}"
    team = pname.removeprefix("p-")
    spec = rp["spec"]
    if rp["metadata"].get("namespace") != RANCHER_CLUSTER or spec.get("clusterName") != RANCHER_CLUSTER:
        fail(f"{where}: must be in cluster {RANCHER_CLUSTER!r} (metadata.namespace and spec.clusterName)")
    if spec.get("displayName") != team:
        fail(f"{where}: displayName must be {team!r}, the AppProject's name")
    for k in ("resourceQuota", "namespaceDefaultResourceQuota", "containerDefaultResourceLimit"):
        if not spec.get(k):
            fail(f"{where}: {k} must be set; it is how every namespace the team creates gets a quota and limits")
    bound = [b for b in prtbs if b.get("projectName") == f"{RANCHER_CLUSTER}:{pname}"]
    if len(bound) != 1:
        fail(f"{where}: needs exactly one ProjectRoleTemplateBinding (has {len(bound)})")
        continue
    b = bound[0]
    if b["metadata"].get("namespace") != f"{RANCHER_CLUSTER}-{pname}":
        fail(f"{where}: its binding must be in the backing namespace {RANCHER_CLUSTER}-{pname}")
    if b.get("roleTemplateName") != NS_ROLE:
        fail(f"{where}: binding gives {b.get('roleTemplateName')!r}, want {NS_ROLE!r}")
    g = project_group.get(team)
    want = f"keycloakoidc_group://{leaf.get(g, '?')}"
    if b.get("groupPrincipalName") != want:
        fail(f"{where}: bound to {b.get('groupPrincipalName')!r}; AppProject {team} maps {g}, so want {want!r}")
    if b.get("userPrincipalName") or b.get("userName"):
        fail(f"{where}: bind the team's group, not single users")
for b in prtbs:
    if not b.get("projectName", "").removeprefix(f"{RANCHER_CLUSTER}:") in rancher_projects:
        fail(f"ProjectRoleTemplateBinding {b['metadata']['name']}: unknown project {b.get('projectName')}")

# --- Namespace admission policy ---------------------------------------------
variables = {v["name"]: v["expression"] for v in vap["spec"].get("variables", [])}
want_teams = {f"{RANCHER_CLUSTER}:p-{n}": n for n in project_names}
got_teams = dict(re.findall(r"'([^']+)'\s*:\s*'([^']+)'", variables.get("teams", "")))
if got_teams != want_teams:
    fail(f"ValidatingAdmissionPolicy team-namespaces: teams is {got_teams}, want {want_teams}")
if vap["spec"].get("failurePolicy") != "Fail":
    fail("ValidatingAdmissionPolicy team-namespaces: failurePolicy must be Fail")
if not any("system:serviceaccount:argocd:" in v["expression"] for v in vap["spec"].get("validations", [])):
    fail("ValidatingAdmissionPolicy team-namespaces: must refuse namespace creation by ArgoCD")
if not any(b["spec"].get("policyName") == "team-namespaces" and b["spec"].get("validationActions") == ["Deny"]
           and not b["spec"].get("matchResources") for b in vap_bindings):
    fail("ValidatingAdmissionPolicyBinding: team-namespaces must be bound with Deny, for all namespaces")

if errors:
    print("Access model check failed:")
    for e in errors:
        print(f"  - {e}")
    sys.exit(1)
print(f"Access model OK: {len(projects)} AppProjects = {len(rancher_projects)} Rancher projects, "
      f"{len(realm_groups)} Keycloak groups, clients {oidc['clientID']!r} and {ac['clientId']!r}")
