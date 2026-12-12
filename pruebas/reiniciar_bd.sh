#!/usr/bin/env bash
# Deja la base de pruebas como recien instalada. Solo para la computadora.
set -euo pipefail
BD=${1:-ornato_db}
PSQL="psql -h ${PGSOCKET:-/tmp/pgtest} -p ${PGPORT:-5433} -U postgres -q -v ON_ERROR_STOP=1"
DIR="$(cd "$(dirname "$0")/../bd" && pwd)"
$PSQL -c "DROP DATABASE IF EXISTS $BD" -c "CREATE DATABASE $BD" >/dev/null
$PSQL -d "$BD" -c "CREATE EXTENSION IF NOT EXISTS pgcrypto; CREATE EXTENSION IF NOT EXISTS btree_gist" >/dev/null
for f in 01_ddl 02_funciones 03_seed 03b_municipios 04_roles 06_integracion 07_ajustes 09_editar_perfil; do
  $PSQL -d "$BD" -f "$DIR/$f.sql" >/dev/null 2>&1 || { echo "Fallo $f"; exit 1; }
done
echo "Base $BD lista."
