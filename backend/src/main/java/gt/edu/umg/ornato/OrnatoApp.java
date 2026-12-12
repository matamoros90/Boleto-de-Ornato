package gt.edu.umg.ornato;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.web.servlet.server.CookieSameSiteSupplier;
import org.springframework.context.annotation.Bean;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * API del Boleto de Ornato en linea.
 *
 * Toda la regla del Decreto 121-96 vive en PostgreSQL: esta capa no calcula
 * montos ni decide exenciones, solo llama funciones del esquema ornato con el
 * usuario de la sesion y traduce los codigos de error a respuestas HTTP.
 */
@SpringBootApplication
public class OrnatoApp {

    public static void main(String[] args) {
        SpringApplication.run(OrnatoApp.class, args);
    }

    /** La cookie de sesion no viaja en peticiones que vengan de otro sitio. */
    @Bean
    public CookieSameSiteSupplier cookieEstricta() {
        return CookieSameSiteSupplier.ofStrict();
    }

    @Bean
    public BCryptPasswordEncoder cifradorClaves() {
        return new BCryptPasswordEncoder(10);
    }

    /**
     * Spring Boot crea el gestor de transacciones, pero no esta plantilla.
     * Bd la usa para abrir una transaccion por operacion y fijar dentro de
     * ella la clave de cifrado y el usuario que queda en la bitacora.
     */
    @Bean
    public TransactionTemplate plantillaTransaccion(PlatformTransactionManager gestor) {
        return new TransactionTemplate(gestor);
    }
}
