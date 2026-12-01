#!/bin/bash
set -euo pipefail

TPA_NAMESPACE="trusted-profile-analyzer"
TPA_APP="server-trusted-profile-analyzer"
KEYCLOAK_APP="sso-trusted-profile-analyzer"
OIDC_SECRET_NAME="oidc-cli"
OIDC_CLIENT_ID="cli"
OIDC_REALM="trustify"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GIT_COMMIT="$(git -C "${SCRIPT_DIR}" rev-parse HEAD)"
GIT_REMOTE="$(git -C "${SCRIPT_DIR}" remote get-url origin)"
GIT_REMOTE_ENCODED="$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "${GIT_REMOTE}")"

LABELS="labels.stage=build"
LABELS="${LABELS}&labels.component=spring-boot-lw-poc"
LABELS="${LABELS}&labels.upstream-source-url=${GIT_REMOTE_ENCODED}"
LABELS="${LABELS}&labels.upstream-source-ref=${GIT_COMMIT}"

# --- 1) Ask for the filename ---
if [[ $# -ge 1 ]]; then
  SBOM_FILE="$1"
else
  read -rp "Path to SBOM file: " SBOM_FILE
fi

if [[ ! -f "$SBOM_FILE" ]]; then
  echo "Error: file not found: $SBOM_FILE"
  exit 1
fi

FILE_SIZE=$(du -h "$SBOM_FILE" | cut -f1)
echo "Using SBOM: $SBOM_FILE ($FILE_SIZE)"

# --- 2) Gather cluster info ---
echo "Retrieving OpenShift ingress domain..."
INGRESS_DOMAIN=$(oc get ingresscontroller.operator.openshift.io default \
  -n openshift-ingress-operator \
  -o jsonpath='{.status.domain}')
if [[ -z "$INGRESS_DOMAIN" ]]; then
  echo "Error: could not read the default ingress domain"
  exit 1
fi
echo "Ingress domain: $INGRESS_DOMAIN"

TPA_URL="https://${TPA_APP}.${INGRESS_DOMAIN}"
echo "TPA endpoint: $TPA_URL"

KC_TOKEN_URL="https://${KEYCLOAK_APP}.${INGRESS_DOMAIN}/realms/${OIDC_REALM}/protocol/openid-connect/token"
echo "Token endpoint: $KC_TOKEN_URL"

echo "Retrieving OIDC client secret..."
CLIENT_SECRET=$(oc get secret "$OIDC_SECRET_NAME" -n "$TPA_NAMESPACE" -o jsonpath='{.data.client-secret}' | base64 --decode)

# --- 3) Get authentication token ---
echo "Requesting access token..."
RESPONSE=$(curl -sSk "$KC_TOKEN_URL" \
  -d "grant_type=client_credentials&client_id=${OIDC_CLIENT_ID}&client_secret=${CLIENT_SECRET}")

TOKEN=$(echo "$RESPONSE" | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])' 2>/dev/null) || {
  echo "Error: failed to obtain access token"
  echo "Response: ${RESPONSE:0:300}"
  exit 1
}
echo "Access token obtained."

# --- 4) Upload the SBOM ---
echo "Uploading $SBOM_FILE to ${TPA_URL}/api/v3/sbom ..."
echo "Labels: ${LABELS}"
HTTP_CODE=$(curl -sk -X POST \
  "${TPA_URL}/api/v3/sbom?${LABELS}" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  --data-binary "@${SBOM_FILE}" \
  -o /tmp/tpa-response.json \
  -w "%{http_code}") || true

echo "HTTP response: ${HTTP_CODE:-unknown}"

if [[ "$HTTP_CODE" =~ ^2 ]]; then
  echo "Upload successful."
elif [[ "$HTTP_CODE" == "504" || -z "$HTTP_CODE" || "$HTTP_CODE" == "000" ]]; then
  echo "Route timed out but upload likely completed — server continues processing."
else
  echo "Upload failed (HTTP $HTTP_CODE)."
  cat /tmp/tpa-response.json 2>/dev/null || true
  exit 1
fi

echo ""
echo "Done."
