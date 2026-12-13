#!/usr/bin/env bash
# End-to-end check of the Rancher half of the model, on the cluster from
# WITH_RANCHER=1 scripts/kind-up.sh, after scripts/smoke-test.sh (which has
# the data team create namespace data in Rancher and deploy into it).
#
# Each test user logs in to Rancher through Keycloak with the browser's code
# flow (scripts/rancher-lib.sh) and calls Rancher's API with the token:
#
#   platform-admin  (/Admin)        Rancher admin
#   data-dev        (/Users/Data)   sees and manages namespaces of project p-data only
#   etl-dev         (/Users/ETL)    project p-etl only
#   no-group        (no group)      cannot log in
#
# Needs: kubectl, curl, jq
set -euo pipefail
cd "$(dirname "$0")/.."

KEYCLOAK=http://keycloak.keycloak.svc.cluster.local:8080/realms/platform

creds=$(kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)')
cred() { jq -r --arg k "$1" '.[$k]' <<<"$creds"; }

pass=0
ok() { echo "  ok: $*"; pass=$((pass + 1)); }
die() { echo "FAIL: $*" >&2; exit 1; }

source scripts/rancher-lib.sh

K8S=/k8s/clusters/local
# projects USER: the Rancher projects USER can see, sorted.
projects() {
  ras "$1" GET "/v3/projects?clusterId=local"
  [[ $status == 200 ]] || die "$1 listing projects: HTTP $status $body"
  jq -c '[.data[].id] | sort' <<<"$body"
}

echo "==> Logging in through Keycloak"
for u in platform-admin data-dev etl-dev; do
  rancher_login "$u"
  [[ $rstatus == 201 ]] || die "$u could not log in to Rancher: HTTP $rstatus"
  ok "$u logged in to Rancher through Keycloak"
done
rancher_login no-group
[[ $rstatus != 201 ]] || die "no-group logged in to Rancher"
ok "no-group cannot log in to Rancher (HTTP $rstatus): restricted access, member of no project"

echo "==> Group membership decides the Rancher project"
[[ $(projects data-dev) == '["local:p-data"]' ]] || die "data-dev sees projects $(projects data-dev)"
ok "data-dev sees only project local:p-data"
[[ $(projects etl-dev) == '["local:p-etl"]' ]] || die "etl-dev sees projects $(projects etl-dev)"
ok "etl-dev sees only project local:p-etl"
ras platform-admin POST "$K8S/apis/authorization.k8s.io/v1/selfsubjectaccessreviews" \
  '{"apiVersion":"authorization.k8s.io/v1","kind":"SelfSubjectAccessReview","spec":{"resourceAttributes":{"verb":"*","group":"*","resource":"*"}}}'
[[ $status == 201 ]] && jq -e '.status.allowed' <<<"$body" >/dev/null || die "platform-admin is not cluster admin: HTTP $status $body"
ok "platform-admin is Rancher admin (can do anything in the local cluster)"

echo "==> Teams manage namespaces in their own project only"
ras data-dev POST "$K8S/api/v1/namespaces" "$(namespace data-feature p-data restricted)"
[[ $status == 201 ]] || die "data-dev could not create data-feature: HTTP $status $body"
ok "data-dev created namespace data-feature in p-data"
# Rancher puts the project's guardrails into every new namespace.
for _ in $(seq 1 24); do
  kubectl -n data-feature get resourcequota,limitrange -o name 2>/dev/null | grep -q resourcequota &&
    kubectl -n data-feature get limitrange -o name | grep -q . && break
  sleep 5
done
kubectl -n data-feature get resourcequota -o name | grep -q . || die "no ResourceQuota in data-feature"
kubectl -n data-feature get limitrange -o name | grep -q . || die "no LimitRange in data-feature"
ok "Rancher added the project's ResourceQuota and LimitRange to data-feature"
ras data-dev POST "$K8S/api/v1/namespaces" "$(namespace data-elsewhere p-etl)"
[[ $status == 403 ]] || die "data-dev creating a namespace in p-etl: HTTP $status $body"
ok "data-dev cannot create a namespace in p-etl (HTTP 403)"
ras data-dev POST "$K8S/api/v1/namespaces" "$(namespace loose "")"
[[ $status == 403 ]] || die "data-dev creating a namespace outside any project: HTTP $status $body"
ok "data-dev cannot create a namespace outside a project (HTTP 403)"
ras data-dev POST "$K8S/api/v1/namespaces" "$(namespace data-priv p-data privileged)"
[[ $status == 403 ]] && grep -q 'baseline or restricted' <<<"$body" ||
  die "data-dev creating a privileged namespace: HTTP $status $body"
ok "data-dev cannot create a namespace that allows privileged pods (admission policy)"
ras etl-dev GET "$K8S/api/v1/namespaces/data"
[[ $status == 403 ]] || die "etl-dev reading namespace data: HTTP $status"
ok "etl-dev cannot see namespace data (HTTP 403)"

echo "==> Workloads go through ArgoCD, not Rancher"
ras data-dev GET "$K8S/apis/apps/v1/namespaces/data/deployments/team-app"
[[ $status == 200 ]] || die "data-dev cannot see its own Deployment in Rancher: HTTP $status"
ok "data-dev can see team-app (deployed by ArgoCD) in Rancher"
ras data-dev POST "$K8S/apis/apps/v1/namespaces/data/deployments" \
  '{"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"by-hand"},"spec":{"selector":{"matchLabels":{"a":"b"}},"template":{"metadata":{"labels":{"a":"b"}},"spec":{"containers":[{"name":"c","image":"registry.k8s.io/pause:3.10"}]}}}}'
[[ $status == 403 ]] || die "data-dev creating a Deployment through Rancher: HTTP $status $body"
ok "data-dev cannot create a Deployment through Rancher (HTTP 403)"
ras data-dev POST "$K8S/apis/rbac.authorization.k8s.io/v1/namespaces/data/rolebindings" \
  '{"apiVersion":"rbac.authorization.k8s.io/v1","kind":"RoleBinding","metadata":{"name":"grab"},"roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"ClusterRole","name":"admin"},"subjects":[{"kind":"Group","name":"system:authenticated","apiGroup":"rbac.authorization.k8s.io"}]}'
[[ $status == 403 ]] || die "data-dev creating a RoleBinding through Rancher: HTTP $status $body"
ok "data-dev cannot create a RoleBinding through Rancher (HTTP 403)"

echo "==> Teams remove their own namespaces"
ras data-dev DELETE "$K8S/api/v1/namespaces/data-feature"
[[ $status == 200 ]] || die "data-dev could not delete data-feature: HTTP $status $body"
ok "data-dev deleted its namespace data-feature"

echo
echo "All $pass Rancher checks passed"
