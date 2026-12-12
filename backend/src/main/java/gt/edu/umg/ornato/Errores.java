package gt.edu.umg.ornato;

import java.sql.SQLException;
import java.util.LinkedHashMap;
import java.util.Map;

import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/**
 * Traduce los errores de PostgreSQL a respuestas HTTP.
 *
 * Las funciones del esquema ornato levantan codigos SQLSTATE propios (OR001 a
 * OR016) justo para esto: el backend no compara mensajes en espanol, que se
 * romperian en cuanto alguien corrija una tilde.
 */
@RestControllerAdvice
public class Errores {

    public static class SinSesion extends RuntimeException {}

    public static class Rechazo extends RuntimeException {
        final HttpStatus estado;
        final Map<String, Object> cuerpo;

        public Rechazo(HttpStatus estado, Map<String, Object> cuerpo) {
            this.estado = estado;
            this.cuerpo = cuerpo;
        }
    }

    public static Rechazo campo(String nombre, String mensaje) {
        return new Rechazo(HttpStatus.BAD_REQUEST, Map.of("errores", Map.of(nombre, mensaje)));
    }

    public static Rechazo codigo(HttpStatus estado, String codigo) {
        return new Rechazo(estado, Map.of("codigo", codigo));
    }

    private static final Map<String, Object[]> POR_SQLSTATE = new LinkedHashMap<>();
    static {
        POR_SQLSTATE.put("OR001", new Object[]{HttpStatus.BAD_REQUEST, "cui",
            "El CUI no es valido. Revisa los digitos."});
        POR_SQLSTATE.put("OR002", new Object[]{HttpStatus.CONFLICT, "CUI_EXISTE"});
        POR_SQLSTATE.put("OR003", new Object[]{HttpStatus.CONFLICT, "CORREO_EXISTE"});
        POR_SQLSTATE.put("OR004", new Object[]{HttpStatus.BAD_REQUEST, "municipio",
            "El municipio no existe en ese departamento."});
        POR_SQLSTATE.put("OR005", new Object[]{HttpStatus.BAD_REQUEST, "nacimiento",
            "La fecha de nacimiento no es valida."});
        POR_SQLSTATE.put("OR006", new Object[]{HttpStatus.CONFLICT, "USUARIO_SIN_PERFIL"});
        POR_SQLSTATE.put("OR007", new Object[]{HttpStatus.CONFLICT, "SIN_PLAZO_CONFIGURADO"});
        POR_SQLSTATE.put("OR008", new Object[]{HttpStatus.NOT_FOUND, "BOLETO_NO_ENCONTRADO"});
        POR_SQLSTATE.put("OR009", new Object[]{HttpStatus.CONFLICT, "SOLICITUD_EXISTENTE"});
        POR_SQLSTATE.put("OR010", new Object[]{HttpStatus.CONFLICT, "BOLETO_YA_EMITIDO"});
        POR_SQLSTATE.put("OR011", new Object[]{HttpStatus.CONFLICT, "CONTRIBUYENTE_EXENTO"});
        POR_SQLSTATE.put("OR012", new Object[]{HttpStatus.FORBIDDEN, "SOLO_ADMIN"});
        POR_SQLSTATE.put("OR013", new Object[]{HttpStatus.CONFLICT, "YA_ANULADO"});
        POR_SQLSTATE.put("OR014", new Object[]{HttpStatus.BAD_REQUEST, "direccion",
            "Escribe tu direccion completa (al menos 5 caracteres)."});
        POR_SQLSTATE.put("OR015", new Object[]{HttpStatus.BAD_REQUEST, "telefono",
            "Escribe 8 digitos, sin guion."});
        POR_SQLSTATE.put("OR016", new Object[]{HttpStatus.BAD_REQUEST, "nit",
            "Escribe solo tu NIT, por ejemplo 1234567-8, o dejalo vacio."});
        POR_SQLSTATE.put("23514", new Object[]{HttpStatus.BAD_REQUEST, "motivo",
            "Escribe al menos 10 caracteres."});
    }

    @ExceptionHandler(SinSesion.class)
    public ResponseEntity<Map<String, Object>> sinSesion(SinSesion e) {
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("codigo", "SIN_SESION"));
    }

    @ExceptionHandler(Rechazo.class)
    public ResponseEntity<Map<String, Object>> rechazo(Rechazo e) {
        return ResponseEntity.status(e.estado).body(e.cuerpo);
    }

    @ExceptionHandler(DataAccessException.class)
    public ResponseEntity<Map<String, Object>> bd(DataAccessException e) {
        String estado = null;
        Throwable raiz = e.getMostSpecificCause();
        if (raiz instanceof SQLException sql) {
            estado = sql.getSQLState();
        }
        Object[] traduccion = estado == null ? null : POR_SQLSTATE.get(estado.toUpperCase());
        if (traduccion == null) {
            // Nada de detalles de la base hacia el navegador; al registro si.
            org.slf4j.LoggerFactory.getLogger(Errores.class)
                .error("Error de base de datos ({})", estado, e);
            return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                .body(Map.of("codigo", "ERROR_SERVIDOR"));
        }
        HttpStatus http = (HttpStatus) traduccion[0];
        if (traduccion.length == 3) {
            return ResponseEntity.status(http)
                .body(Map.of("errores", Map.of((String) traduccion[1], traduccion[2])));
        }
        return ResponseEntity.status(http).body(Map.of("codigo", traduccion[1]));
    }
}
