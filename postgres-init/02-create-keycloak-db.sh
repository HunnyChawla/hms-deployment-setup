#!/usr/bin/env bash
set -euo pipefail

KC_DB="${KEYCLOAK_DB_NAME:-keycloak_db}"
KC_USER="${KEYCLOAK_DB_USER:-keycloak_user}"
KC_PASS="${KEYCLOAK_DB_PASSWORD:-keycloak_pass}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '${KC_USER}') THEN
        CREATE ROLE ${KC_USER} LOGIN PASSWORD '${KC_PASS}';
    END IF;
END
\$\$;

SELECT 'CREATE DATABASE ${KC_DB} OWNER ${KC_USER}'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '${KC_DB}')\gexec

GRANT ALL PRIVILEGES ON DATABASE ${KC_DB} TO ${KC_USER};
EOSQL
