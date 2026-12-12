// Panel administrativo. La seguridad real la impone el servidor (rol ADMIN en cada ruta /api/admin);
// esta pantalla solo reacciona a 401 (sin sesión) y 403 (sin permiso).
(function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI, API = window.OrnatoApi;
  const MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"];
  const PESTANAS = ["boletos", "reporte", "bitacora"];
  let codigoAAnular = null;
  UI.enlazarSalir();

  function revisarAcceso(r) {
    if (r.status === 401) { window.location.href = "login.html"; return true; }
    if (r.status === 403) { $("contenido").hidden = true; $("sin-permiso").hidden = false; return true; }
    return false;
  }
  const falla = () => UI.mensaje("mensaje-form", "No pudimos cargar la información. Intenta de nuevo en unos minutos.", "error-general");

  // ---- Pestañas ----
  function abrirPestana(nombre) {
    PESTANAS.forEach(p => {
      $("tab-" + p).setAttribute("aria-selected", String(p === nombre));
      $("p-" + p).hidden = p !== nombre;
    });
    if (nombre === "reporte") cargarReporte();
    if (nombre === "bitacora") cargarBitacora();
  }
  PESTANAS.forEach(p => $("tab-" + p).addEventListener("click", () => abrirPestana(p)));

  // ---- Boletos ----
  async function cargarBoletos() {
    const r = await API.adminBoletos($("q").value.trim());
    if (revisarAcceso(r)) return;
    if (!r.ok) return falla();
    $("contenido").hidden = false;
    $("filas").textContent = "";
    $("sin-resultados").hidden = r.data.length > 0;
    r.data.forEach(b => {
      const tr = UI.el("tr");
      tr.appendChild(UI.el("td", b.codigo));
      tr.appendChild(UI.el("td", b.anio));
      tr.appendChild(UI.el("td", b.nombre));
      tr.appendChild(UI.el("td", b.cuiEnmascarado));
      tr.appendChild(UI.el("td", UI.dinero(b.total), "num"));
      const te = UI.el("td");
      te.appendChild(UI.el("span", b.estado === "VIGENTE" ? "Vigente" : "Anulado", "etiqueta " + (b.estado === "VIGENTE" ? "vigente" : "anulado")));
      if (b.motivoAnulacion) te.title = b.motivoAnulacion;
      if (b.solicitud) {
        const s = UI.el("span", "Pide anulación", "etiqueta");
        s.title = "Motivo del usuario: " + b.solicitud;
        te.appendChild(document.createTextNode(" "));
        te.appendChild(s);
      }
      tr.appendChild(te);
      const ta = UI.el("td");
      if (b.estado === "VIGENTE") {
        const btn = UI.el("button", "Anular", "boton chico peligro");
        btn.type = "button";
        btn.addEventListener("click", () => abrirDialogo(b));
        ta.appendChild(btn);
      } else ta.textContent = "—";
      tr.appendChild(ta);
      $("filas").appendChild(tr);
    });
  }
  $("form-buscar").addEventListener("submit", e => {
    e.preventDefault();
    UI.mensaje("mensaje-form", "");   // la busqueda si descarta el aviso anterior
    cargarBoletos();
  });

  // ---- Anulación ----
  function abrirDialogo(b) {
    codigoAAnular = b.codigo;
    $("dlg-texto").textContent = "Vas a anular el boleto " + b.codigo + " de " + b.nombre + ". Esta acción queda registrada en la bitácora."
      + (b.solicitud ? " El usuario pidió la anulación; su motivo ya está escrito abajo." : "");
    $("motivo").value = b.solicitud || "";
    UI.error("motivo", "");
    $("dlg").showModal();
    $("motivo").focus();
  }
  $("dlg-cancelar").addEventListener("click", () => $("dlg").close());
  $("form-anular").addEventListener("submit", async e => {
    e.preventDefault();
    const motivo = $("motivo").value.trim();
    if (motivo.length < 10) { UI.error("motivo", "Escribe al menos 10 caracteres."); $("motivo").focus(); return; }
    UI.error("motivo", "");
    UI.ocupado($("dlg-ok"), true, "Anulando…");
    const r = await API.anular(codigoAAnular, motivo);
    UI.ocupado($("dlg-ok"), false);
    if (revisarAcceso(r)) return;
    if (r.ok || (r.status === 409 && r.data && r.data.codigo === "YA_ANULADO")) { $("dlg").close(); UI.mensaje("mensaje-form", "Boleto " + codigoAAnular + " anulado.", "exito"); cargarBoletos(); return; }
    if (r.status === 400 && r.data && r.data.errores && r.data.errores.motivo) { UI.error("motivo", r.data.errores.motivo); return; }
    UI.error("motivo", "No pudimos anular el boleto. Intenta de nuevo.");
  });

  // ---- Reporte de recaudación ----
  const anioActual = new Date().getFullYear();
  [anioActual, anioActual - 1].forEach(a => { const o = document.createElement("option"); o.value = String(a); o.textContent = a; $("anio-rep").appendChild(o); });
  $("anio-rep").addEventListener("change", cargarReporte);
  async function cargarReporte() {
    const r = await API.recaudacion($("anio-rep").value);
    if (revisarAcceso(r)) return;
    if (!r.ok) return falla();
    const d = r.data;
    $("rep-emitidos").textContent = d.boletosEmitidos;
    $("rep-anulados").textContent = d.anulados;
    $("rep-total").textContent = UI.dinero(d.totalRecaudado);
    const maximo = Math.max(1, ...d.porMes.map(m => m.total));
    $("filas-rep").textContent = "";
    d.porMes.forEach(m => {
      const tr = UI.el("tr");
      tr.appendChild(UI.el("td", MESES[m.mes - 1]));
      tr.appendChild(UI.el("td", m.boletos, "num"));
      tr.appendChild(UI.el("td", UI.dinero(m.total), "num"));
      const tb = UI.el("td");
      const barra = UI.el("div", null, "barra-mes");
      barra.style.width = (m.total / maximo * 100) + "%";
      tb.appendChild(barra);
      tr.appendChild(tb);
      $("filas-rep").appendChild(tr);
    });
  }

  // ---- Bitácora (solo lectura) ----
  async function cargarBitacora() {
    const r = await API.bitacora();
    if (revisarAcceso(r)) return;
    if (!r.ok) return falla();
    $("filas-bit").textContent = "";
    r.data.forEach(b => {
      const tr = UI.el("tr");
      tr.appendChild(UI.el("td", new Date(b.fecha).toLocaleString("es")));
      tr.appendChild(UI.el("td", b.usuario));
      tr.appendChild(UI.el("td", b.accion));
      tr.appendChild(UI.el("td", b.detalle));
      $("filas-bit").appendChild(tr);
    });
  }

  cargarBoletos();
})();
