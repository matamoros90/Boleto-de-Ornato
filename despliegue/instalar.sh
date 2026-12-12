#!/usr/bin/env bash
# =====================================================================
# Instalacion del Boleto de Ornato en un servidor Debian 13 sin entorno
# grafico. Se ejecuta como root, una sola vez, desde la carpeta del
# proyecto:
#
#   sudo bash despliegue/instalar.sh ornato-umg.dpdns.org TOKEN_DE_CLOUDFLARE
#
# El token es opcional. Si se da, el certificado se pide por DNS y funciona
# aunque la nube naranja de Cloudflare este encendida. Si no se da, se pide
# por HTTP y el dominio debe apuntar directo al servidor (nube gris).
#
# Lo que hace, en orden:
#   1. Instala PostgreSQL 17, Java 21, Nginx y las herramientas.
#   2. Crea la base, el usuario app_ornato y corre los scripts 01 a 07.
#   3. Compila el backend y lo deja como servicio de systemd.
#   4. Publica el frontend y configura Nginx con HTTPS.
#   5. Deja el cortafuegos con solo 22, 80 y 443 abiertos.
#
# No borra nada: si la base ya existe, se detiene y avisa.
# =====================================================================
set -euo pipefail

DOMINIO=${1:-}
TOKEN_CF=${2:-}
if [ -z "$DOMINIO" ]; then
    echo "Uso: sudo bash despliegue/instalar.sh TU-DOMINIO [TOKEN_DE_CLOUDFLARE]"
    echo "Ejemplo: sudo bash despliegue/instalar.sh ornato-umg.dpdns.org"
    exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
    echo "Ejecutelo con sudo."
    exit 1
fi

RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
echo "== Proyecto en $RAIZ, dominio $DOMINIO"

# ---------------------------------------------------------------------
# 1. Paquetes
# ---------------------------------------------------------------------
echo "== 1/6 Instalando paquetes"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq postgresql postgresql-contrib \
    openjdk-21-jdk-headless maven nginx certbot python3-certbot-nginx \
    python3-certbot-dns-cloudflare ufw ca-certificates openssl curl

VERSION_PG=$(psql --version | grep -oE '[0-9]+' | head -1)
echo "   PostgreSQL $VERSION_PG instalado"
if [ "$VERSION_PG" -lt 16 ]; then
    echo "   Se esperaba PostgreSQL 16 o superior."
    exit 1
fi

# ---------------------------------------------------------------------
# 2. Base de datos
# ---------------------------------------------------------------------
echo "== 2/6 Creando la base de datos"
if sudo -u postgres psql -lqt | cut -d\| -f1 | grep -qw ornato_db; then
    echo "   La base ornato_db ya existe. Borrela a mano si quiere reinstalar."
    exit 1
fi

CLAVE_BD=$(openssl rand -base64 24 | tr -d '/+=')
CLAVE_CIFRADO=$(openssl rand -base64 48)
CLAVE_ADMIN=$(openssl rand -base64 12 | tr -d '/+=')

sudo -u postgres psql -q -c "CREATE DATABASE ornato_db ENCODING 'UTF8';"
sudo -u postgres psql -q -d ornato_db \
    -c "CREATE EXTENSION IF NOT EXISTS pgcrypto;" \
    -c "CREATE EXTENSION IF NOT EXISTS btree_gist;"

for f in 01_ddl 02_funciones 03_seed 03b_municipios 04_roles 06_integracion 07_ajustes 08_varios_boletos 09_editar_perfil; do
    echo "   -> $f.sql"
    sudo -u postgres psql -q -v ON_ERROR_STOP=1 -d ornato_db -f "$RAIZ/bd/$f.sql"
done

sudo -u postgres psql -q -d ornato_db -c "ALTER ROLE app_ornato PASSWORD '$CLAVE_BD';"
# Se cambia la clave del administrador sembrado por una al azar.
sudo -u postgres psql -q -d ornato_db -c \
    "UPDATE ornato.usuario SET contrasena_hash = crypt('$CLAVE_ADMIN', gen_salt('bf', 10)) WHERE correo = 'admin@ornato.demo';"

# PostgreSQL solo escucha en la propia maquina.
CONF=$(sudo -u postgres psql -Atqc "SHOW config_file")
sed -i "s/^#\?listen_addresses.*/listen_addresses = 'localhost'/" "$CONF"
systemctl restart postgresql

# ---------------------------------------------------------------------
# 3. Backend
# ---------------------------------------------------------------------
echo "== 3/6 Compilando el backend (tarda unos minutos la primera vez)"
id -u ornato >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin ornato
install -d -o ornato -g ornato /opt/ornato /var/log/ornato
install -d -m 750 /etc/ornato

( cd "$RAIZ/backend" && mvn -q -B -DskipTests package )
install -o ornato -g ornato -m 640 "$RAIZ/backend/target/ornato.jar" /opt/ornato/ornato.jar

cat > /etc/ornato/ornato.env <<ENV
ORNATO_BD_URL=jdbc:postgresql://localhost:5432/ornato_db
ORNATO_BD_USUARIO=app_ornato
ORNATO_BD_CLAVE=$CLAVE_BD
ORNATO_CLAVE_CIFRADO=$CLAVE_CIFRADO
ORNATO_WEBHOOK_SECRETO=
ORNATO_MODO_PRUEBA=true
ORNATO_URL_PUBLICA=https://$DOMINIO
ORNATO_COOKIE_SEGURA=true
ENV
chmod 600 /etc/ornato/ornato.env
chown root:ornato /etc/ornato/ornato.env

