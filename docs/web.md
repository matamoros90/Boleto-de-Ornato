# Frontend · Boleto de Ornato

Sitio estático: HTML, CSS y JavaScript sin dependencias. Nginx entrega estos archivos
y manda `/api` al backend de Spring Boot.

**El registro es obligatorio.** No existe la emisión como invitado: sin cuenta no se
puede calcular ni pagar nada. Es lo que le da sentido a la base de datos del proyecto.

## Cómo probarlo

Hay dos modos, y se cambian en `js/config.js`:

| `USE_MOCK` | Qué pasa |
|---|---|
| `false` (como está) | Habla con el servidor real. Necesita el backend y PostgreSQL arriba |
| `true` | Simula al servidor dentro del navegador. Sirve para trabajar las pantallas sin servidor; los datos quedan en `localStorage` (bórrelos con `localStorage.clear()`) |

Con el servidor de pruebas (ver `pruebas/` en la raíz del proyecto):

```bash
cd pruebas
./reiniciar_bd.sh
export ORNATO_CLAVE_CIFRADO='clave-de-pruebas'
export ORNATO_BD='host=/tmp/pgtest port=5433 dbname=ornato_db user=app_ornato password=...'
python3 servidor_pruebas.py --web ../web --puerto 8080
```

Y se abre `http://localhost:8080`.

### Datos de prueba

| Qué | Dato |
|---|---|
| Administrador | `admin@ornato.demo` + la contraseña que imprime el instalador |
| CUI válido | `1234567891301` (Huehuetenango, municipio 01) |
| Tarjeta que aprueba | `4242 4242 4242 4242` |
| Tarjeta que rechaza | `4000 0000 0000 0002` |

El código de verificación son **12 caracteres hexadecimales**, por ejemplo
`7F3A9C2E8B14`. Lo genera PostgreSQL (`boleto.codigo_verificacion`) y la expresión
que lo valida está en un solo lugar: `ORNATO_CONFIG.CODIGO_BOLETO`.

## Pantallas

| Archivo | Para qué |
|---|---|
| `index.html` | Inicio y tabla de tarifas |
| `registro.html` | Crear cuenta, con vista previa del boleto |
| `login.html` | Iniciar sesión; el administrador entra al panel |
| `mis-boletos.html` | A la izquierda, los datos de la persona y el formulario para corregir dirección, teléfono y NIT; a la derecha, sus boletos con la solicitud de anulación y el botón *Emitir boleto de ornato* |
| `formulario-boleto.html` | Ingreso, cálculo y resumen antes de pagar |
| `espera-pago.html` | Espera la confirmación del servidor |
| `comprobante.html` | Vista imprimible con código QR |
| `verificar.html` | Verificación pública por código, a donde apunta el QR |
| `admin.html` | Panel: buscar, anular, recaudación y bitácora |
| `pasarela-simulada.html` | **Solo pruebas.** Imita el sitio de Recurrente. El instalador no la publica, pero en la HP está publicada porque el servidor corre con `ORNATO_MODO_PRUEBA=true`; con el modo apagado hay que quitarla |

## Cómo se habla con el servidor

Todo pasa por `js/api.js`; ninguna pantalla llama `fetch` por su cuenta. Si cambia el
contrato, se toca ese archivo y nada más.

- La sesión viaja en una cookie `HttpOnly` con `SameSite=Strict`; el navegador nunca ve el identificador. Dura 90 días (`ORNATO_SESION_DIAS`): no se cierra hasta que la persona pulse *Cerrar sesión*.
- Al entrar, el servidor deja un token en la cookie `ornato_csrf`, que sí es legible.
  `api.js` lo reenvía en la cabecera `X-CSRF-Token` en cada escritura. Sin ese token el
  servidor responde 403: así una página ajena no puede provocar acciones con la sesión.
- Cada petición corta a los 20 segundos, para que un servidor caído no deje un botón colgado.

### Rutas

Todas cuelgan de `/api`. Errores: 400 `{errores:{campo:"mensaje"}}`, 401 sin sesión,
403 sin permiso o sin token, 404, 409 `{codigo:"..."}`.

