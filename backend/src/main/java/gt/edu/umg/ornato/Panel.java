package gt.edu.umg.ornato;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import jakarta.servlet.http.HttpServletRequest;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import static gt.edu.umg.ornato.Controlador.mapa;
import static gt.edu.umg.ornato.Controlador.texto;

/**
 * Panel del administrador.
 *
 * El rol NO se decide aqui: el id que se manda es el de la sesion y las
 * funciones de PostgreSQL rechazan con SOLO_ADMIN a quien no tenga el rol.
 * Asi queda la misma regla aunque alguien llame la funcion por otro camino.
 */
@RestController
@RequestMapping("/api/admin")
public class Panel {

    private final Bd bd;

    public Panel(Bd bd) {
        this.bd = bd;
    }

    @GetMapping("/boletos")
    public List<Map<String, Object>> boletos(@RequestParam(name = "q", required = false) String q,
                                             HttpServletRequest p) {
        int admin = Sesion.exigir(p);
        return bd.como(Sesion.correo(p), () -> {
            List<Map<String, Object>> salida = new ArrayList<>();
            for (Map<String, Object> b : bd.filas(
                    "SELECT * FROM ornato.fn_admin_boletos(?, ?)", admin, q == null ? "" : q)) {
                salida.add(mapa(
                    "codigo", b.get("codigo"), "anio", b.get("anio"), "nombre", b.get("nombre"),
                    "cuiEnmascarado", b.get("cui_enmascarado"), "total", b.get("total"),
                    "estado", b.get("estado"), "fecha", b.get("fecha"),
                    "motivoAnulacion", b.get("motivo_anulacion") == null ? "" : b.get("motivo_anulacion"),
                    "solicitud", b.get("solicitud") == null ? "" : b.get("solicitud")));
            }
            return salida;
        });
    }

    @PostMapping("/boletos/{codigo}/anulacion")
    public Map<String, Object> anular(@PathVariable String codigo,
                                      @RequestBody Map<String, Object> c,
                                      HttpServletRequest p) {
        int admin = Sesion.exigir(p);
        String motivo = texto(c, "motivo");
        if (motivo.length() < 10) {
            throw Errores.campo("motivo", "Escribe al menos 10 caracteres.");
        }
        bd.como(Sesion.correo(p), () -> {
            bd.ejecutar("CALL ornato.sp_anular_por_codigo(?,?,?)", admin, codigo, motivo);
            return null;
        });
        return Map.of("ok", true);
    }

    @GetMapping("/reportes/recaudacion")
    public Map<String, Object> recaudacion(@RequestParam(name = "anio", required = false) Integer anio,
                                           HttpServletRequest p) {
        int admin = Sesion.exigir(p);
        int ano = anio == null ? java.time.LocalDate.now().getYear() : anio;
        Map<String, Object> r = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_reporte_recaudacion(?, ?)", admin, ano));
        return mapa("anio", r.get("anio"),
            "boletosEmitidos", r.get("boletos_emitidos"),
            "anulados", r.get("anulados"),
            "totalRecaudado", r.get("total_recaudado"),
            "porMes", Json.lista(r.get("por_mes")));
    }

    @GetMapping("/bitacora")
    public List<Map<String, Object>> bitacora(HttpServletRequest p) {
        int admin = Sesion.exigir(p);
        return bd.como(Sesion.correo(p), () -> {
            List<Map<String, Object>> salida = new ArrayList<>();
            for (Map<String, Object> b : bd.filas(
                    "SELECT * FROM ornato.fn_admin_bitacora(?, 200)", admin)) {
                salida.add(mapa("fecha", b.get("fecha"), "usuario", b.get("usuario"),
                    "accion", b.get("accion"), "detalle", b.get("detalle")));
            }
            return salida;
        });
    }
}
