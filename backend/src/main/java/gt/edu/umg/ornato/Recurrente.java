package gt.edu.umg.ornato;

import java.util.Map;

/**
 * Punto de contacto con la pasarela de pagos.
 *
 * Queda aparte para que se vea con claridad que es lo unico que falta
 * conectar con Recurrente de verdad. Mientras el proyecto corra con
 * ornato.modo-prueba=true, nada de esto se usa.
 */
final class Recurrente {

    private Recurrente() {
    }

    /**
     * Crea el checkout y devuelve la direccion donde la persona escribe su
     * tarjeta. Con las credenciales del comercio, aqui va un POST a la API de
     * Recurrente enviando monto, referencia y las direcciones de retorno
     * urlPublica + "/espera-pago.html".
     */
    static String crearCheckout(String referencia, Map<String, Object> pago, String urlPublica) {
        throw new UnsupportedOperationException(
            "Falta conectar Recurrente. Mientras tanto, arranque con ornato.modo-prueba=true.");
    }

    /** Lee el cuerpo de la notificacion, ya verificada su firma. */
    static Map<String, Object> leer(String crudo) {
        return Json.objeto(crudo);
    }
}