install -m 644 "$RAIZ/despliegue/ornato.service" /etc/systemd/system/ornato.service
systemctl daemon-reload
systemctl enable --now ornato
sleep 8
systemctl is-active --quiet ornato || { journalctl -u ornato -n 40 --no-pager; exit 1; }
echo "   Servicio arriba"

# ---------------------------------------------------------------------
# 4. Frontend
# ---------------------------------------------------------------------
echo "== 4/6 Publicando el sitio"
install -d /var/www/ornato
cp -r "$RAIZ/web/." /var/www/ornato/
# La pasarela simulada no se publica: el pago de verdad ocurre fuera.
rm -f /var/www/ornato/pasarela-simulada.html /var/www/ornato/js/pasarela-simulada.js
chown -R www-data:www-data /var/www/ornato
find /var/www/ornato -type f -exec chmod 644 {} \;
find /var/www/ornato -type d -exec chmod 755 {} \;

# ---------------------------------------------------------------------
# 5. Nginx y certificado
# ---------------------------------------------------------------------
echo "== 5/6 Configurando Nginx"

# Rangos de Cloudflare, para que los registros y el limite de peticiones
# vean la IP real cuando la nube naranja este encendida.
{
    echo "# Generado por instalar.sh"
    for url in https://www.cloudflare.com/ips-v4 https://www.cloudflare.com/ips-v6; do
        curl -fsS --max-time 10 "$url" 2>/dev/null | while read -r rango; do
            [ -n "$rango" ] && echo "set_real_ip_from $rango;"
        done
    done
    echo "real_ip_header CF-Connecting-IP;"
} > /etc/nginx/snippets/cloudflare.conf
if [ "$(wc -l < /etc/nginx/snippets/cloudflare.conf)" -lt 3 ]; then
    echo "# No se pudieron bajar los rangos de Cloudflare; no hace falta con la nube gris." \
        > /etc/nginx/snippets/cloudflare.conf
fi

sed "s/ornato\.ejemplo\.gt/$DOMINIO/g" "$RAIZ/despliegue/nginx-ornato.conf" \
    > /etc/nginx/sites-available/ornato
ln -sf /etc/nginx/sites-available/ornato /etc/nginx/sites-enabled/ornato
rm -f /etc/nginx/sites-enabled/default

# Primero un sitio simple en HTTP, para no dejar Nginx caido si falla el certificado.
cat > /etc/nginx/sites-available/ornato-inicial <<CONF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMINIO;
    root /var/www/ornato;
    index index.html;
    location /api/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
CONF
ln -sf /etc/nginx/sites-available/ornato-inicial /etc/nginx/sites-enabled/ornato-inicial
rm -f /etc/nginx/sites-enabled/ornato
nginx -t && systemctl reload nginx

echo "   Pidiendo el certificado a Let's Encrypt"
CERTIFICADO=no
if [ -n "$TOKEN_CF" ]; then
    # Por DNS: funciona con la nube naranja encendida o apagada.
    install -d -m 700 /root/.secrets
    printf 'dns_cloudflare_api_token = %s\n' "$TOKEN_CF" > /root/.secrets/cloudflare.ini
    chmod 600 /root/.secrets/cloudflare.ini
    if certbot certonly --dns-cloudflare \
            --dns-cloudflare-credentials /root/.secrets/cloudflare.ini \
            --dns-cloudflare-propagation-seconds 30 \
            -d "$DOMINIO" --non-interactive --agree-tos \
            --register-unsafely-without-email --quiet; then
        CERTIFICADO=si
    fi
else
    # Por HTTP: el dominio debe apuntar directo al servidor (nube gris).
    if certbot certonly --nginx -d "$DOMINIO" --non-interactive --agree-tos \
            --register-unsafely-without-email --quiet; then
        CERTIFICADO=si
    fi
fi

if [ "$CERTIFICADO" = "si" ]; then
    rm -f /etc/nginx/sites-enabled/ornato-inicial
    ln -sf /etc/nginx/sites-available/ornato /etc/nginx/sites-enabled/ornato
    nginx -t && systemctl reload nginx
    systemctl enable --now certbot.timer >/dev/null 2>&1 || true
    echo "   HTTPS activo y renovacion automatica encendida"
else
    echo "   No se pudo emitir el certificado. El sitio queda en HTTP."
    echo "   Revise que el dominio ya apunte a este servidor y vuelva a intentar:"
    echo "     sudo bash despliegue/certificado.sh $DOMINIO [TOKEN]"
fi

# ---------------------------------------------------------------------
# 6. Cortafuegos
# ---------------------------------------------------------------------
echo "== 6/6 Cortafuegos"
ufw --force reset >/dev/null
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow 22/tcp  >/dev/null
ufw allow 80/tcp  >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null

cat <<FIN

=====================================================================
 Listo. El sitio esta en https://$DOMINIO

 Administrador:  admin@ornato.demo
 Contrasena:     $CLAVE_ADMIN

 Guarde esa contrasena ahora: no vuelve a mostrarse.
 Las claves de la base y del cifrado quedaron en /etc/ornato/ornato.env

 El modo de prueba esta ENCENDIDO: se paga con la tarjeta
 4242 4242 4242 4242 (aprueba) o 4000 0000 0000 0002 (rechaza).
 Para cobros de verdad: ponga ORNATO_MODO_PRUEBA=false y el secreto
 del webhook en /etc/ornato/ornato.env, y reinicie con
 systemctl restart ornato

 Comprobaciones rapidas:
   systemctl status ornato
   curl -s https://$DOMINIO/api/salud
   tail -f /var/log/ornato/ornato.log
=====================================================================
FIN
