#!/usr/bin/env bash
# Pide o renueva el certificado cuando el dominio ya apunta al servidor.
#   sudo bash despliegue/certificado.sh ornato-umg.dpdns.org [TOKEN_DE_CLOUDFLARE]
set -euo pipefail
DOMINIO=${1:?Uso: sudo bash certificado.sh TU-DOMINIO [TOKEN_DE_CLOUDFLARE]}
TOKEN=${2:-}
[ "$(id -u)" -eq 0 ] || { echo "Ejecutelo con sudo."; exit 1; }

if [ -n "$TOKEN" ]; then
    install -d -m 700 /root/.secrets
    printf 'dns_cloudflare_api_token = %s\n' "$TOKEN" > /root/.secrets/cloudflare.ini
    chmod 600 /root/.secrets/cloudflare.ini
fi

if [ -f /root/.secrets/cloudflare.ini ]; then
    certbot certonly --dns-cloudflare \
        --dns-cloudflare-credentials /root/.secrets/cloudflare.ini \
        --dns-cloudflare-propagation-seconds 30 \
        -d "$DOMINIO" --non-interactive --agree-tos --register-unsafely-without-email
else
    certbot certonly --nginx -d "$DOMINIO" --non-interactive --agree-tos \
        --register-unsafely-without-email
fi

rm -f /etc/nginx/sites-enabled/ornato-inicial
ln -sf /etc/nginx/sites-available/ornato /etc/nginx/sites-enabled/ornato
nginx -t && systemctl reload nginx
systemctl enable --now certbot.timer >/dev/null 2>&1 || true
echo "Listo: https://$DOMINIO"
