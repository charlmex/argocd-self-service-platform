#!/usr/bin/env bash
# Bring up the self-service model on a local kind cluster: Keycloak with the
# realm from manifests/keycloak, ArgoCD with the config from manifests/argocd,
# the AppProjects, and the namespace admission policy from manifests/policies.
# With WITH_RANCHER=1 also Rancher, logging in through the same realm, with the
# team projects and bindings from manifests/rancher. scripts/smoke-test.sh
# then logs in as each test user and checks what they can and cannot do.
#
#   scripts/kind-up.sh                 # create the cluster and install everything
#   WITH_RANCHER=1 scripts/kind-up.sh  # ... and Rancher (a few GB more RAM, a few minutes more)
#   SKIP_CLUSTER=1 scripts/kind-up.sh  # reuse the current kube context (CI)
#
# Test-only changes, all made to copies; the files in manifests/ are applied
# as they are apart from these:
#   - example.com URLs become the local ones (Keycloak in the cluster,
#     ArgoCD on https://localhost:8443)
#   - the data team's sourceRepos points at this repo, so the test can deploy
#     ci/fixtures/ as the data team (GIT_TOKEN, if set, lets ArgoCD clone it)
#   - the realm gets four test users and known client secrets, and the argocd
#     client allows the password grant so the test can get tokens without a
#     browser. The committed realm keeps it off. The rancher client keeps the
#     code flow only; the test fills in Keycloak's login form instead.
#
# On the host, keycloak.keycloak.svc.cluster.local must resolve to 127.0.0.1:
#   echo '127.0.0.1 keycloak.keycloak.svc.cluster.local' | sudo tee -a /etc/hosts
#
# Needs: kind, kubectl, docker, jq, openssl (and helm, WITH_RANCHER=1)
set -euo pipefail
cd "$(dirname "$0")/.."

CLUSTER=self-service
ARGOCD_VERSION=${ARGOCD_VERSION:-v3.6.6}
REPO_URL=${REPO_URL:-https://github.com/charlmex/argocd-self-service-platform.git}
KEYCLOAK_URL=http://keycloak.keycloak.svc.cluster.local:8080
ARGOCD_URL=https://localhost:8443
RANCHER_VERSION=${RANCHER_VERSION:-2.16.0}
# The test reaches Rancher on the host port; inside the cluster it is the Service.
RANCHER_URL=https://localhost:9443
RANCHER_SERVER_URL=https://rancher.cattle-system.svc.cluster.local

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
    --from-literal=rancher-client-secret="$(openssl rand -hex 24)" \
    --from-literal=rancher-admin="$(openssl rand -hex 12)" \
    --from-literal=platform-admin="$(openssl rand -hex 12)" \
    --from-literal=data-dev="$(openssl rand -hex 12)" \
    --from-literal=etl-dev="$(openssl rand -hex 12)" \
    --from-literal=no-group="$(openssl rand -hex 12)"
fi
creds=$(kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)')

echo "==> Installing Keycloak with the realm export"
jq --argjson c "$creds" --arg argocd "$ARGOCD_URL" --arg rancher "$RANCHER_URL" '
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
    elif .clientId == "rancher" then
        .secret = $c["rancher-client-secret"]
      | .rootUrl = $rancher | .adminUrl = $rancher
      | .redirectUris = ["\($rancher)/verify-auth"]
      | .webOrigins = [$rancher]
      | .attributes["post.logout.redirect.uris"] = "\($rancher)/dashboard/auth/login"
    else . end)
  | .users = [
      user("platform-admin"; ["/Admin"]),
      user("data-dev"; ["/Users/Data"]),
      user("etl-dev"; ["/Users/ETL"]),
      user("no-group"; [])
    ]' manifests/keycloak/realm-export.json >.ci/realm.json
kubectl -n keycloak create configmap platform-realm --from-file=realm-export.json=.ci/realm.json \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f ci/keycloak.yaml

echo "==> Installing ArgoCD $ARGOCD_VERSION"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl -n argocd apply --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl -n argocd patch service argocd-server --type merge -p \
  '{"spec":{"type":"NodePort","ports":[{"name":"https","port":443,"targetPort":8080,"nodePort":30443}]}}'

echo "==> Applying the namespace admission policy"
kubectl apply -f manifests/policies/team-namespaces.yaml

echo "==> Applying this repo's ArgoCD config and AppProjects"
sed -e "s#https://argocd.example.com#${ARGOCD_URL}#g" \
    -e "s#https://keycloak.example.com#${KEYCLOAK_URL}#g" \
    manifests/argocd/argocd-cm.yaml |
  kubectl apply --server-side --force-conflicts -f -
