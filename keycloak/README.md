# Keycloak Configuration for Technesian Notification Platform

This directory contains the repeatable, secret-free Keycloak 26.1.4 realm definition and initialization script for the `notification-platform` realm using **Keycloak Organizations** for multi-tenant isolation.

## Files

- `notification-platform-realm.json`: Defines the `notification-platform` realm (`organizationsEnabled: true`), the `organization` OIDC client scope (`oidc-organization-membership-mapper`), global `platform_admin` role, `notification-api` resource server, `notification-ui` (OIDC Authorization Code + PKCE `S256`), and `notification-admin-sync` (least-privilege Keycloak Admin API client).
- `notification-realm.json`: Legacy `notification` realm retained only for transitional rollback reference.
- `init-keycloak.sh`: Idempotent post-startup script that binds environment-specific client secrets, redirect URIs, `organizationsEnabled=true`, and `realm-management` organization/user/client roles via the Keycloak Admin REST API.

## Role Scoping Rules

- **Global role**: `platform_admin` (realm role + `notification-api` composite role).
- **Organization-scoped roles**: `tenant_admin`, `tenant_operator`, `tenant_viewer`. In Keycloak 26.1.4, organizations represent verified tenant memberships (`organization` JWT claim), while per-organization roles are stored per `(user_id, tenant_id)` in `notification_db.workspace_membership` and strictly intersected with the verified `organization` claim so tenant roles can never leak across organizations.
- **External applications**: Each integration receives its own OAuth2 `client_credentials` client mapped to one tenant in `tenant_integrations`.

## Security Rules

- **Never** commit real client secrets, admin passwords, or private keys into `notification-platform-realm.json`.
- Always pass `KC_BOOTSTRAP_ADMIN_PASSWORD`, `KEYCLOAK_CLIENT_SECRET`, and `KEYCLOAK_ADMIN_CLIENT_SECRET` via environment variables / secret manager.
- In production, use `start --optimized` behind TLS termination rather than `start-dev`.
