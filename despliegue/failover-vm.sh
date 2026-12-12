#!/bin/bash
# =====================================================================
# failover-vm.sh - Convierte a la VM en el servidor principal del Boleto
# de Ornato cuando la HP dejo de funcionar.
#
# Se instala en la VM (CentOS) como /usr/local/bin/failover.sh y se corre
# a mano:
#   sudo /usr/local/bin/failover.sh --simulacro   Ensayo sin riesgo: arranca Nginx y la API
#                                  contra la BD (aun en solo lectura), prueba
#                                  y los apaga. No promueve ni abre el tunel.
#   sudo /usr/local/bin/failover.sh               Falla real: promueve la BD y enciende
#                                  Nginx, la API y el tunel de Cloudflare.
#   sudo /usr/local/bin/failover.sh --forzar      Igual, aunque la HP todavia responda
#                                  (puede dividir los datos; solo si la HP
#                                  quedo sin red y no se va a recuperar).
# =====================================================================
set -u

HP_IP="100.94.49.29"                      # HP por Tailscale
DOMINIO="ornato.so10904104404.dpdns.org"
MODO="${1:-}"

ok()    { echo "  [ok]    $*"; }
aviso() { echo "  [aviso] $*"; }
falla() { echo "  [FALLA] $*" >&2; exit 1; }
psql_pg() { runuser -u postgres -- psql -Atq -d ornato_db "$@"; }

# Espera hasta que una URL responda (maximo $2 segundos).
esperar_url() {
    local url="$1" limite="${2:-40}" t=0
    until curl -fsS -o /dev/null --max-time 5 "$url" 2>/dev/null; do
        t=$((t + 2))
        [ "$t" -ge "$limite" ] && return 1
        sleep 2
    done
}

[ "$(id -u)" -eq 0 ] || falla "Corre con sudo: sudo /usr/local/bin/failover.sh"
case "$MODO" in
    ""|--simulacro|--forzar) ;;
    *) falla "Opcion no valida: $MODO" ;;
esac

# ---------------------------------------------------------------------
# Simulacro: prueba todo menos la promocion y el tunel
# ---------------------------------------------------------------------
if [ "$MODO" = "--simulacro" ]; then
    echo "== SIMULACRO: no promueve la BD ni abre el tunel"
    trap 'systemctl stop ornato nginx 2>/dev/null; echo "  (nginx y ornato apagados de nuevo)"' EXIT
    systemctl start nginx ornato || falla "No arrancaron nginx/ornato (journalctl -u ornato -u nginx -n 30)"
    esperar_url "http://127.0.0.1:8080/api/salud" 60 || falla "La API no responde (sudo tail -n 40 /var/log/ornato/ornato.log)"
    ok "La API responde en 127.0.0.1:8080"
    esperar_url "http://127.0.0.1:8008/api/salud" 10 || falla "Nginx no llega a la API"
    ok "Nginx entrega la API en 127.0.0.1:8008"
    esperar_url "http://127.0.0.1:8008/" 10 || falla "Nginx no entrega la pagina de inicio"
    ok "Nginx entrega las paginas"
    esperar_url "http://127.0.0.1:8008/api/boletos/000000000000/qr.png" 10 || falla "El QR no se genera"
    ok "El QR se genera"
    if [ "$(psql_pg -c 'SELECT pg_is_in_recovery()')" = "t" ]; then
        ok "La BD sigue como respaldo (solo lectura)"
    else
        aviso "La BD de la VM ya NO esta en modo respaldo"
    fi
    echo "== SIMULACRO TERMINADO SIN ERRORES"
    exit 0
fi

# ---------------------------------------------------------------------
# Falla real
# ---------------------------------------------------------------------
echo "== FALLA REAL: la VM pasa a ser el servidor principal"

[ "$(psql_pg -c 'SELECT pg_is_in_recovery()')" = "t" ] \
    || falla "La BD de la VM ya es principal: no hay nada que promover"
ok "La BD de la VM esta en modo respaldo"

pg_isready -q -h "$HP_IP" -p 5432 -t 3
if [ "$?" -le 1 ]; then
    [ "$MODO" = "--forzar" ] \
        || falla "La HP sigue respondiendo en $HP_IP. Si solo perdio internet NO promuevas: se dividirian los datos. Para forzar: sudo /usr/local/bin/failover.sh --forzar"
    aviso "La HP responde, pero se continua por --forzar"
else
    ok "La HP no responde en $HP_IP:5432"
fi

runuser -u postgres -- psql -Atq -c "SELECT pg_promote(true, 60);" > /dev/null \
    || falla "pg_promote fallo"
[ "$(psql_pg -c 'SELECT pg_is_in_recovery()')" = "f" ] \
    || falla "La BD no salio del modo respaldo"
ok "BD promovida: ya acepta escrituras"

systemctl enable --now nginx ornato || falla "No arrancaron nginx/ornato"
esperar_url "http://127.0.0.1:8080/api/salud" 60 || falla "La API no responde (sudo tail -n 40 /var/log/ornato/ornato.log)"
esperar_url "http://127.0.0.1:8008/" 10 || falla "Nginx no responde"
ok "API y Nginx arriba en la VM"

if systemctl is-active --quiet automatas; then
    ok "Automatas ya corre en la VM"
elif systemctl start automatas; then
    ok "Automatas arrancado en la VM"
else
    aviso "Automatas no arranco: revisa systemctl status automatas"
fi

systemctl enable --now cloudflared || falla "No arranco cloudflared"
if esperar_url "https://$DOMINIO/api/salud" 90; then
    ok "Publico: https://$DOMINIO responde desde la VM"
else
    aviso "Aun no responde por internet; revisa: systemctl status cloudflared"
fi

cat <<'MSG'

La VM es ahora el servidor principal.
  * Los usuarios deben iniciar sesion una vez mas (las sesiones eran de la HP).
  * Cuando la HP vuelva (aparecera en Tailscale) APAGALA DEL SERVICIO YA:
        ssh -t matamoros@so1-hp 'sudo systemctl disable --now cloudflared ornato nginx'
    Si no, la HP y la VM atienden a la vez con datos distintos.
  * Despues hay que volver a sembrar la HP desde la VM (pg_basebackup).
MSG
