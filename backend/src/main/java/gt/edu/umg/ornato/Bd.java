package gt.edu.umg.ornato;

import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.PreparedStatementCallback;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Acceso a PostgreSQL.
 *
 * Cada operacion corre dentro de una transaccion que empieza fijando dos
 * valores de sesion:
 *
 *   ornato.clave       la clave con la que se cifra el DPI. Nunca se guarda
 *                      en la base: viaja como parametro, no concatenada en
 *                      el texto del SQL.
 *   ornato.usuario_app el correo de quien hace la operacion, que es lo que
 *                      la bitacora deja registrado.
 *
 * Los dos se fijan con el tercer argumento en true, asi que valen solo
 * mientras dura la transaccion y no se quedan pegados a la conexion cuando
 * esta vuelve al pool.
 */
@Component
public class Bd {

    private final JdbcTemplate jdbc;
    private final TransactionTemplate tx;
    private final String claveCifrado;

    public Bd(JdbcTemplate jdbc, TransactionTemplate tx,
              @Value("${ornato.clave-cifrado}") String claveCifrado) {
        this.jdbc = jdbc;
        this.tx = tx;
        this.claveCifrado = claveCifrado;
        if (claveCifrado == null || claveCifrado.isBlank()) {
            throw new IllegalStateException(
                "Falta ornato.clave-cifrado (variable ORNATO_CLAVE_CIFRADO).");
        }
    }

    /** Ejecuta el trabajo en una transaccion, a nombre de quien va la sesion. */
    public <T> T como(String correo, Supplier<T> trabajo) {
        return tx.execute(estado -> {
            jdbc.queryForObject("SELECT set_config('ornato.clave', ?, true)",
                                String.class, claveCifrado);
            jdbc.queryForObject("SELECT set_config('ornato.usuario_app', ?, true)",
                                String.class, correo == null ? "SISTEMA" : correo);
            return trabajo.get();
        });
    }

    public List<Map<String, Object>> filas(String sql, Object... parametros) {
        return jdbc.queryForList(sql, parametros);
    }

    /** Devuelve la primera fila, o null si la consulta no trajo ninguna. */
    public Map<String, Object> fila(String sql, Object... parametros) {
        List<Map<String, Object>> r = jdbc.queryForList(sql, parametros);
        return r.isEmpty() ? null : r.get(0);
    }

    /**
     * Corre un CALL o una sentencia sin leer datos. Usa execute() y no update():
     * los procedimientos con parametros INOUT (sp_procesar_notificacion)
     * devuelven una fila, y update() la rechaza con "Se retorno un resultado
     * cuando no se esperaba ninguno".
     */
    public void ejecutar(String sql, Object... parametros) {
        jdbc.execute(sql, (PreparedStatementCallback<Boolean>) ps -> {
            for (int i = 0; i < parametros.length; i++) {
                ps.setObject(i + 1, parametros[i]);
            }
            return ps.execute();
        });
    }
}
