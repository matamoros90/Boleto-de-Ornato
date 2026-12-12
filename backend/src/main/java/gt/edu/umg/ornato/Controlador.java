package gt.edu.umg.ornato;

import java.math.BigDecimal;
import java.sql.Timestamp;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.servlet.http.HttpSession;

import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Endpoints del contribuyente. Cada uno es una llamada a una funcion del
 * esquema ornato; aqui no hay reglas del arbitrio.
 */
@RestController
@RequestMapping("/api")
public class Controlador {

    private final Bd bd;
    private final Sesion sesion;
    private final BCryptPasswordEncoder cifrador;

    public Controlador(Bd bd, Sesion sesion, BCryptPasswordEncoder cifrador) {
        this.bd = bd;
        this.sesion = sesion;
        this.cifrador = cifrador;
    }

    // ---------- utilidades ----------

    /** Como Map.of, pero acepta valores nulos (motivo, codigo, telefono...). */
    static Map<String, Object> mapa(Object... pares) {
        Map<String, Object> m = new LinkedHashMap<>();
        for (int i = 0; i < pares.length; i += 2) {
            m.put((String) pares[i], valor(pares[i + 1]));
        }
        return m;
    }

    /** Fechas en formato ISO y textos sin espacios de relleno de CHAR(n). */
    static Object valor(Object v) {
        if (v instanceof Timestamp t) {
            return t.toLocalDateTime().toString();
        }
        if (v instanceof java.sql.Date d) {
            return d.toLocalDate().toString();
        }
        if (v instanceof String s) {
            return s.trim();
        }
        return v;
    }

    static String texto(Map<String, Object> cuerpo, String campo) {
        Object v = cuerpo.get(campo);
        return v == null ? "" : String.valueOf(v).trim();
    }

    static BigDecimal monto(Map<String, Object> cuerpo, String campo) {
        try {
            return new BigDecimal(texto(cuerpo, campo));
        } catch (NumberFormatException e) {
            throw Errores.campo(campo, "Escribe un monto valido, por ejemplo 3500.");
        }
    }

    // ---------- catalogos ----------

    @GetMapping("/departamentos/{id}/municipios")
    public List<Map<String, Object>> municipios(@PathVariable int id) {
        return bd.como(null, () -> {
            List<Map<String, Object>> salida = new ArrayList<>();
            for (Map<String, Object> m : bd.filas("SELECT id, nombre FROM ornato.fn_municipios(?)", id)) {
                salida.add(mapa("id", m.get("id"), "nombre", m.get("nombre")));
            }
            return salida;
        });
    }

    // ---------- cuenta ----------

    @PostMapping("/auth/registro")
    public ResponseEntity<Map<String, Object>> registro(@RequestBody Map<String, Object> c) {
        for (String campo : List.of("correo", "password", "nombres", "apellidos",
                                    "fechaNacimiento", "cui")) {
            if (texto(c, campo).isEmpty()) {
                throw Errores.campo(campo, "Este dato es obligatorio.");
            }
        }
        if (texto(c, "password").length() < 8) {
            throw Errores.campo("password", "Usa al menos 8 caracteres.");
        }
        String hash = cifrador.encode(texto(c, "password"));
        bd.como(texto(c, "correo"), () -> {
            bd.fila("SELECT ornato.fn_registrar_cuenta(?,?,?,?,?,?::date,?,?,?,?,?) AS id",
                texto(c, "correo"), hash, texto(c, "cui"), texto(c, "nombres"),
                texto(c, "apellidos"), texto(c, "fechaNacimiento"),
                Integer.parseInt(texto(c, "departamentoId")),
                Integer.parseInt(texto(c, "municipioId")),
                texto(c, "nit").isEmpty() ? "CF" : texto(c, "nit"),
                texto(c, "direccion").isEmpty() ? "CIUDAD" : texto(c, "direccion"),
                texto(c, "telefono").isEmpty() ? null : texto(c, "telefono"));
            return null;
        });
        return ResponseEntity.status(HttpStatus.CREATED).body(Map.of("ok", true));
    }

