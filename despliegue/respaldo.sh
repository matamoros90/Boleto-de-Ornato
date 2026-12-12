#!/usr/bin/env bash
# Respaldo diario de la base. Deja 14 copias y borra las mas viejas.
#   sudo bash despliegue/respaldo.sh
# Para que corra solo todos los dias a las 2 de la madrugada:
#   sudo crontab -e   y agregar:
#   0 2 * * * /opt/ornato/respaldo.sh >> /var/log/ornato/respaldo.log 2>&1
set -euo pipefail
DESTINO=/var/respaldos/ornato
mkdir -p "$DESTINO"
ARCHIVO="$DESTINO/ornato_$(date +%Y%m%d_%H%M).sql.gz"
sudo -u postgres pg_dump ornato_db | gzip > "$ARCHIVO"
chmod 600 "$ARCHIVO"
ls -1t "$DESTINO"/ornato_*.sql.gz | tail -n +15 | xargs -r rm --
echo "$(date '+%F %T') respaldo en $ARCHIVO ($(du -h "$ARCHIVO" | cut -f1))"