kubectl apply --server-side --force-conflicts -f manifests/argocd/argocd-rbac-cm.yaml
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

if [[ -n "${WITH_RANCHER:-}" ]]; then
  echo "==> Installing Rancher $RANCHER_VERSION"
  # No ingress and no cert-manager (tls=external): Rancher still serves its own
  # self-signed certificate on 443, published on the host through a NodePort.
  helm repo add rancher-latest https://releases.rancher.com/server-charts/latest >/dev/null
  helm repo update rancher-latest >/dev/null
  helm upgrade --install rancher rancher-latest/rancher --version "$RANCHER_VERSION" \
    --namespace cattle-system --create-namespace \
    --set hostname=rancher.cattle-system.svc.cluster.local \
    --set replicas=1 --set networkExposure.type=none --set ingress.enabled=false --set tls=external \
    --set bootstrapPassword="$(jq -r '."rancher-admin"' <<<"$creds")"
  kubectl -n cattle-system patch service rancher --type merge -p \
    '{"spec":{"type":"NodePort","ports":[{"name":"http","port":80,"targetPort":80},{"name":"https","port":443,"targetPort":443,"nodePort":30444}]}}'
  kubectl -n cattle-system rollout status deploy/rancher --timeout=15m

  # wait_for WHAT CMD...: retry CMD for up to 10 minutes.
  wait_for() {
    local what=$1; shift
    for _ in $(seq 1 120); do "$@" >/dev/null 2>&1 && return; sleep 5; done
    echo "Timed out waiting for $what" >&2; return 1
  }
  wait_for "the local cluster" kubectl wait clusters.management.cattle.io/local --for=condition=Ready --timeout=5s
  # Rancher installs its admission webhook itself, after it starts. Projects,
  # role templates and namespace project membership all go through it.
  wait_for "rancher-webhook" kubectl -n cattle-system get deploy/rancher-webhook
  kubectl -n cattle-system rollout status deploy/rancher-webhook --timeout=10m
  wait_for "the Rancher settings" kubectl get settings.management.cattle.io server-url
  kubectl patch settings.management.cattle.io server-url --type merge -p "{\"value\":\"$RANCHER_SERVER_URL\"}"
  # New users get "user-base" (log in, nothing more), not "user" (create clusters).
  kubectl patch globalroles.management.cattle.io user --type merge -p '{"newUserDefault":false}'
  kubectl patch globalroles.management.cattle.io user-base --type merge -p '{"newUserDefault":true}'

  echo "==> Applying this repo's Rancher config"
  rancher_manifest() {
    sed -e "s#https://rancher.example.com#${RANCHER_URL}#g" \
        -e "s#https://keycloak.example.com#${KEYCLOAK_URL}#g" "manifests/rancher/$1"
  }
  kubectl create namespace cattle-global-data --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n cattle-global-data create secret generic keycloakoidcconfig-clientsecret \
    --from-literal=clientsecret="$(jq -r '."rancher-client-secret"' <<<"$creds")" \
    --dry-run=client -o yaml | kubectl apply -f -
  # The webhook can refuse the first requests while it is still warming up.
  wait_for "the role template" kubectl apply -f manifests/rancher/role-template.yaml
  wait_for "the projects" kubectl apply -f manifests/rancher/projects.yaml
  for p in $(kubectl get -f manifests/rancher/projects.yaml -o name); do
    wait_for "$p's backing namespace" kubectl get namespace "local-${p##*/}"
  done
  wait_for "the project bindings" kubectl apply -f manifests/rancher/project-role-bindings.yaml
  wait_for "the global role bindings" kubectl apply -f manifests/rancher/global-role-bindings.yaml
  rancher_manifest auth-config.yaml >.ci/auth-config.yaml
  wait_for "the auth config" kubectl apply -f .ci/auth-config.yaml
  wait_for "Rancher on ${RANCHER_URL}" curl -ksf "${RANCHER_URL}/healthz"
fi

cat <<MSG

Ready.
  ArgoCD    ${ARGOCD_URL}   ("Log in via Keycloak")
  Keycloak  ${KEYCLOAK_URL}/admin   (realm "platform")
MSG
[[ -n "${WITH_RANCHER:-}" ]] && cat <<MSG
  Rancher   ${RANCHER_URL}   ("Log in with Keycloak"; local "admin" uses the rancher-admin password)
MSG
cat <<MSG
  Users     platform-admin, data-dev, etl-dev, no-group
  Password  kubectl -n keycloak get secret ci-users -o json | jq '.data | map_values(@base64d)'

Run the checks: scripts/smoke-test.sh${WITH_RANCHER:+ && scripts/rancher-test.sh}
MSG