    @PostMapping("/auth/login")
    public Map<String, Object> login(@RequestBody Map<String, Object> c,
                                     HttpServletRequest peticion,
                                     HttpServletResponse respuesta) {
        String correo = texto(c, "correo").toLowerCase();
        String clave = texto(c, "password");
        Map<String, Object> u = bd.como(null,
            () -> bd.fila("SELECT * FROM ornato.fn_credenciales(?)", correo));

        boolean valido = u != null
            && Boolean.TRUE.equals(u.get("activo"))
            && cifrador.matches(clave, String.valueOf(u.get("contrasena_hash")));
        if (!valido) {
            // Mismo mensaje exista o no el correo: no se revela quien tiene cuenta.
            throw Errores.codigo(HttpStatus.UNAUTHORIZED, "CREDENCIALES_INVALIDAS");
        }

        HttpSession vieja = peticion.getSession(false);
        if (vieja != null) {
            vieja.invalidate();           // evita fijacion de sesion
        }
        HttpSession s = peticion.getSession(true);
        String token = Sesion.nuevoToken();
        s.setAttribute(Sesion.USUARIO, ((Number) u.get("id_usuario")).intValue());
        s.setAttribute(Sesion.CORREO, String.valueOf(u.get("correo")).trim());
        s.setAttribute(Sesion.ROL, String.valueOf(u.get("rol")).trim());
        s.setAttribute(Sesion.CSRF, token);
        sesion.publicarToken(respuesta, token, false);
        return mapa("ok", true, "rol", u.get("rol"));
    }

    @PostMapping("/auth/logout")
    public Map<String, Object> salir(HttpServletRequest peticion, HttpServletResponse respuesta) {
        HttpSession s = peticion.getSession(false);
        if (s != null) {
            s.invalidate();
        }
        sesion.publicarToken(respuesta, "", true);
        return Map.of("ok", true);
    }

    @GetMapping("/perfil")
    public Map<String, Object> perfil(HttpServletRequest p) {
        int id = Sesion.exigir(p);
        Map<String, Object> f = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_perfil(?)", id));
        if (f == null) {
            throw Errores.codigo(HttpStatus.CONFLICT, "USUARIO_SIN_PERFIL");
        }
        return mapa(
            "nombres", f.get("nombres"), "apellidos", f.get("apellidos"),
            "cuiEnmascarado", f.get("cui"), "nit", f.get("nit"),
            "fechaNacimiento", f.get("fecha_nacimiento"), "direccion", f.get("direccion"),
            "departamento", f.get("departamento"), "municipio", f.get("municipio"),
            "telefono", f.get("telefono"), "rol", f.get("rol"));
    }

    /**
     * La persona corrige su direccion, telefono y NIT. El id sale de la sesion,
     * nunca del cuerpo; las reglas las valida fn_actualizar_perfil. Responde con
     * el perfil ya actualizado para que la pantalla muestre lo que quedo guardado.
     */
    @PutMapping("/perfil")
    public Map<String, Object> actualizarPerfil(@RequestBody Map<String, Object> c,
                                                HttpServletRequest p) {
        int id = Sesion.exigir(p);
        bd.como(Sesion.correo(p), () -> {
            bd.fila("SELECT ornato.fn_actualizar_perfil(?,?,?,?)",
                id, texto(c, "direccion"), texto(c, "telefono"), texto(c, "nit"));
            return null;
        });
        return perfil(p);
    }

    // ---------- calculo y boletos ----------

    @PostMapping("/boletos/calculo")
    public Map<String, Object> calculo(@RequestBody Map<String, Object> c, HttpServletRequest p) {
        int id = Sesion.exigir(p);
        BigDecimal ingreso = monto(c, "ingresoMensual");
        if (ingreso.signum() < 0) {
            throw Errores.campo("ingresoMensual", "Escribe un monto valido, por ejemplo 3500.");
        }
        Map<String, Object> f = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_cotizar(?, ?)", id, ingreso));
        BigDecimal multa = (BigDecimal) f.get("multa");
        return mapa(
            "exento", f.get("exento"), "motivo", f.get("motivo"),
            "extemporaneo", multa != null && multa.signum() > 0,
            "arbitrio", f.get("arbitrio"), "multa", multa, "total", f.get("total"),
            "fechaLimite", f.get("fecha_limite"));
    }

