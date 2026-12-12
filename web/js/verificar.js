(function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI;

  async function verificar(codigo) {
    UI.error("codigo", "");
    $("resultado").hidden = true;
    UI.ocupado($("btn"), true, "Verificando…");
    const r = await window.OrnatoApi.verificar(codigo);
    UI.ocupado($("btn"), false);
    const sec = $("resultado");
    sec.hidden = false;
    sec.className = "panel resultado separado";
    if (r.status === 404) {
      sec.classList.add("no-encontrado");
      $("r-titulo").textContent = "No encontramos este boleto";
      $("r-datos").hidden = true;
      $("r-texto").textContent = "Revisa que el código esté completo. Si lo escribiste bien, el boleto no existe en el sistema.";
      return;
    }
    if (!r.ok) {
      sec.classList.add("no-encontrado");
      $("r-titulo").textContent = "No pudimos verificar el boleto";
      $("r-datos").hidden = true;
      $("r-texto").textContent = "Intenta de nuevo en unos minutos.";
      return;
    }
    const b = r.data, vigente = b.estado === "VIGENTE";
    if (!vigente) sec.classList.add("anulado");
    $("r-titulo").textContent = vigente ? "Boleto válido" : "Boleto anulado";
    $("r-datos").hidden = false;
    $("r-titular").textContent = b.titular;
    $("r-cui").textContent = b.cuiEnmascarado;
    $("r-anio").textContent = b.anio;
    $("r-muni").textContent = b.municipio;
    $("r-total").textContent = UI.dinero(b.total);
    $("r-fecha").textContent = UI.fecha(b.fecha);
    $("r-texto").textContent = vigente ? "Este boleto fue emitido por el sistema de prueba académica y no tiene validez oficial."
                                       : "Este boleto fue anulado y ya no es válido.";
  }

  $("form-codigo").addEventListener("submit", e => {
    e.preventDefault();
    const c = $("codigo").value.trim().toUpperCase();
    if (!window.ORNATO_CONFIG.CODIGO_BOLETO.test(c)) {
      UI.error("codigo", "Escribe los 12 caracteres del código, por ejemplo " + window.ORNATO_CONFIG.CODIGO_EJEMPLO + ".");
      return;
    }
    verificar(c);
  });
  const inicial = (new URLSearchParams(window.location.search).get("codigo") || "").trim().toUpperCase();
  if (inicial) { $("codigo").value = inicial; verificar(inicial); }
})();
