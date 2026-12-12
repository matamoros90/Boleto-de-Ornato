# Boleto de Ornato en línea

> **Producción actual:** CentOS Stream 10 (`despliegue/nginx-centos-produccion.conf` y los `.service`).
> `instalar.sh` y `nginx-ornato.conf` son para Debian 13. La guía de la web está en `docs/web.md`.
> Desde `bd/08_varios_boletos.sql` se permite más de un boleto al año, por eso una prueba antigua falla (52 de 53).

Proyecto de **Base de Datos I** · Universidad Mariano Gálvez de Guatemala, Campus de
Huehuetenango · Ing. Víctor Manuel Matías Raymundo.

Sistema para calcular, pagar y verificar el boleto de ornato según el Decreto 121-96.
Documento de prueba académica, sin validez oficial.

## Qué hay aquí

```
bd/          PostgreSQL: tablas, funciones, datos y permisos
backend/     API en Spring Boot (Java 21) — lo que corre en el servidor
web/         Frontend estático: HTML, CSS y JavaScript
pruebas/     Servidor y pruebas para la computadora, no se despliegan
despliegue/  Instalación en Debian 13: Nginx, systemd y variables
```

## Instalar en el servidor

Los pasos completos, incluido el dominio gratuito de DigitalPlat y el DNS en
Cloudflare, están en **`despliegue/GUIA-PARA-ISA.md`**. En resumen:

```bash
sudo bash despliegue/instalar.sh ornato-umg.dpdns.org TU_TOKEN_DE_CLOUDFLARE
```

Instala PostgreSQL, Java y Nginx, crea la base con los 340 municipios, compila el
backend, publica el sitio, pide el certificado de Let's Encrypt y cierra el
cortafuegos. Al terminar imprime la contraseña del administrador: cópiela, no se
vuelve a mostrar.

| Guion | Para qué |
|---|---|
| `despliegue/instalar.sh` | Instalación completa, una sola vez |
| `despliegue/certificado.sh` | Pedir o rehacer el certificado |
| `despliegue/revisar.sh` | Revisión rápida de que todo está arriba |
| `despliegue/respaldo.sh` | Respaldo diario de la base |
| `despliegue/respaldo-centos.sh` | Respaldo diario en CentOS (14 copias, `--probar` restaura la última en una base temporal) |
| `despliegue/ornato-respaldo.service` y `.timer` | Programan ese respaldo todos los días a las 2:00 |
| `despliegue/failover-vm.sh` | Relevo en la VM de respaldo: `--simulacro` para ensayar, sin opción para tomar el control de verdad |

La publicación de cambios posteriores (solo web, solo Java o con cambios en la base)
está explicada paso a paso en la sección *Cómo subir mejoras* del documento
`Infraestructura_SO1_Ornato_Automatas`.

### Actualizar un servidor que ya está instalado con la edición de datos (`09`)

La edición de dirección, teléfono y NIT toca las tres capas, así que hay que subir las tres,
en este orden (desde la carpeta del proyecto, en el servidor):

```bash
# 1. Base: agrega fn_actualizar_perfil. No borra nada y se puede repetir.
sudo -u postgres psql -v ON_ERROR_STOP=1 -d ornato_db -f bd/09_editar_perfil.sql

# 2. Backend: nuevo endpoint PUT /api/perfil
( cd backend && mvn -q -B -DskipTests package )
sudo install -o ornato -g ornato -m 640 backend/target/ornato.jar /opt/ornato/ornato.jar
sudo systemctl restart ornato

# 3. Web: copiar los archivos (y no dejar la pasarela simulada si el modo prueba está apagado)
sudo cp -r web/. /var/www/ornato/
```

Si se sube la web antes que el backend, el botón *Guardar cambios* responde error hasta
que el servicio se reinicie. Los HTML ya traen el `?v=` nuevo, así que Cloudflare no
sirve la versión vieja de los CSS y JS.

## Probar en la computadora, sin Java

```bash
pip install psycopg2-binary qrcode
cd pruebas
./reiniciar_bd.sh                      # deja la base como recién instalada
export ORNATO_CLAVE_CIFRADO='clave-de-pruebas'
export ORNATO_BD='host=/tmp/pgtest port=5433 dbname=ornato_db user=app_ornato password=...'
python3 servidor_pruebas.py --web ../web --puerto 8080
```

Luego, en otra terminal:

```bash
./pruebas_extremo_a_extremo.sh     # 53 comprobaciones sobre la API
python3 recorrido_navegador.py     # recorre el sitio en un navegador de verdad
```

`servidor_pruebas.py` **no es el servidor del proyecto**: es una copia corta del mismo
contrato para poder trabajar sin Java. El que se despliega es `backend/`. También
atiende `PUT /api/perfil`, igual que el backend.

Dos cosas que conviene saber de las pruebas de la computadora:

- `reiniciar_bd.sh` carga los scripts `01` a `07` y el `09`, pero **no el `08`**: la prueba
  *segundo boleto el mismo año* de `pruebas_extremo_a_extremo.sh` todavía espera la regla
  anterior (`BOLETO_YA_EMITIDO`). Si se quiere probar con varios boletos por año hay que
  cargar el `08` y quitar o cambiar esa comprobación.
