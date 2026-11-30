#!/bin/sh
# Runs once, when the database volume is first created. The migrator (the
# POSTGRES_USER) owns the schema; the application role may only read and
# write data, so runtime roles cannot migrate (02, Configuration and capacity).
set -eu
app_password="$(cat "$APP_PASSWORD_FILE")"
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" -v app_password="$app_password" <<'SQL'
CREATE ROLE signalcraft_app LOGIN PASSWORD :'app_password';
GRANT CONNECT ON DATABASE signalcraft TO signalcraft_app;
GRANT USAGE ON SCHEMA public TO signalcraft_app;
ALTER DEFAULT PRIVILEGES FOR ROLE signalcraft_migrator IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO signalcraft_app;
ALTER DEFAULT PRIVILEGES FOR ROLE signalcraft_migrator IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO signalcraft_app;
SQL

#
# ============================================================================
# GLOSSARY: 01-app-role.sh
# ============================================================================
#
# 01-app-role.sh (this file)
#   (no methods)              Runs once, when the database volume is first created.
