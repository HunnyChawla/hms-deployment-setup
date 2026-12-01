#!/usr/bin/env bash
set -euo pipefail

NOTIF_DB="${NOTIFICATION_DB_NAME:-notification_db}"
NOTIF_USER="${NOTIFICATION_DB_USER:-notification_user}"
NOTIF_PASS="${NOTIFICATION_DB_PASSWORD:-notification_pass}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '${NOTIF_USER}') THEN
        CREATE ROLE ${NOTIF_USER} LOGIN PASSWORD '${NOTIF_PASS}';
    END IF;
END
\$\$;

SELECT 'CREATE DATABASE ${NOTIF_DB} OWNER ${NOTIF_USER}'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '${NOTIF_DB}')\gexec

GRANT ALL PRIVILEGES ON DATABASE ${NOTIF_DB} TO ${NOTIF_USER};
EOSQL
