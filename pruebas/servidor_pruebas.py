#!/usr/bin/env python3
"""Servidor de pruebas del Boleto de Ornato.

SOLO PARA PROBAR EN LA COMPUTADORA. El servidor de verdad es el de Spring Boot
que esta en backend/; este archivo existe para dos cosas:

  1. Poder recorrer todas las pantallas contra PostgreSQL sin esperar a que el
     backend este listo ni instalar Java.
  2. Dejar escrito, en un solo lugar y corto, que respuesta exacta espera cada
     pantalla del frontend. El backend de Spring Boot responde igual.

Levantarlo:
    pip install psycopg2-binary
    export ORNATO_CLAVE_CIFRADO='una-clave-larga'
    export ORNATO_BD='host=/tmp/pgtest port=5433 dbname=ornato_db user=app_ornato password=...'
    python3 servidor_pruebas.py --web ../web --puerto 8080

Despues se abre http://localhost:8080 en el navegador.
"""
import argparse
import json
import mimetypes
import os
import re
import secrets
import sys
import urllib.parse
from datetime import date, datetime
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import psycopg2
import psycopg2.extras

CLAVE = os.environ.get("ORNATO_CLAVE_CIFRADO", "")
CONEXION = os.environ.get("ORNATO_BD", "")
MODO_PRUEBA = os.environ.get("ORNATO_MODO_PRUEBA", "true").lower() == "true"
WEB = "."

# Codigo de error de PostgreSQL -> (estado HTTP, cuerpo JSON)
ERRORES = {
    "OR001": (400, {"errores": {"cui": "El CUI no es valido. Revisa los digitos."}}),
    "OR002": (409, {"codigo": "CUI_EXISTE"}),
    "OR003": (409, {"codigo": "CORREO_EXISTE"}),
    "OR004": (400, {"errores": {"municipio": "El municipio no existe en ese departamento."}}),
    "OR005": (400, {"errores": {"nacimiento": "La fecha de nacimiento no es valida."}}),
    "OR006": (409, {"codigo": "USUARIO_SIN_PERFIL"}),
    "OR007": (409, {"codigo": "SIN_PLAZO_CONFIGURADO"}),
    "OR008": (404, {"codigo": "BOLETO_NO_ENCONTRADO"}),
    "OR009": (409, {"codigo": "SOLICITUD_EXISTENTE"}),
    "OR010": (409, {"codigo": "BOLETO_YA_EMITIDO"}),
    "OR011": (409, {"codigo": "CONTRIBUYENTE_EXENTO"}),
    "OR012": (403, {"codigo": "SOLO_ADMIN"}),
    "OR013": (409, {"codigo": "YA_ANULADO"}),
    "OR014": (400, {"errores": {"direccion": "Escribe tu direccion completa (al menos 5 caracteres)."}}),
    "OR015": (400, {"errores": {"telefono": "Escribe 8 digitos, sin guion."}}),
    "OR016": (400, {"errores": {"nit": "Escribe solo tu NIT, por ejemplo 1234567-8, o dejalo vacio."}}),
    "23514": (400, {"errores": {"motivo": "Escribe al menos 10 caracteres."}}),
}

SESIONES = {}            # token de sesion -> {id_usuario, correo, rol, csrf}


class ErrorHttp(Exception):
    def __init__(self, estado, cuerpo=None):
        self.estado = estado
        self.cuerpo = cuerpo


class RespuestaBinaria(Exception):
    """Respuesta que no es JSON (por ahora solo la imagen del codigo QR)."""

    def __init__(self, tipo, datos):
        self.tipo = tipo
        self.datos = datos


def json_listo(valor):
    if isinstance(valor, Decimal):
        return float(valor)
    if isinstance(valor, (datetime, date)):
        return valor.isoformat()
    if isinstance(valor, str):
        return valor.strip()
    return valor


