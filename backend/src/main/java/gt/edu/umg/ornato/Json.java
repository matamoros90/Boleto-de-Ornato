package gt.edu.umg.ornato;

import java.util.List;
import java.util.Map;

import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;

import org.springframework.http.HttpStatus;

/** Lectura de JSON: el cuerpo del webhook y las columnas JSONB de PostgreSQL. */
final class Json {

    private static final ObjectMapper MAPEADOR = new ObjectMapper();

    private Json() {
    }

    static Map<String, Object> objeto(String texto) {
        try {
            return MAPEADOR.readValue(texto, new TypeReference<Map<String, Object>>() {});
        } catch (Exception e) {
            throw Errores.codigo(HttpStatus.BAD_REQUEST, "JSON_INVALIDO");
        }
    }

    /** Convierte una columna jsonb en lista; el driver la entrega como texto. */
    static List<Map<String, Object>> lista(Object columna) {
        if (columna == null) {
            return List.of();
        }
        try {
            return MAPEADOR.readValue(String.valueOf(columna),
                new TypeReference<List<Map<String, Object>>>() {});
        } catch (Exception e) {
            throw new IllegalStateException("No se pudo leer el JSON de la base", e);
        }
    }
}
