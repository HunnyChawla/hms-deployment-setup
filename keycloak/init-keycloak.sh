#!/usr/bin/env bash
# Idempotently configures client secrets, redirect URIs, and least-privilege service-account
# permissions in the Keycloak "notification-platform" realm without storing secrets in JSON.
set -euo pipefail

KC_URL="${KEYCLOAK_ADMIN_URL:-http://keycloak:8080}"
KC_HEALTH_URL="${KEYCLOAK_HEALTH_URL:-http://keycloak:9000}"
KC_ADMIN_USER="${KC_BOOTSTRAP_ADMIN_USERNAME:-admin}"
KC_ADMIN_PASS="${KC_BOOTSTRAP_ADMIN_PASSWORD:?KC_BOOTSTRAP_ADMIN_PASSWORD is required}"
REALM="${KEYCLOAK_REALM:-notification-platform}"

UI_CLIENT_ID="${KEYCLOAK_CLIENT_ID:-${KEYCLOAK_UI_CLIENT_ID:-notification-ui}}"
UI_CLIENT_SECRET="${KEYCLOAK_CLIENT_SECRET:-${NOTIFICATION_UI_CLIENT_SECRET:?KEYCLOAK_CLIENT_SECRET or NOTIFICATION_UI_CLIENT_SECRET is required}}"
ADMIN_CLIENT_ID="${KEYCLOAK_ADMIN_CLIENT_ID:-notification-admin-sync}"
ADMIN_CLIENT_SECRET="${KEYCLOAK_ADMIN_CLIENT_SECRET:-${NOTIFICATION_ADMIN_SYNC_CLIENT_SECRET:?KEYCLOAK_ADMIN_CLIENT_SECRET or NOTIFICATION_ADMIN_SYNC_CLIENT_SECRET is required}}"
UI_PUBLIC_URL="${NOTIFICATION_UI_PUBLIC_URL:-http://localhost:3002}"

echo "[keycloak-init] Waiting for Keycloak at ${KC_URL}..."
until curl -fsS "${KC_HEALTH_URL}/health/ready" >/dev/null 2>&1 || curl -fsS "${KC_URL}/realms/master/.well-known/openid-configuration" >/dev/null 2>&1; do
  sleep 2
done

ADMIN_TOKEN=$(curl -fsS -X POST "${KC_URL}/realms/master/protocol/openid-connect/token" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -d "grant_type=password" \
  -d "client_id=admin-cli" \
  -d "username=${KC_ADMIN_USER}" \
  -d "password=${KC_ADMIN_PASS}" | jq -r '.access_token')

if [ -z "${ADMIN_TOKEN}" ] || [ "${ADMIN_TOKEN}" = "null" ]; then
  echo "[keycloak-init] Failed to obtain Keycloak master admin token" >&2
  exit 1
fi

auth_header="Authorization: Bearer ${ADMIN_TOKEN}"

get_client_uuid() {
  local client_id="$1"
  curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients?clientId=${client_id}" | jq -r '.[0].id // empty'
}

set_client_secret_and_uris() {
  local client_id="$1"
  local secret="$2"
  local redirect_json="${3:-}"
  local web_origins_json="${4:-}"
  local post_logout="${5:-}"
  local cid
  cid=$(get_client_uuid "${client_id}")
  if [ -z "${cid}" ]; then
    echo "[keycloak-init] Client ${client_id} not found in realm ${REALM}" >&2
    exit 1
  fi

  local payload
  payload=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${cid}")
  payload=$(echo "${payload}" | jq --arg s "${secret}" '.secret = $s')
  if [ -n "${redirect_json}" ]; then
    payload=$(echo "${payload}" | jq --argjson r "${redirect_json}" '.redirectUris = $r')
  fi
  if [ -n "${web_origins_json}" ]; then
    payload=$(echo "${payload}" | jq --argjson w "${web_origins_json}" '.webOrigins = $w')
  fi
  if [ -n "${post_logout}" ]; then
    payload=$(echo "${payload}" | jq --arg p "${post_logout}" '.attributes["post.logout.redirect.uris"] = $p')
  fi

  curl -fsS -X PUT -H "${auth_header}" -H "Content-Type: application/json" \
    -d "${payload}" "${KC_URL}/admin/realms/${REALM}/clients/${cid}" >/dev/null
  echo "[keycloak-init] Configured client ${client_id}"
}