class Bd:
    """Una conexion por peticion. Suficiente para pruebas locales."""

    def __init__(self, correo=None):
        self.correo = correo

    def __enter__(self):
        self.cn = psycopg2.connect(CONEXION)
        self.cn.autocommit = False
        cur = self.cn.cursor()
        # La clave de cifrado va por conexion; el usuario, por transaccion.
        cur.execute("SELECT set_config('ornato.clave', %s, false)", (CLAVE,))
        cur.execute("SELECT set_config('ornato.usuario_app', %s, true)",
                    (self.correo or "SISTEMA",))
        cur.close()
        return self

    def __exit__(self, tipo, valor, traza):
        if tipo is None:
            self.cn.commit()
        else:
            self.cn.rollback()
        self.cn.close()
        return False

    def filas(self, sql, parametros=()):
        cur = self.cn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
        cur.execute(sql, parametros)
        datos = cur.fetchall() if cur.description else []
        cur.close()
        return [{k: json_listo(v) for k, v in f.items()} for f in datos]

    def fila(self, sql, parametros=()):
        r = self.filas(sql, parametros)
        return r[0] if r else None

    def ejecutar(self, sql, parametros=()):
        cur = self.cn.cursor()
        cur.execute(sql, parametros)
        cur.close()


# =====================================================================
#  Operaciones, una por ruta del contrato
# =====================================================================
def municipios(ctx, departamento):
    with Bd() as bd:
        return 200, bd.filas("SELECT id, nombre FROM ornato.fn_municipios(%s)",
                             (int(departamento),))


def registro(ctx, cuerpo):
    for campo in ("correo", "password", "nombres", "apellidos", "fechaNacimiento", "cui"):
        if not str(cuerpo.get(campo) or "").strip():
            raise ErrorHttp(400, {"errores": {campo: "Este dato es obligatorio."}})
    if len(cuerpo["password"]) < 8:
        raise ErrorHttp(400, {"errores": {"password": "Usa al menos 8 caracteres."}})
    with Bd() as bd:
        # En el backend de Spring Boot el bcrypt se calcula en Java.
        hash_clave = bd.fila("SELECT crypt(%s, gen_salt('bf', 10)) AS h",
                             (cuerpo["password"],))["h"]
        bd.fila(
            "SELECT ornato.fn_registrar_cuenta(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) AS id",
            (cuerpo["correo"], hash_clave, cuerpo["cui"], cuerpo["nombres"],
             cuerpo["apellidos"], cuerpo["fechaNacimiento"],
             int(cuerpo.get("departamentoId") or 0), int(cuerpo.get("municipioId") or 0),
             cuerpo.get("nit") or "CF", cuerpo.get("direccion") or "CIUDAD",
             cuerpo.get("telefono") or None))
    return 201, {"ok": True}


def login(ctx, cuerpo):
    correo = str(cuerpo.get("correo") or "").strip().lower()
    clave = str(cuerpo.get("password") or "")
    with Bd() as bd:
        u = bd.fila("SELECT * FROM ornato.fn_credenciales(%s)", (correo,))
        valido = bool(u) and u["activo"] and bd.fila(
            "SELECT %s = crypt(%s, %s) AS ok",
            (u["contrasena_hash"], clave, u["contrasena_hash"]))["ok"]
    if not valido:
        raise ErrorHttp(401, {"codigo": "CREDENCIALES_INVALIDAS"})
    ctx["nueva_sesion"] = {"id_usuario": u["id_usuario"], "correo": u["correo"],
                           "rol": u["rol"], "csrf": secrets.token_urlsafe(24)}
    return 200, {"ok": True, "rol": u["rol"]}


def perfil(ctx):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        p = bd.fila("SELECT * FROM ornato.fn_perfil(%s)", (s["id_usuario"],))
    if not p:
        raise ErrorHttp(409, {"codigo": "USUARIO_SIN_PERFIL"})
    return 200, {"nombres": p["nombres"], "apellidos": p["apellidos"],
                 "cuiEnmascarado": p["cui"], "nit": p["nit"],
                 "fechaNacimiento": p["fecha_nacimiento"], "direccion": p["direccion"],
                 "departamento": p["departamento"], "municipio": p["municipio"],
                 "telefono": p["telefono"], "rol": p["rol"]}


def actualizar_perfil(ctx, cuerpo):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        bd.ejecutar("SELECT ornato.fn_actualizar_perfil(%s,%s,%s,%s)",
                    (s["id_usuario"], str(cuerpo.get("direccion", "")).strip(),
                     str(cuerpo.get("telefono", "")).strip(), str(cuerpo.get("nit", "")).strip()))
    return perfil(ctx)


