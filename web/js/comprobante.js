// Vista imprimible del comprobante. El PDF oficial con código QR lo genera el servidor (OpenPDF y ZXing).
(async function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI;
  const codigo = (new URLSearchParams(window.location.search).get("codigo") || "").trim().toUpperCase();

  if (!codigo) {
    $("buscar").hidden = false;
    $("form-codigo").addEventListener("submit", e => {
      e.preventDefault();
      const c = $("codigo").value.trim().toUpperCase();
      if (!window.ORNATO_CONFIG.CODIGO_BOLETO.test(c)) {
        UI.error("codigo", "Escribe los 12 caracteres del código, por ejemplo " + window.ORNATO_CONFIG.CODIGO_EJEMPLO + ".");
        return;
      }
      window.location.href = "comprobante.html?codigo=" + encodeURIComponent(c);
    });
    return;
  }
  const r = await window.OrnatoApi.boleto(codigo);
  if (r.status === 401) { window.location.href = "login.html"; return; }
  if (r.status === 404) { UI.mensaje("mensaje-form", "No encontramos un boleto con ese código. Revísalo e intenta de nuevo.", "error-general"); return; }
  if (!r.ok) { UI.mensaje("mensaje-form", "No pudimos cargar el comprobante. Intenta de nuevo en unos minutos.", "error-general"); return; }
  const b = r.data;
  $("c-anio").textContent = b.anio;
  $("c-codigo").textContent = b.codigo;
  $("c-nombre").textContent = b.nombre;
  $("c-cui").textContent = b.cuiEnmascarado;
  $("c-nit").textContent = b.nit;
  $("c-lugar").textContent = b.municipio + ", " + b.departamento;
  $("c-rango").textContent = UI.dinero(b.rangoMin) + " a " + UI.dinero(b.rangoMax);
  $("c-arbitrio").textContent = UI.dinero(b.arbitrio);
  $("c-multa").textContent = UI.dinero(b.multa);
  $("c-total").textContent = UI.dinero(b.total);
  $("c-letras").textContent = "Son: " + b.totalLetras;
  $("c-fecha").textContent = UI.fecha(b.fecha);
  $("c-pago").textContent = b.tarjetaUlt4 && b.tarjetaUlt4 !== "----"
    ? (b.tarjetaMarca ? b.tarjetaMarca + " terminada en " + b.tarjetaUlt4 : "Tarjeta terminada en " + b.tarjetaUlt4)
    : "Sin registro de tarjeta";
  const url = new URL("verificar.html?codigo=" + encodeURIComponent(b.codigo), window.location.href).href;
  // El QR lo dibuja el servidor (ZXing), igual que en el PDF oficial.
  $("c-qr").src = window.ORNATO_CONFIG.API_BASE + "/boletos/" + encodeURIComponent(b.codigo) + "/qr.png";
  $("c-url").textContent = url;
  $("c-url").href = url;
  $("anulado").hidden = b.estado !== "ANULADO";
  $("comprobante").hidden = false;
  $("acciones").hidden = false;
  $("btn-imprimir").addEventListener("click", () => window.print());
})();
