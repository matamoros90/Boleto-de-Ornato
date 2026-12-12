# Guía para subir el Boleto de Ornato al servidor

Todo el sistema queda en un solo servidor Debian 13: la base de datos, la API y el
sitio web. No hace falta nada más contratado.

**Tiempo estimado:** 15 minutos del dominio y unos 20 del servidor, casi todos
esperando a que compile.

---

## Lo que necesitas antes de empezar

- El archivo `Boleto_Ornato_completo.zip` (te lo pasa Marlon). Va completo: el
  instalador usa las cinco carpetas.
- La IP pública del servidor Debian 13.
- Un usuario en el servidor que pueda usar `sudo`.
- Una cuenta en [Cloudflare](https://dash.cloudflare.com) (gratis).

El servidor no necesita entorno gráfico. Todo se hace por SSH.

---

## Paso 1 · Sacar el dominio en DigitalPlat

1. Entra a <https://dash.domain.digitalplat.org> y crea la cuenta. Si entras con
   GitHub, la verificación es más rápida.
2. Pide un dominio. Sugerencia: `ornato-umg.dpdns.org`.
3. Te va a pedir **dos nameservers**. Déjalo abierto: salen en el paso 2.

DigitalPlat no da servicio de DNS, por eso el dominio se maneja desde Cloudflare.

---

## Paso 2 · Conectar el dominio con Cloudflare

1. En Cloudflare: **Add a site** y escribe el dominio completo, tal como lo pediste
   en DigitalPlat. Elige el plan **Free**.
2. Cloudflare te muestra dos nameservers, parecidos a `ana.ns.cloudflare.com`.
   Cópialos y pégalos en el panel de DigitalPlat. Guarda.
3. La delegación tarda entre 5 y 30 minutos. Cloudflare te avisa por correo.
4. Ya activo, en **DNS → Records** agrega:

   | Type | Name | Content | Proxy status |
   |---|---|---|---|
   | A | `@` | la IP del servidor | **DNS only** (nube gris) |

   Déjalo en nube gris para la primera instalación. Es lo más sencillo y el
   certificado sale sin complicaciones. Después se puede encender la naranja.

5. Crea el token de la API: **My Profile → API Tokens → Create Token →**
   plantilla **Edit zone DNS**. En *Zone Resources* elige **Include → Specific
   zone → tu dominio**. Copia el token: solo se muestra una vez.

Con ese token, el certificado se pide por DNS y funciona tengas la nube gris o
la naranja.

---

## Paso 3 · Subir los archivos al servidor

Desde tu computadora, en la carpeta donde está el ZIP:

```bash
scp Boleto_Ornato_completo.zip usuario@IP-DEL-SERVIDOR:~
ssh usuario@IP-DEL-SERVIDOR
```

Ya adentro del servidor:

```bash
sudo apt update && sudo apt install -y unzip
unzip Boleto_Ornato_completo.zip
cd ornato
```

---

## Paso 4 · Instalar

Un solo comando. Cambia el dominio y el token por los tuyos:

```bash
sudo bash despliegue/instalar.sh ornato-umg.dpdns.org TU_TOKEN_DE_CLOUDFLARE
```

Esto instala PostgreSQL, Java y Nginx; crea la base con los 340 municipios;
compila la API y la deja como servicio; publica el sitio; pide el certificado y
deja abiertos solo los puertos 22, 80 y 443.

La primera compilación baja las librerías de Java y tarda varios minutos. Es
normal que se quede un rato callado.

Al terminar imprime la **contraseña del administrador**. Cópiala y pásasela a
Marlon: no se vuelve a mostrar. Las claves de la base y del cifrado quedan
guardadas en `/etc/ornato/ornato.env`, que solo root puede leer.

---

## Paso 5 · Comprobar que quedó bien

```bash
sudo bash despliegue/revisar.sh ornato-umg.dpdns.org
```

Debe salir todo en OK. Después abre el sitio en el navegador y haz una prueba
completa: crear cuenta, calcular e intentar el pago con la tarjeta
`4242 4242 4242 4242`.

Para el CUI de prueba puedes usar `1234567891301`, que es un número válido de
Huehuetenango.

---

## Si algo sale mal

| Qué pasó | Qué hacer |
|---|---|
| El certificado no salió | El dominio todavía no apuntaba. Espera y corre `sudo bash despliegue/certificado.sh TU-DOMINIO TU_TOKEN` |
| El sitio abre pero los botones no hacen nada | La API está caída: `sudo systemctl status ornato` y `sudo journalctl -u ornato -n 50` |
| "La base ornato_db ya existe" | El instalador ya corrió antes. No lo repitas: si de verdad quieres empezar de cero, `sudo -u postgres dropdb ornato_db` y vuelve a correrlo |
| Error 502 en el navegador | Nginx está arriba pero la API no. Mismo comando de arriba |
| Quiero ver qué está pasando | `sudo tail -f /var/log/ornato/ornato.log` |

---

## Mantenimiento

**Respaldos.** Deja el respaldo diario andando:

```bash
sudo cp despliegue/respaldo.sh /opt/ornato/respaldo.sh
sudo chmod +x /opt/ornato/respaldo.sh
sudo crontab -e
# y agrega esta línea:
0 2 * * * /opt/ornato/respaldo.sh >> /var/log/ornato/respaldo.log 2>&1
```

Guarda 14 copias en `/var/respaldos/ornato`.

**El dominio se vence.** Los de DigitalPlat son gratis pero hay que renovarlos a
mano desde el panel. Pon un recordatorio.

**El certificado se renueva solo** con `certbot.timer`. Para comprobarlo:
`sudo certbot renew --dry-run`.

**Actualizar el sistema cuando el equipo cambie algo:**

```bash
cd ~/ornato            # con los archivos nuevos ya subidos
cd backend && sudo mvn -q -DskipTests package && cd ..
sudo install -o ornato -g ornato -m 640 backend/target/ornato.jar /opt/ornato/ornato.jar
sudo systemctl restart ornato
sudo cp -r web/. /var/www/ornato/ && sudo chown -R www-data:www-data /var/www/ornato
```

---

## Si quieren encender la nube naranja de Cloudflare

Opcional. Esconde la IP del servidor y filtra ataques.

1. En **DNS → Records**, cambia el registro A a **Proxied** (nube naranja).
2. En **SSL/TLS → Overview**, deja el modo en **Full (strict)**. Con otro modo el
   sitio deja de funcionar o deja de ser seguro.

El instalador ya dejó configurado Nginx para reconocer la IP real de cada
visitante detrás de Cloudflare, así que los límites de peticiones siguen
contando bien.
