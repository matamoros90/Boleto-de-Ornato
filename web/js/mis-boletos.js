(function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI, API = window.OrnatoApi, V = window.OrnatoVal;
  const CAMPOS_PERFIL = ["direccion", "telefono", "nit"];
  let codigoActual = null;
  UI.enlazarSalir();

  // ---------- Mis datos (izquierda) ----------
  function pintarPerfil(p) {
    $("p-nombre").textContent = p.nombres + " " + p.apellidos;
    $("p-cui").textContent = p.cuiEnmascarado || "";
    // La fecha viene como AAAA-MM-DD; sin la hora, el navegador la correria un dia atras.
    $("p-nacimiento").textContent = p.fechaNacimiento ? UI.fecha(p.fechaNacimiento + "T00:00:00") : "";
    $("p-lugar").textContent = [p.municipio, p.departamento].filter(Boolean).join(", ");
    $("direccion").value = p.direccion || "";
    $("telefono").value = p.telefono || "";
    $("nit").value = p.nit && p.nit !== "CF" ? p.nit : "";
  }

  async function cargarPerfil() {
    const r = await API.perfil();
    if (r.status === 401) { window.location.href = "login.html"; return; }
    if (r.status === 409) { // cuenta sin contribuyente, por ejemplo la del administrador
      $("p-nombre").textContent = "Esta cuenta no tiene datos de contribuyente.";
      $("form-perfil").hidden = true;
      return;
    }
    if (!r.ok) {
      $("p-nombre").textContent = "No pudimos cargar tus datos.";
      $("form-perfil").hidden = true;
      return;
    }
    pintarPerfil(r.data);
  }

  $("telefono").addEventListener("input", () => { $("telefono").value = $("telefono").value.replace(/\D/g, "").slice(0, 8); });
  CAMPOS_PERFIL.forEach(c => $(c).addEventListener("input", () => UI.mensaje("mensaje-perfil", "")));

  $("form-perfil").addEventListener("submit", async e => {
    e.preventDefault();
    UI.mensaje("mensaje-perfil", "");
    const datos = { direccion: $("direccion").value.replace(/\s+/g, " ").trim(), telefono: $("telefono").value.trim(), nit: $("nit").value.trim() };
    const errores = { direccion: V.direccion(datos.direccion), telefono: V.telefono(datos.telefono), nit: V.nit(datos.nit) };
    const primero = CAMPOS_PERFIL.find(c => errores[c]);
    CAMPOS_PERFIL.forEach(c => UI.error(c, errores[c]));
    if (primero) { $(primero).focus(); return; }

    UI.ocupado($("btn-guardar-perfil"), true, "Guardando…");
    const r = await API.actualizarPerfil(datos);
    UI.ocupado($("btn-guardar-perfil"), false);

    if (r.status === 401) { window.location.href = "login.html"; return; }
    if (r.ok) {
      pintarPerfil(r.data); // lo que muestra es lo que quedo guardado, ya normalizado
      UI.mensaje("mensaje-perfil", "Guardamos tus datos.", "exito");
      return;
    }
    if (r.status === 400 && r.data && r.data.errores) {
      CAMPOS_PERFIL.forEach(c => UI.error(c, r.data.errores[c] || ""));
      const campo = CAMPOS_PERFIL.find(c => r.data.errores[c]);
      if (campo) { $(campo).focus(); return; }
    }
    UI.mensaje("mensaje-perfil", r.status === 0
      ? "No hay conexión con el servidor. Intenta de nuevo."
      : "No pudimos guardar tus datos. Intenta de nuevo en unos minutos.", "error-general");
  });

  async function cargar() {
    const r = await API.misBoletos();
    if (r.status === 401) { window.location.href = "login.html"; return; }
    if (!r.ok) { UI.mensaje("mensaje-form", "No pudimos cargar tus boletos. Intenta de nuevo en unos minutos.", "error-general"); return; }
    $("filas").textContent = "";
    $("vacio").hidden = r.data.length > 0;
    $("tabla-wrap").hidden = r.data.length === 0;
    r.data.forEach(b => {
      const tr = UI.el("tr");
      tr.appendChild(UI.el("td", b.anio));
      tr.appendChild(UI.el("td", b.codigo));
      tr.appendChild(UI.el("td", UI.dinero(b.total), "num"));
      const te = UI.el("td");
      te.appendChild(UI.el("span", b.estado === "VIGENTE" ? "Vigente" : "Anulado", "etiqueta " + (b.estado === "VIGENTE" ? "vigente" : "anulado")));
      tr.appendChild(te);
      const tdv = UI.el("td");
      const a = UI.el("a", "Ver comprobante");
      a.href = "comprobante.html?codigo=" + encodeURIComponent(b.codigo);
      tdv.appendChild(a);
      tr.appendChild(tdv);
      const ta = UI.el("td");
      if (b.estado === "ANULADO") ta.textContent = "—";
      else if (b.solicitud) ta.appendChild(UI.el("span", "Solicitud enviada", "etiqueta"));
      else {
        const btn = UI.el("button", "Solicitar anulación", "boton chico peligro");
        btn.type = "button";
        btn.addEventListener("click", () => abrir(b));
        ta.appendChild(btn);
      }
      tr.appendChild(ta);
      $("filas").appendChild(tr);
    });
  }

  function abrir(b) {
    codigoActual = b.codigo;
    $("dlg-texto").textContent = "Vas a pedir que se anule el boleto " + b.codigo + ". Un administrador revisará tu solicitud; mientras tanto el boleto sigue vigente.";
    $("motivo").value = "";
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
    UI.ocupado($("dlg-ok"), true, "Enviando…");
    const r = await API.solicitarAnulacion(codigoActual, motivo);
    UI.ocupado($("dlg-ok"), false);
    if (r.status === 401) { window.location.href = "login.html"; return; }
    if (r.ok || (r.status === 409 && r.data && r.data.codigo === "SOLICITUD_EXISTENTE")) {
      $("dlg").close();
      UI.mensaje("mensaje-form", "Enviamos tu solicitud de anulación del boleto " + codigoActual + ". Un administrador la revisará.", "exito");
      cargar();
      return;
    }
    if (r.status === 400 && r.data && r.data.errores && r.data.errores.motivo) { UI.error("motivo", r.data.errores.motivo); return; }
    UI.error("motivo", "No pudimos enviar la solicitud. Intenta de nuevo.");
  });

  cargarPerfil();
  cargar();
})();