def calculo(ctx, cuerpo):
    s = exige_sesion(ctx)
    try:
        ingreso = Decimal(str(cuerpo.get("ingresoMensual")))
    except Exception:
        raise ErrorHttp(400, {"errores": {"ingresoMensual": "Escribe un monto valido."}})
    if ingreso < 0:
        raise ErrorHttp(400, {"errores": {"ingresoMensual": "Escribe un monto valido."}})
    with Bd(s["correo"]) as bd:
        c = bd.fila("SELECT * FROM ornato.fn_cotizar(%s, %s)", (s["id_usuario"], ingreso))
    return 200, {"exento": c["exento"], "motivo": c["motivo"],
                 "extemporaneo": float(c["multa"]) > 0,
                 "arbitrio": c["arbitrio"], "multa": c["multa"], "total": c["total"],
                 "fechaLimite": c["fecha_limite"]}


def crear_pago(ctx, cuerpo):
    s = exige_sesion(ctx)
    ingreso = Decimal(str(cuerpo.get("ingresoMensual")))
    referencia = "rec_" + secrets.token_hex(10)
    with Bd(s["correo"]) as bd:
        bd.fila("SELECT ornato.fn_iniciar_pago(%s, %s, %s) AS id",
                (s["id_usuario"], ingreso, referencia))
    # El servidor real crea aqui el checkout de Recurrente y devuelve su URL.
    destino = "pasarela-simulada.html" if MODO_PRUEBA else "/api/pagos/redirigir"
    return 201, {"urlPago": destino}


def estado_pago(ctx):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        p = bd.fila("SELECT * FROM ornato.fn_estado_ultimo_pago(%s)", (s["id_usuario"],))
    if not p:
        return 200, {"estado": "PENDIENTE"}
    return 200, {"estado": p["estado"], "codigo": p["codigo"], "monto": p["monto"]}


def pago_pendiente(ctx):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        p = bd.fila("SELECT * FROM ornato.fn_pago_pendiente(%s)", (s["id_usuario"],))
    if not p:
        raise ErrorHttp(404, {"codigo": "SIN_PEDIDO"})
    return 200, {"total": p["monto"], "factura": p["numero_factura"]}


def pagar_prueba(ctx, cuerpo):
    """Ocupa el lugar de Recurrente: valida la tarjeta de prueba y dispara el
    mismo procedimiento que usaria el webhook firmado."""
    if not MODO_PRUEBA:
        raise ErrorHttp(404)
    s = exige_sesion(ctx)
    numero = re.sub(r"\D", "", str(cuerpo.get("numero") or ""))
    with Bd(s["correo"]) as bd:
        p = bd.fila("SELECT * FROM ornato.fn_pago_pendiente(%s)", (s["id_usuario"],))
        if not p:
            raise ErrorHttp(404, {"codigo": "SIN_PEDIDO"})
        if numero == "4242424242424242":
            estado, marca, ult4 = "APROBADO", "VISA", "4242"
        elif numero == "4000000000000002":
            estado, marca, ult4 = "RECHAZADO", "VISA", "0002"
        else:
            return 200, {"resultado": "INVALIDA"}
        bd.ejecutar("CALL ornato.sp_procesar_notificacion(%s,%s,%s,%s,%s,NULL)",
                    (p["referencia"], estado, p["monto"], marca, ult4))
    return 200, {"resultado": estado}


def webhook(ctx, cuerpo, cabeceras):
    """Notificacion de la pasarela. El servidor real valida la firma HMAC
    antes de tocar la base de datos; aqui solo se deja el hueco."""
    firma = cabeceras.get("X-Recurrente-Signature", "")
    secreto = os.environ.get("ORNATO_WEBHOOK_SECRETO", "")
    if secreto:
        import hashlib
        import hmac
        esperada = hmac.new(secreto.encode(), ctx["crudo"], hashlib.sha256).hexdigest()
        if not hmac.compare_digest(esperada, firma):
            raise ErrorHttp(401, {"codigo": "FIRMA_INVALIDA"})
    with Bd() as bd:
        bd.ejecutar("CALL ornato.sp_procesar_notificacion(%s,%s,%s,%s,%s,NULL)",
                    (cuerpo["referencia"], cuerpo["estado"], Decimal(str(cuerpo["monto"])),
                     cuerpo.get("marca", "N/D"), cuerpo.get("ultimos4", "----")))
    return 200, {"ok": True}


def mis_boletos(ctx):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        filas = bd.filas("SELECT * FROM ornato.fn_mis_boletos(%s)", (s["id_usuario"],))
    return 200, [{"codigo": b["codigo"], "anio": b["anio_fiscal"], "total": b["total"],
                  "estado": b["estado"], "fecha": b["fecha_emision"],
                  "solicitud": b["solicitud_pendiente"]} for b in filas]


