#!/usr/bin/env bash
# Bring up the self-service model on a local kind cluster: Keycloak with the
# realm from manifests/keycloak, ArgoCD with the config from manifests/argocd,
# and the team namespaces and AppProjects. scripts/smoke-test.sh then logs in
# as each test user and checks what they can and cannot do.
#
#   scripts/kind-up.sh                 # create the cluster and install everything
#   SKIP_CLUSTER=1 scripts/kind-up.sh  # reuse the current kube context (CI)
#
# Test-only changes, all made to copies; the files in manifests/ are applied
# as they are apart from these:
#   - example.com URLs become the local ones (Keycloak in the cluster,
#     ArgoCD on https://localhost:8443)
#   - the data team's sourceRepos points at this repo, so the test can deploy
#     ci/fixtures/ as the data team (GIT_TOKEN, if set, lets ArgoCD clone it)
#   - the realm gets four test users and a known client secret, and the argocd
#     client allows the password grant so the test can get tokens without a
#     browser. The committed realm keeps it off.
#
# On the host, keycloak.keycloak.svc.cluster.local must resolve to 127.0.0.1:
#   echo '127.0.0.1 keycloak.keycloak.svc.cluster.local' | sudo tee -a /etc/hosts
#
# Needs: kind, kubectl, docker, jq, openssl
set -euo pipefail
cd "$(dirname "$0")/.."

CLUSTER=self-service
ARGOCD_VERSION=${ARGOCD_VERSION:-v3.6.6}
REPO_URL=${REPO_URL:-https://github.com/charlmex/argocd-self-service-platform.git}
KEYCLOAK_URL=http://keycloak.keycloak.svc.cluster.local:8080
ARGOCD_URL=https://localhost:8443

if [[ -z "${SKIP_CLUSTER:-}" ]]; then
  if ! kind get clusters | grep -qx "$CLUSTER"; then
    kind create cluster --config ci/kind-config.yaml
  fi
  kubectl config use-context "kind-$CLUSTER"
fi

mkdir -p .ci

echo "==> Generating test credentials (random, never in git)"
kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n keycloak get secret ci-users >/dev/null 2>&1; then
  kubectl -n keycloak create secret generic ci-users \
    --from-literal=client-secret="$(openssl rand -hex 24)" \
    --from-literal=platform-admin="$(openssl rand -hex 12)" \
    --from-literal=data-dev="$(openssl rand -hex 12)" \
    --from-literal=etl-dev="$(openssl rand -hex 12)" \
    --from-literal=no-group="$(openssl rand -hex 12)"
fi
creds=$(kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)')

echo "==> Installing Keycloak with the realm export"
jq --argjson c "$creds" --arg argocd "$ARGOCD_URL" '
  def user($name; $groups): {
    username: $name, enabled: true, emailVerified: true,
    email: "\($name)@example.com", firstName: $name, lastName: "CI",
    credentials: [{type: "password", value: $c[$name], temporary: false}],
    groups: $groups };
  .sslRequired = "none"
  | .clients |= map(if .clientId == "argocd" then
        .secret = $c["client-secret"]
      | .directAccessGrantsEnabled = true
      | .rootUrl = $argocd | .adminUrl = $argocd
      | .redirectUris = ["\($argocd)/auth/callback"]
      | .webOrigins = [$argocd]
      | .attributes["post.logout.redirect.uris"] = "\($argocd)/applications"
    else . end)
  | .users = [
      user("platform-admin"; ["/Admin"]),
      user("data-dev"; ["/Users/Data"]),
      user("etl-dev"; ["/Users/ETL"]),
      user("no-group"; [])
    ]' manifests/keycloak/realm-export.json >.ci/realm.json
kubectl -n keycloak create configmap argocd-realm --from-file=realm-export.json=.ci/realm.json \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f ci/keycloak.yaml

echo "==> Installing ArgoCD $ARGOCD_VERSION"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl -n argocd apply --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl -n argocd patch service argocd-server --type merge -p \
  '{"spec":{"type":"NodePort","ports":[{"name":"https","port":443,"targetPort":8080,"nodePort":30443}]}}'

echo "==> Applying this repo's ArgoCD config, namespaces and AppProjects"
sed -e "s#https://argocd.example.com#${ARGOCD_URL}#g" \
    -e "s#https://keycloak.example.com#${KEYCLOAK_URL}#g" \
    manifests/argocd/argocd-cm.yaml |
  kubectl apply --server-side --force-conflicts -f -
kubectl apply --server-side --force-conflicts -f manifests/argocd/argocd-rbac-cm.yaml
kubectl apply -f manifests/namespaces/team-namespaces.yaml
sed "s#https://github.com/example-org/data-apps.git#${REPO_URL}#" manifests/argocd/project.yaml |
  kubectl apply -f -
kubectl -n argocd patch secret argocd-secret --type merge -p \
  "$(jq -n --arg s "$(jq -r '."client-secret"' <<<"$creds")" '{stringData: {"oidc.keycloak.clientSecret": $s}}')"
if [[ -n "${GIT_TOKEN:-}" ]]; then
  kubectl -n argocd create secret generic repo-self-service \
    --from-literal=type=git --from-literal=url="$REPO_URL" \
    --from-literal=username=x-access-token --from-literal=password="$GIT_TOKEN" \
    --dry-run=client -o yaml |
    kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml |
    kubectl apply -f -
fi

echo "==> Waiting for Keycloak and ArgoCD"
kubectl -n keycloak rollout status deploy/keycloak --timeout=10m
# argocd-server reads the OIDC config at start; restart it now Keycloak is up.
kubectl -n argocd rollout restart deploy/argocd-server
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=5m
kubectl -n argocd rollout status deploy/argocd-server --timeout=5m
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=5m
# The rollout is done before the old argocd-server pod has drained, and its
# connections get reset. Wait until the API answers through the NodePort, and
# for the old pod to go.
for _ in $(seq 1 40); do
  [[ $(kubectl -n argocd get pods -l app.kubernetes.io/name=argocd-server -o name | wc -l) == 1 ]] &&
    curl -ksf "${ARGOCD_URL}/api/version" >/dev/null && break
  sleep 3
done
curl -ksSf "${ARGOCD_URL}/api/version"; echo

cat <<MSG

Ready.
  ArgoCD    ${ARGOCD_URL}   ("Log in via Keycloak")
  Keycloak  ${KEYCLOAK_URL}/admin   (realm "argocd")
  Users     platform-admin, data-dev, etl-dev, no-group
  Password  kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)'

Run the checks: scripts/smoke-test.sh
MSG
