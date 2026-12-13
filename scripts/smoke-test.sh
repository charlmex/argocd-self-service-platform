#!/usr/bin/env bash
# End-to-end check of the access model on the cluster from scripts/kind-up.sh.
#
# Each test user gets an ID token from Keycloak and calls the ArgoCD API with
# it, the same token ArgoCD gets after a browser login. That covers the whole
# chain: realm groups -> groups claim -> argocd-rbac-cm / AppProject roles.
#
#   platform-admin  (/Admin)        full access
#   data-dev        (/Users/Data)   only the data project
#   etl-dev         (/Users/ETL)    only the etl project
#   no-group        (no group)      nothing
#
# Then the namespace-first flow: the data team's first deploy fails because
# its namespace does not exist and ArgoCD may not create it, the team creates
# it in its Rancher project, and the deploy goes through. The admission policy
# refuses namespaces outside the rules. Last, the data team tries to deploy a
# ClusterRole and a NetworkPolicy, which its AppProject must refuse.
#
#   REVISION=<sha> scripts/smoke-test.sh   # the commit to deploy (default HEAD)
#   RANCHER_URL=https://localhost:9443 scripts/smoke-test.sh
#       # the team creates its namespace by logging in to Rancher (kind-up.sh
#       # with WITH_RANCHER=1). Without it, the test creates the namespace with
#       # kubectl exactly as Rancher would, project annotation included.
#
# Needs: kubectl, curl, jq
set -euo pipefail
cd "$(dirname "$0")/.."