def solicitar_anulacion(ctx, codigo, cuerpo):
    s = exige_sesion(ctx)
    motivo = str(cuerpo.get("motivo") or "").strip()
    if len(motivo) < 10:
        raise ErrorHttp(400, {"errores": {"motivo": "Escribe al menos 10 caracteres."}})
    with Bd(s["correo"]) as bd:
        bd.fila("SELECT ornato.fn_solicitar_anulacion(%s,%s,%s) AS id",
                (s["id_usuario"], codigo, motivo))
    return 201, {"ok": True}


def ver_boleto(ctx, codigo):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        b = bd.fila("SELECT * FROM ornato.fn_mi_boleto(%s,%s)", (s["id_usuario"], codigo))
    if not b:
        raise ErrorHttp(404, {"codigo": "BOLETO_NO_ENCONTRADO"})
    return 200, {"codigo": b["codigo"], "anio": b["anio"], "nombre": b["nombre"],
                 "cuiEnmascarado": b["cui_enmascarado"], "nit": b["nit"],
                 "municipio": b["municipio"], "departamento": b["departamento"],
                 "rangoMin": b["rango_min"], "rangoMax": b["rango_max"],
                 "arbitrio": b["arbitrio"], "multa": b["multa"], "total": b["total"],
                 "totalLetras": b["total_letras"], "estado": b["estado"],
                 "fecha": b["fecha"], "tarjetaMarca": b["tarjeta_marca"],
                 "tarjetaUlt4": b["tarjeta_ultimos4"]}


def qr_boleto(ctx, codigo):
    """Codigo QR que apunta a la pagina publica de verificacion.
    El backend de Spring Boot hace lo mismo con ZXing."""
    import io
    import qrcode
    if not re.fullmatch(r"[0-9A-Fa-f]{12}", codigo):
        raise ErrorHttp(404)
    base = os.environ.get("ORNATO_URL_PUBLICA", "http://localhost:8080")
    img = qrcode.make("%s/verificar.html?codigo=%s" % (base.rstrip("/"), codigo.upper()))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    raise RespuestaBinaria("image/png", buf.getvalue())


def verificacion(ctx, codigo):
    with Bd() as bd:
        b = bd.fila("SELECT * FROM ornato.fn_verificar_boleto(%s)", (codigo,))
    if not b:
        raise ErrorHttp(404, {"codigo": "BOLETO_NO_ENCONTRADO"})
    return 200, {"estado": b["estado"], "anio": b["anio"], "titular": b["titular"],
                 "cuiEnmascarado": b["cui_enmascarado"], "municipio": b["municipio"],
                 "total": b["total"], "fecha": b["fecha"]}


def admin_boletos(ctx, q):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        filas = bd.filas("SELECT * FROM ornato.fn_admin_boletos(%s,%s)",
                         (s["id_usuario"], q))
    return 200, [{"codigo": b["codigo"], "anio": b["anio"], "nombre": b["nombre"],
                  "cuiEnmascarado": b["cui_enmascarado"], "total": b["total"],
                  "estado": b["estado"], "fecha": b["fecha"],
                  "motivoAnulacion": b["motivo_anulacion"] or "",
                  "solicitud": b["solicitud"] or ""} for b in filas]


def admin_anular(ctx, codigo, cuerpo):
    s = exige_sesion(ctx)
    motivo = str(cuerpo.get("motivo") or "").strip()
    if len(motivo) < 10:
        raise ErrorHttp(400, {"errores": {"motivo": "Escribe al menos 10 caracteres."}})
    with Bd(s["correo"]) as bd:
        bd.ejecutar("CALL ornato.sp_anular_por_codigo(%s,%s,%s)",
                    (s["id_usuario"], codigo, motivo))
    return 200, {"ok": True}


def admin_reporte(ctx, anio):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        r = bd.fila("SELECT * FROM ornato.fn_reporte_recaudacion(%s,%s)",
                    (s["id_usuario"], int(anio)))
    return 200, {"anio": r["anio"], "boletosEmitidos": r["boletos_emitidos"],
                 "anulados": r["anulados"], "totalRecaudado": r["total_recaudado"],
                 "porMes": r["por_mes"]}


