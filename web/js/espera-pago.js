// Esta página NO decide si el pago fue aprobado: solo le pregunta al servidor,
// porque la dirección de retorno podría ser falsificada (ver plan, sección "Flujo del pago").
(function () {
  const $ = id => document.getElementById(id);
  const MAX_INTENTOS = 30, CADA_MS = 2000;
  let intentos = 0;

  function mostrar(id) { ["espera", "aprobado", "rechazado", "tardanza"].forEach(x => { $(x).hidden = x !== id; }); }

  async function consultar() {
    intentos++;
    const r = await window.OrnatoApi.estadoPago();
    const d = r.ok && r.data ? r.data : { estado: "PENDIENTE" };
    if (d.estado === "APROBADO") {
      $("codigo").textContent = d.codigo;
      $("ver-comprobante").href = "comprobante.html?codigo=" + encodeURIComponent(d.codigo);
      return mostrar("aprobado");
    }
    if (d.estado === "RECHAZADO") return mostrar("rechazado");
    if (intentos >= MAX_INTENTOS) return mostrar("tardanza");
    setTimeout(consultar, CADA_MS);
  }
  consultar();
})();