REPO_URL=${REPO_URL:-https://github.com/charlmex/argocd-self-service-platform.git}
REVISION=${REVISION:-$(git rev-parse HEAD)}
KEYCLOAK=http://keycloak.keycloak.svc.cluster.local:8080/realms/platform
ARGOCD=https://localhost:8443

creds=$(kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)')
cred() { jq -r --arg k "$1" '.[$k]' <<<"$creds"; }

pass=0
ok() { echo "  ok: $*"; pass=$((pass + 1)); }
die() { echo "FAIL: $*" >&2; exit 1; }

# ID token for a user (password grant; tokens live 5 minutes, so get a fresh one each time).
token() {
  curl -fsS "$KEYCLOAK/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=argocd -d scope=openid \
    --data-urlencode "client_secret=$(cred client-secret)" \
    --data-urlencode "username=$1" --data-urlencode "password=$(cred "$1")" |
    jq -r .id_token
}
# as USER METHOD PATH [JSON]: call the ArgoCD API as USER. Sets $status and $body.
as() {
  local out
  # Retry connection errors only (curl without -f treats any HTTP status as a
  # response), e.g. while a restarted argocd-server's old pod drains.
  out=$(curl -ksS --retry 5 --retry-delay 3 --retry-all-errors -w '\n%{http_code}' -X "$2" "$ARGOCD$3" \
    -H "Authorization: Bearer $(token "$1")" -H 'Content-Type: application/json' \
    ${4:+--data "$4"})
  status=${out##*$'\n'}
  body=${out%$'\n'*}
}
# can USER ACTION RESOURCE OBJECT yes|no
can() {
  as "$1" GET "/api/v1/account/can-i/$3/$2/$4"
  [[ $status == 200 ]] || die "can-i as $1: HTTP $status $body"
  got=$(jq -r .value <<<"$body")
  [[ $got == "$5" ]] || die "$1 can $2 $3 $4: got $got, want $5"
  ok "$1 can $2 $3 $4: $5"
}
# app NAME PROJECT NAMESPACE REPO PATH [REVISION]: an Application body
app() {
  jq -n --arg name "$1" --arg project "$2" --arg ns "$3" --arg repo "$4" --arg path "$5" --arg rev "${6:-$REVISION}" '{
    metadata: {name: $name, namespace: "argocd"},
    spec: {
      project: $project,
      source: {repoURL: $repo, path: $path, targetRevision: $rev},
      destination: {server: "https://kubernetes.default.svc", namespace: $ns}
    }}'
}
# wait_op NAME USER: wait for the app's sync operation to finish. Sets $phase,
# and leaves the app in $body. The requested .operation goes away once the
# controller has run it, so an earlier operation's phase is never read.
wait_op() {
  phase=""
  for _ in $(seq 1 60); do
    as "$2" GET "/api/v1/applications/$1"
    phase=$(jq -r 'if .operation then "" else .status.operationState.phase // "" end' <<<"$body")
    [[ $phase =~ ^(Succeeded|Failed|Error)$ ]] && break
    sleep 5
  done
}
# sync NAME USER: start a sync as USER and wait for it. Sets $phase and $msg.
sync() {
  as "$2" POST "/api/v1/applications/$1/sync" '{}'
  [[ $status == 200 ]] || die "$2 could not sync $1: HTTP $status $body"
  wait_op "$1" "$2"
  msg=$(jq -c '{message: .status.operationState.message,
    results: [.status.operationState.syncResult.resources[]? | .message]}' <<<"$body")
}

echo "==> Keycloak"
curl -fsS "$KEYCLOAK/.well-known/openid-configuration" |
  jq -e --arg i "$KEYCLOAK" '.issuer == $i' >/dev/null || die "issuer mismatch"
ok "issuer is $KEYCLOAK"
# The decoded payload of a user's ID token.
claims() {
  local p
  p=$(token "$1" | cut -d. -f2 | tr '_-' '/+')
  while (( ${#p} % 4 )); do p+="="; done
  base64 -d <<<"$p"
}
claims data-dev | jq -e '.aud == "argocd" and .groups == ["/Users/Data"]' >/dev/null ||
  die "data-dev's ID token: $(claims data-dev)"
ok "data-dev's ID token has aud=argocd and groups=[/Users/Data] (full path)"
claims no-group | jq -e '(.groups // []) == []' >/dev/null || die "no-group has groups"
ok "no-group's ID token has no groups"

echo "==> ArgoCD accepts the Keycloak tokens"
for u in platform-admin data-dev etl-dev no-group; do
  as "$u" GET /api/v1/session/userinfo
  jq -e '.loggedIn' <<<"$body" >/dev/null || die "$u not logged in: HTTP $status $body"
  ok "$u logged in, groups $(jq -c '.groups // []' <<<"$body")"
done

echo "==> RBAC"
can platform-admin create clusters x yes
can platform-admin sync applications etl/x yes
can data-dev create applications data/x yes
can data-dev sync applications data/x yes
can data-dev rollback applications data/x yes
can data-dev get logs data/x yes
can data-dev create applications etl/x no
can data-dev sync applications etl/x no
can data-dev get applications etl/x no
can data-dev create projects x no
can data-dev create clusters x no
can data-dev create repositories x no
can etl-dev sync applications etl/x yes
can etl-dev get applications data/x no
can no-group get applications data/x no
can no-group get applications etl/x no

echo "==> ArgoCD cannot create namespaces"
kubectl get namespace data >/dev/null 2>&1 && die "namespace data exists before the data team created it"
as data-dev POST /api/v1/applications "$(app data-team-app data data "$REPO_URL" ci/fixtures/team-app)"
[[ $status == 200 ]] || die "data-dev could not create data-team-app: HTTP $status $body"
ok "data-dev created data-team-app in project data"
sync data-team-app data-dev
[[ $phase != Succeeded ]] || die "data-team-app synced before namespace data existed"
ok "data-team-app does not sync while namespace data does not exist ($phase)"
# Asking ArgoCD to create the namespace does not help either.
as data-dev POST /api/v1/applications \
  "$(app data-auto-ns data data-auto "$REPO_URL" ci/fixtures/team-app | jq '.spec.syncPolicy.syncOptions = ["CreateNamespace=true"]')"
[[ $status == 200 ]] || die "data-dev could not create data-auto-ns: HTTP $status $body"
sync data-auto-ns data-dev
[[ $phase != Succeeded ]] || die "data-auto-ns synced with CreateNamespace=true: $msg"
kubectl get namespace data-auto >/dev/null 2>&1 && die "ArgoCD created namespace data-auto"
grep -qiE 'not permitted|does not create namespaces' <<<"$msg" || die "data-auto-ns failed for another reason: $msg"
ok "CreateNamespace=true does not create namespace data-auto ($(grep -oiE '[^"]*(not permitted|does not create namespaces)[^".]*' <<<"$msg" | head -1))"
as data-dev DELETE /api/v1/applications/data-auto-ns
[[ $status == 200 ]] || die "data-dev could not delete data-auto-ns: HTTP $status $body"

echo "==> The data team creates its namespace in its Rancher project"
if [[ -n ${RANCHER_URL:-} ]]; then
  source scripts/rancher-lib.sh
  ras data-dev POST /k8s/clusters/local/api/v1/namespaces "$(namespace data p-data)"
  [[ $status == 201 ]] || die "data-dev could not create namespace data in Rancher: HTTP $status $body"
  ok "data-dev logged in to Rancher through Keycloak and created namespace data in project p-data"
else
  # Without Rancher, create it as Rancher's UI does: the same object.
  namespace() {
    jq -n --arg n "$1" --arg p "local:$2" '{apiVersion: "v1", kind: "Namespace", metadata: {name: $n,
      annotations: {"field.cattle.io/projectId": $p}, labels: {"pod-security.kubernetes.io/enforce": "baseline"}}}'
  }
  kubectl create -f - <<<"$(namespace data p-data)" >/dev/null
  ok "namespace data created in project p-data, as Rancher does (RANCHER_URL unset)"
fi

echo "==> Namespace rules (admission policy)"
# refused_ns DESCRIPTION NAME PROJECT ENFORCE PATTERN [AS]: creating the namespace must fail with PATTERN.
refused_ns() {
  local obj out
  obj=$(jq -n --arg n "$2" --arg p "${3:+local:$3}" --arg e "$4" '{apiVersion: "v1", kind: "Namespace",
    metadata: {name: $n, annotations: (if $p == "" then {} else {"field.cattle.io/projectId": $p} end),
      labels: {"pod-security.kubernetes.io/enforce": $e}}}')
  if out=$(kubectl ${6:+--as "$6"} create --dry-run=server -f - <<<"$obj" 2>&1); then
    die "namespace $2 ($1) was allowed"
  fi
  grep -q "$5" <<<"$out" || die "namespace $2 ($1) refused for another reason: $out"
  ok "refused: $1 ($5)"
}
refused_ns "data-x outside any project" data-x "" baseline "can only be created in Rancher project p-data"
refused_ns "data-x in the etl project" data-x p-etl baseline "can only be created in Rancher project p-data"
refused_ns "scratch in the data project" scratch p-data baseline "must be named data or data-<name>"
refused_ns "data-x with privileged pods" data-x p-data privileged "baseline or restricted"
refused_ns "data-x created by ArgoCD" data-x p-data baseline "ArgoCD does not create namespaces" \
  system:serviceaccount:argocd:argocd-application-controller

echo "==> The data team deploys its own app"
sync data-team-app data-dev
[[ $phase == Succeeded ]] || die "data-team-app sync $phase: $msg"
kubectl -n data rollout status deploy/team-app --timeout=3m
ok "data-team-app synced now that namespace data exists, and team-app is running"

echo "==> The platform admin creates an app for the ETL team"
# The etl repo is a placeholder, so skip repo validation; nothing syncs.
as platform-admin POST '/api/v1/applications?validate=false' \
  "$(app etl-team-app etl etl https://github.com/example-org/etl-apps.git .)"
[[ $status == 200 ]] || die "platform-admin could not create etl-team-app: HTTP $status $body"
ok "platform-admin created etl-team-app in project etl"

echo "==> Teams only see their own apps"
names() { jq -c '[.items[]?.metadata.name] | sort' <<<"$body"; }
as data-dev GET /api/v1/applications
[[ $(names) == '["data-team-app"]' ]] || die "data-dev sees $(names)"
ok "data-dev sees $(names)"
as etl-dev GET /api/v1/applications
[[ $(names) == '["etl-team-app"]' ]] || die "etl-dev sees $(names)"
ok "etl-dev sees $(names)"
as no-group GET /api/v1/applications
[[ $(names) == '[]' ]] || die "no-group sees $(names)"
ok "no-group sees nothing"
as platform-admin GET /api/v1/applications
[[ $(names) == '["data-team-app","etl-team-app"]' ]] || die "platform-admin sees $(names)"
ok "platform-admin sees $(names)"
as data-dev POST /api/v1/applications/etl-team-app/sync '{}'
[[ $status == 403 ]] || die "data-dev syncing etl-team-app: HTTP $status $body"
ok "data-dev cannot sync etl-team-app (HTTP 403)"
as data-dev DELETE /api/v1/applications/etl-team-app
[[ $status == 403 ]] || die "data-dev deleting etl-team-app: HTTP $status $body"
ok "data-dev cannot delete etl-team-app (HTTP 403)"

echo "==> Project boundaries"
as data-dev POST /api/v1/applications "$(app data-into-etl data etl "$REPO_URL" ci/fixtures/team-app)"
[[ $status != 200 ]] && grep -qiE 'not permitted|do not match' <<<"$body" ||
  die "data project deployed into namespace etl: HTTP $status $body"
ok "data project cannot target namespace etl: $(jq -r .message <<<"$body")"
# ArgoCD renders the source before it checks the project allows the repo, so
# this has to be a public repo that renders: any repo but the data team's will do.
as data-dev POST /api/v1/applications \
  "$(app data-other-repo data data https://github.com/argoproj/argocd-example-apps.git guestbook HEAD)"
[[ $status != 200 ]] && grep -qi 'not permitted' <<<"$body" ||
  die "data project used a repo outside its sourceRepos: HTTP $status $body"
ok "data project cannot use any other repo: $(jq -r .message <<<"$body")"
as data-dev POST /api/v1/applications "$(app data-escalate etl etl "$REPO_URL" ci/fixtures/team-app)"
[[ $status == 403 ]] || die "data-dev created an app in project etl: HTTP $status $body"
ok "data-dev cannot create apps in project etl (HTTP 403)"

# refused NAME PATH KIND NAME-OF-RESOURCE: data-dev syncs PATH, ArgoCD must refuse KIND.
refused() {
  as data-dev POST /api/v1/applications "$(app "$1" data data "$REPO_URL" "$2")"
  [[ $status == 200 ]] || die "data-dev could not create $1: HTTP $status $body"
  as data-dev POST "/api/v1/applications/$1/sync" '{}'
  local msg=$body
  if [[ $status == 200 ]]; then
    wait_op "$1" data-dev
    msg=$(jq -c '{phase: .status.operationState.phase, message: .status.operationState.message,
      results: [.status.operationState.syncResult.resources[]? | .message],
      conditions: [.status.conditions[]? | .message]}' <<<"$body")
    [[ $phase != Succeeded ]] || die "$1 synced: $msg"
  fi
  grep -qi 'not permitted in project' <<<"$msg" || die "$1 failed for another reason: $msg"
  if kubectl get "$3" "$4" ${5:+-n "$5"} >/dev/null 2>&1; then die "$3 $4 exists"; fi
  ok "data team cannot deploy a $3 ($(grep -oiE '[^"]*not permitted in project[^"]*' <<<"$msg" | head -1))"
}
refused data-clusterrole ci/fixtures/cluster-scoped clusterrole ci-team-escalation
refused data-netpol ci/fixtures/guardrail networkpolicy ci-allow-everything data

echo
echo "All $pass checks passed"
