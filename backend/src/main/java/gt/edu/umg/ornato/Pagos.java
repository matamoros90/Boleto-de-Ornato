package gt.edu.umg.ornato;

import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Map;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import jakarta.servlet.http.HttpServletRequest;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.client.j2se.MatrixToImageWriter;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import static gt.edu.umg.ornato.Controlador.mapa;
import static gt.edu.umg.ornato.Controlador.texto;

/**
 * Pago con tarjeta y codigo QR del comprobante.
 *
 * El numero de tarjeta nunca pasa por este servidor: la persona lo escribe en
 * el sitio de la pasarela. Aqui solo se registra el cobro, se recibe la
 * notificacion firmada y se emite el boleto.
 */
@RestController
@RequestMapping("/api")
public class Pagos {

    private final Bd bd;
    private final String secretoWebhook;
    private final boolean modoPrueba;
    private final String urlPublica;

    public Pagos(Bd bd,
                 @Value("${ornato.webhook-secreto:}") String secretoWebhook,
                 @Value("${ornato.modo-prueba:false}") boolean modoPrueba,
                 @Value("${ornato.url-publica}") String urlPublica) {
        this.bd = bd;
        this.secretoWebhook = secretoWebhook;
        this.modoPrueba = modoPrueba;
        this.urlPublica = urlPublica.replaceAll("/+$", "");
    }

    /** Paso 1: deja el cobro en espera y manda a la persona a pagar. */
    @PostMapping("/pagos")
    public ResponseEntity<Map<String, Object>> crear(@RequestBody Map<String, Object> c,
                                                     HttpServletRequest p) {
        int id = Sesion.exigir(p);
        BigDecimal ingreso = Controlador.monto(c, "ingresoMensual");
        String referencia = "orn_" + Sesion.nuevoToken().replaceAll("[^A-Za-z0-9]", "");

        Map<String, Object> pago = bd.como(Sesion.correo(p), () -> bd.fila(
            "SELECT ornato.fn_iniciar_pago(?,?,?) AS id_pago", id, ingreso, referencia));

        // Con la pasarela de verdad, aqui se crea el checkout en Recurrente y
        // se devuelve la URL que esa respuesta trae.
        String destino = modoPrueba
            ? "pasarela-simulada.html"
            : Recurrente.crearCheckout(referencia, pago, urlPublica);
        return ResponseEntity.status(HttpStatus.CREATED).body(mapa("urlPago", destino));
    }

    /** Lo que consulta la pantalla de espera mientras llega la notificacion. */
    @GetMapping("/pagos/ultimo/estado")
    public Map<String, Object> estado(HttpServletRequest p) {
        int id = Sesion.exigir(p);
        Map<String, Object> f = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_estado_ultimo_pago(?)", id));
        if (f == null) {
            return mapa("estado", "PENDIENTE");
        }
        return mapa("estado", f.get("estado"), "codigo", f.get("codigo"), "monto", f.get("monto"));
    }

    /** Monto en espera, para mostrarlo en la pantalla de la tarjeta. */
    @GetMapping("/pagos/ultimo")
    public Map<String, Object> pendiente(HttpServletRequest p) {
        int id = Sesion.exigir(p);
        Map<String, Object> f = bd.como(Sesion.correo(p),
            () -> bd.fila("SELECT * FROM ornato.fn_pago_pendiente(?)", id));
        if (f == null) {
            throw Errores.codigo(HttpStatus.NOT_FOUND, "SIN_PEDIDO");
        }
        return mapa("total", f.get("monto"), "factura", f.get("numero_factura"));
    }