- Las 53 comprobaciones no incluyen la edición de datos; esa parte se probó aparte contra
  el backend real (ver *Editar los datos de la cuenta*).

## Orden de los scripts de la base

Se ejecutan como `postgres`, en este orden, sobre una base vacía:

| Archivo | Qué trae | Autor |
|---|---|---|
| `01_ddl.sql` | 13 tablas, llaves y restricciones | Emerson |
| `02_funciones.sql` | Reglas del decreto, disparadores y vistas | Emerson |
| `03_seed.sql` | Roles, departamentos, tarifas y administrador | Emerson |
| `03b_municipios.sql` | Los 340 municipios con su código del INE | agregado |
| `04_roles.sql` | Usuario `app_ornato` y permisos mínimos | Emerson |
| `05_pruebas.sql` | 15 pruebas de la base (opcional) | Emerson |
| `06_integracion.sql` | Funciones que usa el backend y cierre de permisos | agregado |
| `07_ajustes.sql` | Plazos, anulación por código y detalles finales | agregado |
| `08_varios_boletos.sql` | Permite varios boletos por persona y año (quita la regla de uno solo vigente) | agregado |
| `09_editar_perfil.sql` | `fn_actualizar_perfil`: la persona corrige su dirección, teléfono y NIT desde su cuenta | agregado |

El `09` se puede ejecutar sobre una base que ya existe sin perder datos (usa
`CREATE OR REPLACE` y se puede repetir), así que sirve también para actualizar un servidor.
Los demás están pensados para una base vacía: no los repita sobre una que ya tiene datos.

## Cómo encajan las tres partes

El navegador nunca envía un identificador de contribuyente: manda su sesión, el
backend saca de ahí el `id_usuario` y la base resuelve a quién pertenece cada dato.
Por eso nadie puede pedir el boleto de otra persona cambiando un número en la URL.

- **La base decide.** Tarifa, multa, exenciones, plazos y el código del boleto salen de
  PostgreSQL. El backend no calcula montos y el navegador solo muestra.
- **El backend solo ejecuta funciones.** `app_ornato` no puede escribir directamente en
  `usuario`, `contribuyente`, `pago` ni `boleto`, ni descifrar el DPI, ni tocar la bitácora.
- **El frontend no guarda nada sensible.** El DPI llega enmascarado y el número de
  tarjeta nunca pasa por este servidor: se escribe en el sitio de la pasarela.

## Editar los datos de la cuenta

En **Mis boletos** la pantalla se divide en dos: a la izquierda *Mis datos* (nombre, CUI
enmascarado, nacimiento y residencia, que solo se leen) con el formulario *Datos de
contacto*; a la derecha *Tus boletos emitidos* y el botón **Emitir boleto de ornato**.

| Dato | ¿Se puede cambiar? | Regla |
|---|---|---|
| Dirección | Sí | De 5 a 250 caracteres; se guarda en mayúsculas, como en el registro |
| Teléfono | Sí | 8 dígitos; vacío lo quita. Se acepta `5555-1234`, se guardan solo los dígitos |
| NIT | Sí | Formato `1234567-8`; vacío es `CF` |
| Nombres, apellidos, CUI, fecha de nacimiento y municipio | No | Son los datos que identifican a la persona |

Cómo funciona, de punta a punta:

1. El navegador manda `PUT /api/perfil` con `{direccion, telefono, nit}` y el token CSRF.
2. El backend toma el `id_usuario` **de la sesión** (si el cuerpo trae otro id, se ignora) y
   llama a `ornato.fn_actualizar_perfil`.
3. La base valida, guarda y la bitácora registra el cambio (`contribuyente`, `UPDATE`).
   Los errores salen como `OR014` dirección, `OR015` teléfono y `OR016` NIT, y el backend
   los devuelve como 400 con el mensaje del campo.
4. El backend responde con el perfil ya guardado y la pantalla muestra eso.

Una cuenta sin contribuyente (la del administrador) ve el aviso *Esta cuenta no tiene datos
de contribuyente* en lugar del formulario.

## Lo que falta

- Conectar Recurrente de verdad: está marcado en `backend/.../Recurrente.java`. Mientras
  tanto el sistema corre con `ORNATO_MODO_PRUEBA=true` y las tarjetas de prueba.
- El comprobante se imprime desde el navegador (sale bien como PDF). El PDF generado en
  el servidor con OpenPDF queda pendiente; el código QR sí lo genera el servidor.
- Cambiar el correo del administrador por uno real del equipo.
- Corregir nombre, CUI, fecha de nacimiento o municipio no se puede hacer desde la cuenta;
  hoy solo se cambian en la base. Si hace falta, sería un trámite aparte con revisión de un
  administrador.

## Reparto del trabajo

| Integrante | Parte |
|---|---|
| A | Servidor Debian, Nginx, dominio y respaldos |
| B · Emerson | Base de datos PostgreSQL |
| C · Marlon | Backend, pagos e integración |
| D · Phiter | Frontend |
