#!/usr/bin/env bash
# Static checks, run in CI and before pushing:
#   1. kubeconform: every manifest is valid against the Kubernetes schemas,
#      and the AppProjects and Rancher resources against their CRD schemas.
#   2. The realm export is valid JSON.
#   3. check-access-model.py: the ArgoCD config, AppProjects, Rancher
#      projects and bindings, namespace admission policy and Keycloak realm
#      agree with each other and with docs/access-model.md.
#   4. argocd admin settings rbac: the global policy parses, platform admins
#      get admin, and nobody else gets anything from it.
#
# Needs: kubeconform, python3 (PyYAML), argocd, jq
set -euo pipefail
cd "$(dirname "$0")/.."

KUBE_VERSION=${KUBE_VERSION:-1.37.0}
CRD_SCHEMAS='https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'

echo "==> kubeconform"
find manifests ci -name '*.yaml' -not -name 'kind-config.yaml' -print0 |
  xargs -0 kubeconform \
    -strict -summary -output text \
    -kubernetes-version "$KUBE_VERSION" \
    -schema-location default -schema-location "$CRD_SCHEMAS"

echo "==> realm export is valid JSON"
jq -e '.realm' manifests/keycloak/realm-export.json >/dev/null

echo "==> access model"
python3 scripts/check-access-model.py

echo "==> argocd rbac"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
policy=$tmp/policy.csv
# The CLI builds a Kubernetes client even with --policy-file, but never calls
# it. Give it one that points nowhere, so this runs without a cluster.
cat >"$tmp/kubeconfig" <<'KUBECONFIG'
apiVersion: v1
kind: Config
clusters: [{name: none, cluster: {server: "https://127.0.0.1:1"}}]
contexts: [{name: none, context: {cluster: none, user: none}}]
users: [{name: none, user: {token: none}}]
current-context: none
KUBECONFIG
export KUBECONFIG=$tmp/kubeconfig
rbac_key() { python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["data"].get(sys.argv[2], ""), end="")' manifests/argocd/argocd-rbac-cm.yaml "$1"; }
rbac_key policy.csv >"$policy"
default_role=$(rbac_key policy.default)
argocd admin settings rbac validate --policy-file "$policy" </dev/null 2>&1 | grep -v 'user defined roles not found'

# $1 subject, $2 action, $3 resource, $4 object, $5 yes|no
can() {
  got=$(argocd admin settings rbac can "$1" "$2" "$3" "$4" --policy-file "$policy" \
    --default-role "$default_role" </dev/null 2>/dev/null || true)
  if [[ $got != "$5" ]]; then
    echo "FAIL: $1 can $2 $3 $4: got '$got', want '$5'"; exit 1
  fi
  echo "ok: $1 $2 $3 $4 -> $5"
}
can /Admin create clusters '*' Yes
can /Admin sync applications 'data/x' Yes
# Team groups get nothing from the global policy; their access comes only from
# their own AppProject role (tested against a live ArgoCD in scripts/smoke-test.sh).
can /Users/Data get applications 'data/x' No
can /Users/Data get clusters '*' No
can /Users/Unknown get applications 'etl/x' No

echo "All static checks passed"