def admin_bitacora(ctx):
    s = exige_sesion(ctx)
    with Bd(s["correo"]) as bd:
        filas = bd.filas("SELECT * FROM ornato.fn_admin_bitacora(%s, 200)",
                         (s["id_usuario"],))
    return 200, [{"fecha": b["fecha"], "usuario": b["usuario"],
                  "accion": b["accion"], "detalle": b["detalle"]} for b in filas]


def exige_sesion(ctx):
    if not ctx.get("sesion"):
        raise ErrorHttp(401, {"codigo": "SIN_SESION"})
    return ctx["sesion"]


RUTAS = [
    ("GET", r"^/departamentos/(\d+)/municipios$", lambda c, m: municipios(c, m[0])),
    ("POST", r"^/auth/registro$", lambda c, m: registro(c, c["cuerpo"])),
    ("POST", r"^/auth/login$", lambda c, m: login(c, c["cuerpo"])),
    ("POST", r"^/auth/logout$", lambda c, m: (c.update(cerrar_sesion=True), (200, {"ok": True}))[1]),
    ("GET", r"^/perfil$", lambda c, m: perfil(c)),
    ("PUT", r"^/perfil$", lambda c, m: actualizar_perfil(c, c["cuerpo"])),
    ("POST", r"^/boletos/calculo$", lambda c, m: calculo(c, c["cuerpo"])),
    ("POST", r"^/pagos$", lambda c, m: crear_pago(c, c["cuerpo"])),
    ("POST", r"^/pagos/webhook$", lambda c, m: webhook(c, c["cuerpo"], c["cabeceras"])),
    ("POST", r"^/pagos/prueba$", lambda c, m: pagar_prueba(c, c["cuerpo"])),
    ("GET", r"^/pagos/ultimo$", lambda c, m: pago_pendiente(c)),
    ("GET", r"^/pagos/ultimo/estado$", lambda c, m: estado_pago(c)),
    ("GET", r"^/boletos$", lambda c, m: mis_boletos(c)),
    ("POST", r"^/boletos/([^/]+)/solicitud-anulacion$",
     lambda c, m: solicitar_anulacion(c, m[0], c["cuerpo"])),
    ("GET", r"^/boletos/([^/]+)$", lambda c, m: ver_boleto(c, m[0])),
    ("GET", r"^/verificacion/([^/]+)$", lambda c, m: verificacion(c, m[0])),
    ("GET", r"^/boletos/([^/]+)/qr\.png$", lambda c, m: qr_boleto(c, m[0])),
    ("GET", r"^/admin/boletos$", lambda c, m: admin_boletos(c, c["consulta"].get("q", [""])[0])),
    ("POST", r"^/admin/boletos/([^/]+)/anulacion$",
     lambda c, m: admin_anular(c, m[0], c["cuerpo"])),
    ("GET", r"^/admin/reportes/recaudacion$",
     lambda c, m: admin_reporte(c, c["consulta"].get("anio", [date.today().year])[0])),
    ("GET", r"^/admin/bitacora$", lambda c, m: admin_bitacora(c)),
]