| Método y ruta | Cuerpo | Respuesta |
|---|---|---|
| GET `/departamentos/{id}/municipios` | | `[{id, nombre}]`, donde `id` es el código del INE, el mismo que va en el CUI |
| POST `/auth/registro` | `{correo, password, nombres, apellidos, fechaNacimiento, cui, nit, departamentoId, municipioId, telefono}` | 201; 409 `CORREO_EXISTE` / `CUI_EXISTE` |
| POST `/auth/login` | `{correo, password}` | 200 `{ok, rol}`; 401 `CREDENCIALES_INVALIDAS` |
| POST `/auth/logout` | | 200 |
| GET `/perfil` | | `{nombres, apellidos, cuiEnmascarado, nit, fechaNacimiento, direccion, departamento, municipio, telefono, rol}`; 409 `USUARIO_SIN_PERFIL` si la cuenta no tiene contribuyente (el administrador) |
| PUT `/perfil` | `{direccion, telefono, nit}` | 200 con el mismo cuerpo que GET `/perfil`, ya actualizado; 400 `{errores:{direccion\|telefono\|nit:"mensaje"}}`. `telefono` y `nit` pueden ir vacíos. Nombre, CUI, nacimiento y municipio no se pueden cambiar |
| POST `/boletos/calculo` | `{ingresoMensual}` | `{exento, motivo, extemporaneo, arbitrio, multa, total, fechaLimite}` |
| POST `/pagos` | `{ingresoMensual}` | 201 `{urlPago}`; 409 `CONTRIBUYENTE_EXENTO`. Una persona puede emitir **varios boletos por año** (`bd/08_varios_boletos.sql`), por eso ya no existe `BOLETO_YA_EMITIDO` |
| GET `/pagos/ultimo` | | `{total, factura}` del pago en espera |
| GET `/pagos/ultimo/estado` | | `{estado, codigo}` |
| GET `/boletos` | | `[{codigo, anio, total, estado, fecha, solicitud}]` |
| GET `/boletos/{codigo}` | | comprobante completo; solo del dueño |
| GET `/boletos/{codigo}/qr.png` | | imagen del código QR |
| POST `/boletos/{codigo}/solicitud-anulacion` | `{motivo}` | 201; 409 `SOLICITUD_EXISTENTE`; 404 si no es suyo |
| GET `/verificacion/{codigo}` | | **público**: `{estado, anio, titular, cuiEnmascarado, municipio, total, fecha}` |
| GET `/admin/boletos?q=` | | lista para el panel; 403 si no es ADMIN |
| POST `/admin/boletos/{codigo}/anulacion` | `{motivo}` | 200; 409 `YA_ANULADO` |
| GET `/admin/reportes/recaudacion?anio=` | | `{anio, boletosEmitidos, anulados, totalRecaudado, porMes:[{mes, boletos, total}]}` con los 12 meses |
| GET `/admin/bitacora` | | `[{fecha, usuario, accion, detalle}]` |

### Lo que el frontend da por hecho

- El DPI completo nunca llega al navegador: el servidor lo envía enmascarado.
- El comprobante muestra el **rango** de ingreso de la tarifa, no el sueldo exacto.
- El monto siempre lo calcula PostgreSQL. El navegador solo lo muestra.
- Un exento no recibe boleto: la ley no le cobra y la base no emite boletos de Q0.
- Las rutas `/admin` validan el rol en cada llamada, y las funciones de la base
  vuelven a validarlo.
- Al guardar los datos de contacto, la pantalla muestra lo que **devolvió el servidor**, no lo
  que se escribió: la base guarda la dirección en mayúsculas y deja solo los dígitos del teléfono.

## Identidad visual y publicación

- **Ícono de la pestaña:** `img/favicon.svg` (libro abierto) con respaldos `img/favicon-32.png` y
  `img/apple-touch-icon.png`. Cada página lo declara en el `<head>`.
- **Sello del comprobante:** `img/logo-ornato.svg` (anillo de rombos tejidos y visto de boleto
  verificado). El logo anterior, `img/logo-umg.png`, sigue en la carpeta por si se quiere volver a él.
- **Nada de `style="..."` dentro del HTML.** Nginx publica una CSP con `style-src 'self'`, que
  bloquea los estilos en línea. Las medidas sueltas van en `css/styles.css` como clases
  (`campo-260`, `campo-320`, `campo-360`, `ancho-760`, `col-proporcion`).
- **Versión en los enlaces.** Todos los `.css` y `.js` se enlazan con `?v=...`
  (hoy `?v=20261020c`). Cloudflare guarda esos archivos en su caché; cada vez que se
  cambie un CSS o un JS hay que subir el número en todos los HTML, o los visitantes siguen
  viendo la versión vieja. Comando para cambiarlo en todos a la vez:

```bash
sed -i '' 's/?v=20261020c/?v=NUEVO/g' *.html     # macOS; en Linux sin las comillas vacías
```

- **Espacio de los botones.** Los botones que quedan debajo de tablas, textos o documentos
  se separan con las reglas del final de `css/styles.css`; la barra de botones de un
  formulario es `.acciones-fila`.