    @GetMapping("/boletos")
    public List<Map<String, Object>> misBoletos(HttpServletRequest p) {
        int id = Sesion.exigir(p);
        return bd.como(Sesion.correo(p), () -> {
            List<Map<String, Object>> salida = new ArrayList<>();
            for (Map<String, Object> b : bd.filas("SELECT * FROM ornato.fn_mis_boletos(?)", id)) {
                salida.add(mapa("codigo", b.get("codigo"), "anio", b.get("anio_fiscal"),
                    "total", b.get("total"), "estado", b.get("estado"),
                    "fecha", b.get("fecha_emision"), "solicitud", b.get("solicitud_pendiente")));
            }
            return salida;
        });
    }

    @GetMapping("/boletos/{codigo}")
    public Map<String, Object> boleto(@PathVariable String codigo, HttpServletRequest p) {
        int id = Sesion.exigir(p);
        Map<String, Object> b = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_mi_boleto(?, ?)", id, codigo));
        if (b == null) {
            throw Errores.codigo(HttpStatus.NOT_FOUND, "BOLETO_NO_ENCONTRADO");
        }
        Map<String, Object> salida = mapa(
            "codigo", b.get("codigo"), "anio", b.get("anio"), "nombre", b.get("nombre"),
            "cuiEnmascarado", b.get("cui_enmascarado"), "nit", b.get("nit"),
            "municipio", b.get("municipio"), "departamento", b.get("departamento"),
            "rangoMin", b.get("rango_min"), "rangoMax", b.get("rango_max"));
        salida.putAll(mapa(
            "arbitrio", b.get("arbitrio"), "multa", b.get("multa"), "total", b.get("total"),
            "totalLetras", b.get("total_letras"), "estado", b.get("estado"),
            "fecha", b.get("fecha"), "tarjetaMarca", b.get("tarjeta_marca"),
            "tarjetaUlt4", b.get("tarjeta_ultimos4")));
        return salida;
    }

    @PostMapping("/boletos/{codigo}/solicitud-anulacion")
    public ResponseEntity<Map<String, Object>> solicitar(@PathVariable String codigo,
                                                         @RequestBody Map<String, Object> c,
                                                         HttpServletRequest p) {
        int id = Sesion.exigir(p);
        String motivo = texto(c, "motivo");
        if (motivo.length() < 10) {
            throw Errores.campo("motivo", "Escribe al menos 10 caracteres.");
        }
        bd.como(Sesion.correo(p), () -> bd.fila(
            "SELECT ornato.fn_solicitar_anulacion(?,?,?) AS id", id, codigo, motivo));
        return ResponseEntity.status(HttpStatus.CREATED).body(Map.of("ok", true));
    }

    /** Verificacion publica: la pagina a la que apunta el codigo QR. */
    @GetMapping("/verificacion/{codigo}")
    public Map<String, Object> verificacion(@PathVariable String codigo) {
        Map<String, Object> b = bd.como(null,
            () -> bd.fila("SELECT * FROM ornato.fn_verificar_boleto(?)", codigo));
        if (b == null) {
            throw Errores.codigo(HttpStatus.NOT_FOUND, "BOLETO_NO_ENCONTRADO");
        }
        return mapa("estado", b.get("estado"), "anio", b.get("anio"),
            "titular", b.get("titular"), "cuiEnmascarado", b.get("cui_enmascarado"),
            "municipio", b.get("municipio"), "total", b.get("total"),
            "fecha", b.get("fecha"));
    }

    @GetMapping("/salud")
    public Map<String, Object> salud() {
        Map<String, Object> f = bd.como(null, () -> bd.fila("SELECT now() AS ahora"));
        return mapa("ok", true, "fecha", f.get("ahora"), "hoy", LocalDate.now().toString());
    }
}