class Manejador(BaseHTTPRequestHandler):
    server_version = "OrnatoPruebas/1.0"

    def log_message(self, formato, *args):
        sys.stderr.write("%s %s\n" % (self.address_string(), formato % args))

    # ---------- utilidades ----------
    def galletas(self):
        crudo = self.headers.get("Cookie", "")
        salida = {}
        for parte in crudo.split(";"):
            if "=" in parte:
                k, v = parte.split("=", 1)
                salida[k.strip()] = urllib.parse.unquote(v.strip())
        return salida

    def responder(self, estado, cuerpo, extra=None):
        datos = json.dumps(cuerpo, ensure_ascii=False, default=json_listo).encode()
        self.send_response(estado)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(datos)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (extra or []):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(datos)

    def estatico(self, ruta):
        ruta = ruta.split("?")[0]
        if ruta in ("", "/"):
            ruta = "/index.html"
        destino = os.path.realpath(os.path.join(WEB, ruta.lstrip("/")))
        if not destino.startswith(os.path.realpath(WEB)) or not os.path.isfile(destino):
            self.send_error(404, "No encontrado")
            return
        tipo = mimetypes.guess_type(destino)[0] or "application/octet-stream"
        with open(destino, "rb") as f:
            datos = f.read()
        self.send_response(200)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(datos)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "same-origin")
        self.end_headers()
        self.wfile.write(datos)

    # ---------- despacho ----------
    def atender(self, metodo):
        partes = urllib.parse.urlparse(self.path)
        if not partes.path.startswith("/api/"):
            if metodo == "GET":
                return self.estatico(partes.path)
            return self.send_error(405, "Metodo no permitido")

        ruta = partes.path[4:]
        galletas = self.galletas()
        sesion = SESIONES.get(galletas.get("ornato_sesion", ""))
        largo = int(self.headers.get("Content-Length") or 0)
        crudo = self.rfile.read(largo) if largo else b""
        ctx = {"sesion": sesion, "consulta": urllib.parse.parse_qs(partes.query),
               "cabeceras": self.headers, "crudo": crudo, "cuerpo": {}}
        if crudo:
            try:
                ctx["cuerpo"] = json.loads(crudo.decode("utf-8"))
            except ValueError:
                return self.responder(400, {"codigo": "JSON_INVALIDO"})

        # CSRF: el token de la cabecera debe coincidir con el de la sesion.
        # El webhook no lleva sesion: lo protege su firma.
        if metodo != "GET" and ruta not in ("/auth/login", "/auth/registro", "/pagos/webhook"):
            esperado = (sesion or {}).get("csrf")
            if not esperado or self.headers.get("X-CSRF-Token") != esperado:
                return self.responder(403, {"codigo": "CSRF_INVALIDO"})

        for m, patron, accion in RUTAS:
            if m != metodo:
                continue
            coincide = re.match(patron, ruta)
            if not coincide:
                continue
            try:
                estado, cuerpo = accion(ctx, [urllib.parse.unquote(g) for g in coincide.groups()])
            except RespuestaBinaria as b:
                self.send_response(200)
                self.send_header("Content-Type", b.tipo)
                self.send_header("Content-Length", str(len(b.datos)))
                self.send_header("Cache-Control", "public, max-age=86400")
                self.end_headers()
                self.wfile.write(b.datos)
                return
            except ErrorHttp as e:
                return self.responder(e.estado, e.cuerpo or {})
            except psycopg2.Error as e:
                codigo = (e.pgcode or "").upper()
                if codigo in ERRORES:
                    est, cpo = ERRORES[codigo]
                    return self.responder(est, cpo)
                sys.stderr.write("ERROR BD %s: %s\n" % (codigo, e))
                return self.responder(500, {"codigo": "ERROR_SERVIDOR"})
            except Exception as e:                       # noqa: BLE001
                sys.stderr.write("ERROR %r\n" % (e,))
                return self.responder(500, {"codigo": "ERROR_SERVIDOR"})

            extra = []
            nueva = ctx.get("nueva_sesion")
            if nueva:
                token = secrets.token_urlsafe(32)
                SESIONES[token] = nueva
                extra.append(("Set-Cookie",
                              "ornato_sesion=%s; Path=/; HttpOnly; SameSite=Strict" % token))
                extra.append(("Set-Cookie",
                              "ornato_csrf=%s; Path=/; SameSite=Strict" % nueva["csrf"]))
            if ctx.get("cerrar_sesion"):
                SESIONES.pop(galletas.get("ornato_sesion", ""), None)
                extra.append(("Set-Cookie", "ornato_sesion=; Path=/; HttpOnly; Max-Age=0"))
                extra.append(("Set-Cookie", "ornato_csrf=; Path=/; Max-Age=0"))
            return self.responder(estado, cuerpo, extra)

        self.responder(404, {"codigo": "RUTA_NO_EXISTE"})

    def do_GET(self):
        self.atender("GET")

    def do_POST(self):
        self.atender("POST")

    def do_PUT(self):
        self.atender("PUT")


def main():
    global WEB
    p = argparse.ArgumentParser()
    p.add_argument("--web", default="../web", help="carpeta del frontend")
    p.add_argument("--puerto", type=int, default=8080)
    a = p.parse_args()
    WEB = os.path.realpath(a.web)
    if not CONEXION:
        sys.exit("Falta ORNATO_BD con los datos de conexion a PostgreSQL.")
    if not CLAVE:
        sys.exit("Falta ORNATO_CLAVE_CIFRADO (la misma con la que se cifro el DPI).")
    print("Frontend: %s" % WEB)
    print("Modo prueba (tarjetas 4242.../4000...): %s" % MODO_PRUEBA)
    print("Abre http://localhost:%d" % a.puerto)
    ThreadingHTTPServer(("127.0.0.1", a.puerto), Manejador).serve_forever()


if __name__ == "__main__":
    main()