    /**
     * Notificacion de la pasarela. Se comprueba la firma ANTES de tocar la
     * base: sin esto, cualquiera que descubra la direccion podria dar por
     * pagado un boleto.
     */
    @PostMapping("/pagos/webhook")
    public Map<String, Object> webhook(@RequestBody String crudo,
                                       @RequestHeader(name = "X-Recurrente-Signature",
                                                      required = false) String firma) {
        if (secretoWebhook == null || secretoWebhook.isBlank()) {
            throw Errores.codigo(HttpStatus.SERVICE_UNAVAILABLE, "WEBHOOK_SIN_CONFIGURAR");
        }
        if (!firmaValida(crudo, firma)) {
            throw Errores.codigo(HttpStatus.UNAUTHORIZED, "FIRMA_INVALIDA");
        }
        Map<String, Object> aviso = Recurrente.leer(crudo);
        bd.como(null, () -> {
            bd.ejecutar("CALL ornato.sp_procesar_notificacion(?,?,?,?,?,NULL)",
                texto(aviso, "referencia"), texto(aviso, "estado"),
                new BigDecimal(texto(aviso, "monto")),
                texto(aviso, "marca").isEmpty() ? "N/D" : texto(aviso, "marca"),
                texto(aviso, "ultimos4").isEmpty() ? "----" : texto(aviso, "ultimos4"));
            return null;
        });
        return Map.of("ok", true);
    }

    private boolean firmaValida(String crudo, String firma) {
        if (firma == null || firma.isBlank()) {
            return false;
        }
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secretoWebhook.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            String esperada = HexFormat.of()
                .formatHex(mac.doFinal(crudo.getBytes(StandardCharsets.UTF_8)));
            return MessageDigest.isEqual(esperada.getBytes(StandardCharsets.UTF_8),
                                         firma.trim().toLowerCase().getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * Pasarela de prueba. Ocupa el lugar de Recurrente para poder demostrar el
     * sistema sin credenciales. Se apaga con ornato.modo-prueba=false y
     * entonces esta direccion responde 404.
     */
    @PostMapping("/pagos/prueba")
    public Map<String, Object> pagarEnPruebas(@RequestBody Map<String, Object> c,
                                              HttpServletRequest p) {
        if (!modoPrueba) {
            throw Errores.codigo(HttpStatus.NOT_FOUND, "NO_DISPONIBLE");
        }
        int id = Sesion.exigir(p);
        String numero = texto(c, "numero").replaceAll("\\D", "");
        String estado;
        String ult4;
        if ("4242424242424242".equals(numero)) {
            estado = "APROBADO";
            ult4 = "4242";
        } else if ("4000000000000002".equals(numero)) {
            estado = "RECHAZADO";
            ult4 = "0002";
        } else {
            return mapa("resultado", "INVALIDA");
        }
        return bd.como(Sesion.correo(p), () -> {
            Map<String, Object> pago = bd.fila("SELECT * FROM ornato.fn_pago_pendiente(?)", id);
            if (pago == null) {
                throw Errores.codigo(HttpStatus.NOT_FOUND, "SIN_PEDIDO");
            }
            bd.ejecutar("CALL ornato.sp_procesar_notificacion(?,?,?,?,?,NULL)",
                pago.get("referencia"), estado, pago.get("monto"), "VISA", ult4);
            return mapa("resultado", estado);
        });
    }

    /** Codigo QR del comprobante: apunta a la pagina publica de verificacion. */
    @GetMapping(value = "/boletos/{codigo}/qr.png", produces = MediaType.IMAGE_PNG_VALUE)
    public ResponseEntity<byte[]> qr(@PathVariable String codigo) {
        if (!codigo.matches("[0-9A-Fa-f]{12}")) {
            throw Errores.codigo(HttpStatus.NOT_FOUND, "BOLETO_NO_ENCONTRADO");
        }
        try {
            String destino = urlPublica + "/verificar.html?codigo=" + codigo.toUpperCase();
            BitMatrix matriz = new QRCodeWriter().encode(destino, BarcodeFormat.QR_CODE, 240, 240,
                Map.of(EncodeHintType.ERROR_CORRECTION, ErrorCorrectionLevel.M,
                       EncodeHintType.MARGIN, 1));
            ByteArrayOutputStream salida = new ByteArrayOutputStream();
            MatrixToImageWriter.writeToStream(matriz, "PNG", salida);
            return ResponseEntity.ok()
                .cacheControl(CacheControl.maxAge(java.time.Duration.ofDays(1)).cachePublic())
                .contentType(MediaType.IMAGE_PNG)
                .body(salida.toByteArray());
        } catch (Exception e) {
            throw new IllegalStateException("No se pudo generar el codigo QR", e);
        }
    }
}
