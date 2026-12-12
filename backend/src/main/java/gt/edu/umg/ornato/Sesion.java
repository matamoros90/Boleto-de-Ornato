package gt.edu.umg.ornato;

import java.io.IOException;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Set;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.Cookie;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.servlet.http.HttpSession;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Sesion del usuario y proteccion contra CSRF.
 *
 * La sesion va en la cookie JSESSIONID (HttpOnly, SameSite=Strict). Al entrar
 * se genera ademas un token que se guarda en la sesion y se copia a la cookie
 * ornato_csrf, que SI es legible por JavaScript. El navegador debe devolver
 * ese mismo valor en la cabecera X-CSRF-Token al escribir: un sitio ajeno
 * puede provocar la peticion, pero no puede leer la cookie para copiar el
 * token.
 */
@Component
public class Sesion extends OncePerRequestFilter {

    public static final String USUARIO = "ornato_usuario";
    public static final String CORREO = "ornato_correo";
    public static final String ROL = "ornato_rol";
    public static final String CSRF = "ornato_csrf";

    /** Rutas que escriben sin sesion previa y por eso no llevan token. */
    private static final Set<String> SIN_TOKEN = Set.of(
        "/api/auth/login", "/api/auth/registro", "/api/pagos/webhook");

    private static final SecureRandom AZAR = new SecureRandom();

    private final boolean cookieSegura;
    private final int segundosToken;

    public Sesion(@Value("${ornato.cookie-segura:true}") boolean cookieSegura,
                  @Value("${ornato.sesion-dias:90}") int diasSesion) {
        this.cookieSegura = cookieSegura;
        // El token CSRF vive lo mismo que la sesion. Si se borrara al cerrar el
        // navegador, el usuario seguiria con sesion pero ya no podria escribir.
        this.segundosToken = diasSesion * 24 * 60 * 60;
    }

    public static String nuevoToken() {
        byte[] b = new byte[24];
        AZAR.nextBytes(b);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(b);
    }

    /** Deja el token donde el navegador pueda leerlo para reenviarlo. */
    public void publicarToken(HttpServletResponse respuesta, String token, boolean borrar) {
        Cookie c = new Cookie(CSRF, borrar ? "" : token);
        c.setPath("/");
        c.setHttpOnly(false);          // el frontend lo lee para la cabecera
        c.setSecure(cookieSegura);
        c.setMaxAge(borrar ? 0 : segundosToken);
        c.setAttribute("SameSite", "Strict");
        respuesta.addCookie(c);
    }

    @Override
    protected void doFilterInternal(HttpServletRequest peticion, HttpServletResponse respuesta,
                                    FilterChain cadena) throws ServletException, IOException {
        String ruta = peticion.getRequestURI();
        boolean escribe = !"GET".equals(peticion.getMethod()) && !"HEAD".equals(peticion.getMethod());

        if (escribe && ruta.startsWith("/api/") && !SIN_TOKEN.contains(ruta)) {
            HttpSession s = peticion.getSession(false);
            Object esperado = s == null ? null : s.getAttribute(CSRF);
            String recibido = peticion.getHeader("X-CSRF-Token");
            if (esperado == null || recibido == null || !esperado.equals(recibido)) {
                respuesta.setStatus(HttpStatus.FORBIDDEN.value());
                respuesta.setContentType("application/json;charset=UTF-8");
                respuesta.getWriter().write("{\"codigo\":\"CSRF_INVALIDO\"}");
                return;
            }
        }
        cadena.doFilter(peticion, respuesta);
    }

    // ---- datos de la sesion en curso ----

    public static Integer idUsuario(HttpServletRequest p) {
        HttpSession s = p.getSession(false);
        return s == null ? null : (Integer) s.getAttribute(USUARIO);
    }

    public static String correo(HttpServletRequest p) {
        HttpSession s = p.getSession(false);
        return s == null ? null : (String) s.getAttribute(CORREO);
    }

    /** Id del usuario en sesion; si no hay sesion, corta con 401. */
    public static int exigir(HttpServletRequest p) {
        Integer id = idUsuario(p);
        if (id == null) {
            throw new Errores.SinSesion();
        }
        return id;
    }
}
