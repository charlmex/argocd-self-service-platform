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
# Then the data team deploys ci/fixtures/team-app through ArgoCD, and tries to
# deploy a ClusterRole and a NetworkPolicy, which its AppProject must refuse.
#
#   REVISION=<sha> scripts/smoke-test.sh   # the commit to deploy (default HEAD)
#
# Needs: kubectl, curl, jq
set -euo pipefail
cd "$(dirname "$0")/.."

REPO_URL=${REPO_URL:-https://github.com/charlmex/argocd-self-service-platform.git}
REVISION=${REVISION:-$(git rev-parse HEAD)}
KEYCLOAK=http://keycloak.keycloak.svc.cluster.local:8080/realms/argocd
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
# and leaves the app in $body.
wait_op() {
  phase=""
  for _ in $(seq 1 60); do
    as "$2" GET "/api/v1/applications/$1"
    phase=$(jq -r '.status.operationState.phase // ""' <<<"$body")
    [[ $phase =~ ^(Succeeded|Failed|Error)$ ]] && break
    sleep 5
  done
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

echo "==> The data team deploys its own app"
as data-dev POST /api/v1/applications "$(app data-team-app data data "$REPO_URL" ci/fixtures/team-app)"
[[ $status == 200 ]] || die "data-dev could not create data-team-app: HTTP $status $body"
ok "data-dev created data-team-app in project data"
as data-dev POST /api/v1/applications/data-team-app/sync '{}'
[[ $status == 200 ]] || die "data-dev could not sync data-team-app: HTTP $status $body"
wait_op data-team-app data-dev
[[ $phase == Succeeded ]] || die "data-team-app sync $phase: $(jq -c .status.operationState <<<"$body")"
kubectl -n data rollout status deploy/team-app --timeout=3m
ok "data-team-app synced and team-app is running in namespace data"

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
