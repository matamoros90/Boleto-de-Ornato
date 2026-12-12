(function () {
  const $ = id => document.getElementById(id);
  const V = window.OrnatoVal, UI = window.OrnatoUI, API = window.OrnatoApi;

  $("form-login").addEventListener("submit", async e => {
    e.preventDefault();
    UI.mensaje("mensaje-form", "");
    const correo = $("correo").value.trim().toLowerCase();
    const password = $("password").value;
    const errCorreo = V.correo(correo);
    const errPass = password ? "" : "Escribe tu contraseña.";
    UI.error("correo", errCorreo);
    UI.error("password", errPass);
    if (errCorreo) { $("correo").focus(); return; }
    if (errPass) { $("password").focus(); return; }

    UI.ocupado($("btn-entrar"), true, "Entrando…");
    const r = await API.login({ correo, password });
    UI.ocupado($("btn-entrar"), false);

    if (r.ok) {
      window.location.href = r.data && r.data.rol === "ADMIN" ? "admin.html" : "mis-boletos.html";
    } else if (r.status === 401) {
      UI.mensaje("mensaje-form", "El correo o la contraseña no son correctos.", "error-general");
    } else if (r.status === 0) {
      UI.mensaje("mensaje-form", "No hay conexión con el servidor. Intenta de nuevo.", "error-general");
    } else {
      UI.mensaje("mensaje-form", "No pudimos iniciar tu sesión. Intenta de nuevo en unos minutos.", "error-general");
    }
  });
})();
