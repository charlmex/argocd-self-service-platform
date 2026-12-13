# Rancher helpers for scripts/smoke-test.sh and scripts/rancher-test.sh.
# Source it after defining KEYCLOAK (the realm URL), cred and die.
#
# Logging in to Rancher through Keycloak takes a browser: Rancher's client
# only allows the authorization code flow. These functions do what the
# browser does: open Keycloak's login page, submit the form, take the code
# from the redirect back to Rancher, and hand it to Rancher's login API.

RANCHER_URL=${RANCHER_URL:-https://localhost:9443}
declare -A rancher_tokens=()

# rancher_login USER: log USER in to Rancher. Sets $rstatus (the HTTP status of
# Rancher's login API: 201 means logged in) and $rtoken.
rancher_login() {
  local jar page action loc code out
  rtoken="" rstatus=""
  jar=$(mktemp)
  page=$(curl -fsS -c "$jar" -b "$jar" -G "$KEYCLOAK/protocol/openid-connect/auth" \
    --data-urlencode client_id=rancher --data-urlencode response_type=code \
    --data-urlencode "scope=openid profile email" --data-urlencode state=ci \
    --data-urlencode "redirect_uri=$RANCHER_URL/verify-auth")
  action=$(grep -oE 'action="[^"]*login-actions/authenticate[^"]*"' <<<"$page" | head -1 |
    sed -e 's/^action="//' -e 's/"$//' -e 's/&amp;/\&/g')
  [[ -n $action ]] || { rm -f "$jar"; die "no login form on Keycloak's page for the rancher client"; }
  loc=$(curl -sS -c "$jar" -b "$jar" -o /dev/null -w '%{redirect_url}' "$action" \
    --data-urlencode "username=$1" --data-urlencode "password=$(cred "$1")")
  rm -f "$jar"
  code=$(sed -n 's/.*[?&]code=\([^&]*\).*/\1/p' <<<"$loc")
  [[ -n $code ]] || die "Keycloak did not send $1 back to Rancher with a code: '$loc'"
  out=$(curl -ksS --retry 5 --retry-delay 3 --retry-all-errors -w '\n%{http_code}' "$RANCHER_URL/v1-public/login" \
    -H 'Content-Type: application/json' \
    --data "$(jq -n --arg c "$code" '{type: "keyCloakOIDCProvider", code: $c, responseType: "json", description: "ci"}')")
  rstatus=${out##*$'\n'}
  [[ $rstatus == 201 ]] && rtoken=$(jq -r .token <<<"${out%$'\n'*}")
  return 0
}

# ras USER METHOD PATH [JSON]: call Rancher's API as USER (logging in once).
# Sets $status and $body.
ras() {
  if [[ -z ${rancher_tokens[$1]:-} ]]; then
    rancher_login "$1"
    [[ $rstatus == 201 ]] || die "$1 could not log in to Rancher: HTTP $rstatus"
    rancher_tokens[$1]=$rtoken
  fi
  local out
  out=$(curl -ksS --retry 5 --retry-delay 3 --retry-all-errors -w '\n%{http_code}' -X "$2" "$RANCHER_URL$3" \
    -H "Authorization: Bearer ${rancher_tokens[$1]}" -H 'Content-Type: application/json' \
    ${4:+--data "$4"})
  status=${out##*$'\n'}
  body=${out%$'\n'*}
}

# namespace NAME PROJECT [ENFORCE]: a Namespace in a Rancher project, as the
# Rancher UI creates it.
namespace() {
  jq -n --arg n "$1" --arg p "${2:+local:$2}" --arg e "${3:-baseline}" '{
    apiVersion: "v1", kind: "Namespace",
    metadata: {
      name: $n,
      annotations: (if $p == "" then {} else {"field.cattle.io/projectId": $p} end),
      labels: {"pod-security.kubernetes.io/enforce": $e}
    }}'
}
