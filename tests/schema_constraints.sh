#!/usr/bin/env bash
set -euo pipefail
compose=(docker compose -f "$1")
"${compose[@]}" up -d --wait --wait-timeout 45 testdb
database="sc_constraints_${BASHPID}"
cleanup() { "${compose[@]}" exec -T testdb dropdb -U postgres --if-exists "$database" >/dev/null; }
trap cleanup EXIT
trap 'exit 124' TERM INT
"${compose[@]}" exec -T testdb createdb -U postgres "$database"
"${compose[@]}" exec -T testdb psql -U postgres -d "$database" -v ON_ERROR_STOP=1 < "design specifications/08_schema.sql"
"${compose[@]}" exec -T testdb psql -U postgres -d "$database" -v ON_ERROR_STOP=1 < "design specifications/08_schema_tests.sql"
