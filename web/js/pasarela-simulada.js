// SOLO DESARROLLO. Imita la pantalla de la pasarela. Nada de lo que se escribe aquí se guarda ni se envía:
// el número solo se compara en memoria para decidir si "aprueba" o "rechaza".
(async function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI, API = window.OrnatoApi;
  const pedido = API._pasarela ? await API._pasarela.pedido() : null;

  if (!pedido) {
    UI.mensaje("mensaje-form", "No hay ningún pago pendiente. Empieza desde el formulario del boleto.", "error-general");
    $("form-tarjeta").hidden = true; $("monto").hidden = true;
    return;
  }
  $("total").textContent = UI.dinero(pedido.total);

  $("numero").addEventListener("input", () => {
    const d = $("numero").value.replace(/\D/g, "").slice(0, 16);
    $("numero").value = d.replace(/(.{4})/g, "$1 ").trim();
  });
  $("vence").addEventListener("input", () => {
    let d = $("vence").value.replace(/\D/g, "").slice(0, 4);
    if (d.length > 2) d = d.slice(0, 2) + "/" + d.slice(2);
    $("vence").value = d;
  });
  $("cvv").addEventListener("input", () => { $("cvv").value = $("cvv").value.replace(/\D/g, "").slice(0, 4); });

  function venceOk(v) {
    const m = /^(0[1-9]|1[0-2])\/(\d{2})$/.exec(v);
    if (!m) return false;
    const fin = new Date(2000 + Number(m[2]), Number(m[1]), 0, 23, 59, 59);
    return fin >= new Date();
  }

  $("form-tarjeta").addEventListener("submit", async e => {
    e.preventDefault();
    UI.mensaje("mensaje-form", "");
    const errores = {
      numero: $("numero").value.replace(/\D/g, "").length === 16 ? "" : "Escribe los 16 dígitos de la tarjeta.",
      vence: venceOk($("vence").value) ? "" : "Escribe una fecha futura con el formato MM/AA.",
      cvv: /^\d{3,4}$/.test($("cvv").value) ? "" : "Escribe 3 o 4 dígitos.",
      titular: $("titular").value.trim() ? "" : "Escribe el nombre que aparece en la tarjeta."
    };
    Object.keys(errores).forEach(k => UI.error(k, errores[k]));
    const primero = Object.keys(errores).find(k => errores[k]);
    if (primero) { $(primero).focus(); return; }

    UI.ocupado($("btn-pagar"), true, "Procesando…");
    const r = await API._pasarela.pagar($("numero").value);
    ["numero", "vence", "cvv", "titular"].forEach(id => { $(id).value = ""; }); // no se conserva nada
    if (r.resultado === "INVALIDA") {
      UI.ocupado($("btn-pagar"), false);
      UI.mensaje("mensaje-form", "Esta tarjeta no es de prueba. Usa 4242 4242 4242 4242 (aprueba) o 4000 0000 0000 0002 (rechaza).", "error-general");
      return;
    }
    window.location.href = "espera-pago.html";
  });
})();
