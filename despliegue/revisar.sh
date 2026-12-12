#!/usr/bin/env bash
# Revision rapida del servidor. No cambia nada, solo informa.
#   sudo bash despliegue/revisar.sh ornato-umg.dpdns.org
DOMINIO=${1:-}
ok()    { printf '  \033[32mOK\033[0m   %s\n' "$1"; }
mal()   { printf '  \033[31mMAL\033[0m  %s\n' "$1"; }
nota()  { printf '       %s\n' "$1"; }

echo "== Servicios"
systemctl is-active --quiet postgresql && ok "PostgreSQL encendido" || mal "PostgreSQL apagado"
systemctl is-active --quiet ornato     && ok "Backend encendido"    || mal "Backend apagado: journalctl -u ornato -n 40"
systemctl is-active --quiet nginx      && ok "Nginx encendido"      || mal "Nginx apagado"

echo "== Base de datos"
M=$(sudo -u postgres psql -Atqd ornato_db -c "SELECT count(*) FROM ornato.municipio" 2>/dev/null)
[ "$M" = "340" ] && ok "340 municipios cargados" || mal "Municipios cargados: ${M:-ninguno} (deberian ser 340)"
P=$(sudo -u postgres psql -Atqd ornato_db -c "SELECT count(*) FROM ornato.plazo_pago" 2>/dev/null)
[ "${P:-0}" -ge 1 ] 2>/dev/null && ok "Plazos de pago configurados: $P" || mal "Sin plazos de pago"
sudo -u postgres psql -Atqd ornato_db -c \
  "SELECT 1 FROM ornato.usuario WHERE correo='admin@ornato.demo' AND contrasena_hash=crypt('(pon tu contraseña)',contrasena_hash)" \
  2>/dev/null | grep -q 1 && mal "El administrador tiene la clave de ejemplo" || ok "El administrador no usa la clave de ejemplo"

echo "== Aplicacion"
S=$(curl -s --max-time 5 http://127.0.0.1:8080/api/salud)
echo "$S" | grep -q '"ok":true' && ok "La API responde" || mal "La API no responde: $S"

echo "== Puertos abiertos"
ss -ltn 2>/dev/null | grep -q '127.0.0.1:8080' && ok "El backend solo escucha adentro" || mal "El backend escucha hacia afuera"
ss -ltn 2>/dev/null | grep -qE '(127.0.0.1|localhost):5432' && ok "PostgreSQL solo escucha adentro" || nota "Revise listen_addresses en postgresql.conf"

if [ -n "$DOMINIO" ]; then
  echo "== Sitio publico"
  C=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "https://$DOMINIO/")
  [ "$C" = "200" ] && ok "https://$DOMINIO responde" || mal "https://$DOMINIO devolvio $C"
  curl -s --max-time 10 "https://$DOMINIO/api/salud" | grep -q '"ok":true' \
     && ok "La API responde por el dominio" || mal "La API no responde por el dominio"
  F=$(sudo certbot certificates 2>/dev/null | grep -A2 "$DOMINIO" | grep "Expiry" | head -1)
  [ -n "$F" ] && ok "Certificado: $F" || nota "Sin certificado todavia"
fi

echo "== Modo"
grep -q 'ORNATO_MODO_PRUEBA=true' /etc/ornato/ornato.env 2>/dev/null \
  && nota "Modo de prueba ENCENDIDO: se paga con la tarjeta 4242 4242 4242 4242" \
  || nota "Modo de prueba apagado: se usa la pasarela real"
