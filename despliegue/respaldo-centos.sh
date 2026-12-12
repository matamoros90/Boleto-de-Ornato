#!/bin/bash
# =====================================================================
# respaldo-centos.sh - Respaldo diario de la base del Boleto de Ornato.
#
# Se instala como /usr/local/bin/ornato-respaldo.sh y lo corre el timer
# ornato-respaldo.timer cada dia a las 2:00 (y al encender la maquina si
# estaba apagada a esa hora). Guarda 14 copias en /var/respaldos/ornato.
#
#   sudo /usr/local/bin/ornato-respaldo.sh            respalda ahora
#   sudo /usr/local/bin/ornato-respaldo.sh --probar   restaura el ultimo
#                                                     respaldo en una base
#                                                     temporal y cuenta filas
#                                                     (solo en la HP: la VM
#                                                     en respaldo es de lectura)
# Cada corrida deja dos archivos: la base (ornato_*) y los roles (globales_*).
# =====================================================================
set -euo pipefail

DESTINO=/var/respaldos/ornato
CONSERVAR=14

pg() { runuser -u postgres -- "$@"; }

# ---------------------------------------------------------------------
# Prueba de restauracion
# ---------------------------------------------------------------------
if [ "${1:-}" = "--probar" ]; then
    ULTIMO=$(ls -1t "$DESTINO"/ornato_*.sql.gz 2>/dev/null | head -n 1 || true)
    [ -n "$ULTIMO" ] || { echo "No hay respaldos en $DESTINO" >&2; exit 1; }
    PRUEBA=ornato_prueba_restauracion
    pg dropdb --if-exists "$PRUEBA"
    pg createdb "$PRUEBA"
    trap 'pg dropdb --if-exists "$PRUEBA"' EXIT
    zcat "$ULTIMO" | pg psql -q -v ON_ERROR_STOP=1 -d "$PRUEBA" > /dev/null
    pg psql -At -d "$PRUEBA" -c "SELECT 'municipios=' || count(*) FROM ornato.municipio UNION ALL SELECT 'boletos=' || count(*) FROM ornato.boleto"
    echo "Restauracion de prueba OK con $ULTIMO"
    exit 0
fi

# ---------------------------------------------------------------------
# Respaldo
# ---------------------------------------------------------------------
install -d -m 700 "$DESTINO"
umask 077
SELLO=$(date +%Y%m%d_%H%M)
BD="$DESTINO/ornato_$SELLO.sql.gz"
GLOBALES="$DESTINO/globales_$SELLO.sql.gz"
trap 'rm -f "$BD.tmp" "$GLOBALES.tmp"' EXIT

pg pg_dump ornato_db | gzip > "$BD.tmp"
gzip -t "$BD.tmp"
zcat "$BD.tmp" | tail -n 5 | grep -q "dump complete" || { echo "El respaldo quedo incompleto" >&2; exit 1; }
mv "$BD.tmp" "$BD"

pg pg_dumpall --globals-only | gzip > "$GLOBALES.tmp"
gzip -t "$GLOBALES.tmp"
mv "$GLOBALES.tmp" "$GLOBALES"

for prefijo in ornato globales; do
    ls -1t "$DESTINO/${prefijo}_"*.sql.gz 2>/dev/null | tail -n +$((CONSERVAR + 1)) | xargs -r rm -- || true
done

echo "$(date '+%F %T') respaldo OK: $BD ($(du -h "$BD" | cut -f1))"