assign_client_roles_to_sa() {
  local sa_client_id="$1"
  local target_client_id="$2"
  shift 2
  local roles=("$@")

  local sa_cid target_cid sa_uid
  sa_cid=$(get_client_uuid "${sa_client_id}")
  target_cid=$(get_client_uuid "${target_client_id}")
  sa_uid=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${sa_cid}/service-account-user" | jq -r '.id')

  local role_objs="[]"
  for role_name in "${roles[@]}"; do
    local role_obj
    if role_obj=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${target_cid}/roles/${role_name}" 2>/dev/null); then
      role_objs=$(echo "${role_objs}" | jq --argjson r "${role_obj}" '. + [$r]')
    else
      echo "[keycloak-init] Warning: role ${role_name} not found on ${target_client_id}; skipping" >&2
    fi
  done

  if [ "${role_objs}" != "[]" ]; then
    curl -fsS -X POST -H "${auth_header}" -H "Content-Type: application/json" \
      -d "${role_objs}" \
      "${KC_URL}/admin/realms/${REALM}/users/${sa_uid}/role-mappings/clients/${target_cid}" >/dev/null
  fi
  echo "[keycloak-init] Assigned roles [${roles[*]}] on ${target_client_id} to ${sa_client_id}"
}

# Ensure organizationsEnabled=true on target realm
REALM_PAYLOAD=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}")
REALM_PAYLOAD=$(echo "${REALM_PAYLOAD}" | jq '.attributes.organizationsEnabled = "true"')
curl -fsS -X PUT -H "${auth_header}" -H "Content-Type: application/json" \
  -d "${REALM_PAYLOAD}" "${KC_URL}/admin/realms/${REALM}" >/dev/null

# Configure BFF UI client and Admin Sync service-account client
# Note: Keycloak stores multi-valued client attributes (like post.logout.redirect.uris)
# separated by "##" rather than spaces.
UI_BASE="${UI_PUBLIC_URL%/}"
UI_CALLBACK="${UI_BASE}/api/auth/keycloak/callback"
if [ "${UI_BASE}" = "http://localhost:3002" ]; then
  UI_REDIRECT_URIS='["http://localhost:3002/api/auth/keycloak/callback"]'
  UI_WEB_ORIGINS='["http://localhost:3002"]'
  UI_POST_LOGOUT_URIS="http://localhost:3002/*"
else
  UI_REDIRECT_URIS="[\"${UI_CALLBACK}\",\"http://localhost:3002/api/auth/keycloak/callback\"]"
  UI_WEB_ORIGINS="[\"${UI_BASE}\",\"http://localhost:3002\"]"
  UI_POST_LOGOUT_URIS="${UI_BASE}/*##http://localhost:3002/*"
fi
set_client_secret_and_uris "${UI_CLIENT_ID}" "${UI_CLIENT_SECRET}" \
  "${UI_REDIRECT_URIS}" \
  "${UI_WEB_ORIGINS}" \
  "${UI_POST_LOGOUT_URIS}"

# Ensure Keycloak 26 built-in "basic" scope (sub claim) and "organization" scope are attached to UI client
UI_CID=$(get_client_uuid "${UI_CLIENT_ID}")
CLIENT_SCOPES_JSON=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/client-scopes")
BASIC_SCOPE_ID=$(echo "${CLIENT_SCOPES_JSON}" | jq -r '.[] | select(.name=="basic") | .id // empty')
if [ -n "${BASIC_SCOPE_ID}" ]; then
  curl -fsS -X PUT -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${UI_CID}/default-client-scopes/${BASIC_SCOPE_ID}" >/dev/null
fi
ORG_SCOPE_ID=$(echo "${CLIENT_SCOPES_JSON}" | jq -r '.[] | select(.name=="organization") | .id // empty')
if [ -n "${ORG_SCOPE_ID}" ]; then
  curl -fsS -X PUT -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${UI_CID}/optional-client-scopes/${ORG_SCOPE_ID}" >/dev/null
fi

set_client_secret_and_uris "${ADMIN_CLIENT_ID}" "${ADMIN_CLIENT_SECRET}"

# Ensure admin sync service account emits assigned realm-management roles in its access tokens
ADMIN_SA_CID=$(get_client_uuid "${ADMIN_CLIENT_ID}")
ADMIN_SA_PAYLOAD=$(curl -fsS -H "${auth_header}" "${KC_URL}/admin/realms/${REALM}/clients/${ADMIN_SA_CID}" | jq '.fullScopeAllowed = true')
curl -fsS -X PUT -H "${auth_header}" -H "Content-Type: application/json" \
  -d "${ADMIN_SA_PAYLOAD}" "${KC_URL}/admin/realms/${REALM}/clients/${ADMIN_SA_CID}" >/dev/null

# Grant Keycloak 26.1 Organization + User + Client management roles to backend admin service account
# (Keycloak 26.1.4 does not have dedicated *-organizations roles; realm-admin / manage-realm governs Organizations API)
assign_client_roles_to_sa "${ADMIN_CLIENT_ID}" "realm-management" \
  "realm-admin" "manage-realm" "view-realm" "view-users" "query-users" "manage-users" "view-clients" "manage-clients"

echo "[keycloak-init] Realm ${REALM} initialization complete."
