// Lógica de la página de registro.
(function () {
  const $ = id => document.getElementById(id);
  const V = window.OrnatoVal, UI = window.OrnatoUI, API = window.OrnatoApi, CAT = window.OrnatoCat;
  const form = $("form-registro");
  const boton = $("btn-crear");
  const CAMPOS = ["correo", "password", "password2", "nombres", "apellidos", "nacimiento",
                  "cui", "nit", "telefono", "departamento", "municipio"];
  let versionMunicipios = 0; // evita mezclar respuestas si el usuario cambia de departamento rápido

  // ---------- Departamentos ----------
  CAT.DEPARTAMENTOS.forEach(d => {
    const op = document.createElement("option");
    op.value = String(d.id);
    op.textContent = d.nombre;
    $("departamento").appendChild(op);
  });

  async function cargarMunicipios(deptoId, municipioASeleccionar) {
    const sel = $("municipio");
    const miVersion = ++versionMunicipios;
    sel.innerHTML = "";
    const base = document.createElement("option");
    base.value = "";
    sel.appendChild(base);
    if (!deptoId) { base.textContent = "Primero elige un departamento"; sel.disabled = true; vistaPrevia(); return; }
    base.textContent = "Cargando…";
    sel.disabled = true;
    const r = await API.municipios(deptoId);
    if (miVersion !== versionMunicipios) return;
    if (!r.ok) {
      base.textContent = "No se pudo cargar la lista";
      UI.error("municipio", "No se pudieron cargar los municipios. Cambia de departamento para reintentar.");
      return;
    }
    base.textContent = "Selecciona un municipio";
    r.data.forEach(m => {
      const op = document.createElement("option");
      op.value = String(m.id);
      op.textContent = m.nombre;
      sel.appendChild(op);
    });
    sel.disabled = false;
    UI.error("municipio", "");
    if (municipioASeleccionar) sel.value = String(municipioASeleccionar);
    vistaPrevia();
  }

  // ---------- Reglas por campo ----------
  function cuiIndicado() {
    const r = V.validarCUI($("cui").value);
    return r.valido ? r : null;
  }
  const reglas = {
    correo: () => V.correo($("correo").value.trim()),
    password: () => V.password($("password").value),
    password2: () => V.password2($("password2").value, $("password").value),
    nombres: () => V.nombre($("nombres").value, "nombres"),
    apellidos: () => V.nombre($("apellidos").value, "apellidos"),
    nacimiento: () => V.nacimiento($("nacimiento").value),
    cui: () => V.cui($("cui").value),
    nit: () => V.nit($("nit").value.trim()),
    telefono: () => V.telefono($("telefono").value),
    departamento: () => {
      const m = V.seleccion($("departamento").value, "departamento");
      const c = cuiIndicado();
      if (!m && c && Number($("departamento").value) !== c.depto)
        return "No coincide con el departamento de tu CUI (" + CAT.nombreDepartamento(c.depto) + ").";
      return m;
    },
    municipio: () => {
      const m = V.seleccion($("municipio").value, "municipio");
      const c = cuiIndicado();
      if (!m && c && Number($("departamento").value) === c.depto && Number($("municipio").value) !== c.muni)
        return "No coincide con el municipio de tu CUI.";
      return m;
    }
  };

  function validarCampo(id) {
    const mensaje = reglas[id]();
    UI.error(id, mensaje);
    return mensaje;
  }

  // ---------- Vista previa del boleto ----------
  function poner(id, texto, vacio) {
    const el = $(id);
    el.textContent = texto || vacio;
    el.classList.toggle("vacio", !texto);
  }
  function vistaPrevia() {
    const nombre = ($("nombres").value + " " + $("apellidos").value).trim();
    poner("pv-nombre", nombre, "Tu nombre completo");
    const cui = $("cui").value;
    poner("pv-cui", cui.length === 13 ? "•••••••••" + cui.slice(-4) : "", "•••••••••••••");
    poner("pv-nit", $("nit").value.trim().toUpperCase() || "CF", "CF");
    const munSel = $("municipio");
    const muni = munSel.value ? munSel.options[munSel.selectedIndex].textContent : "";
    const depto = CAT.nombreDepartamento($("departamento").value);
    poner("pv-lugar", [muni, depto].filter(Boolean).join(", "), "Municipio y departamento");
  }
  $("pv-anio").textContent = new Date().getFullYear();

  // ---------- Eventos ----------
  CAMPOS.forEach(id => {
    $(id).addEventListener("blur", () => { if ($(id).value || $(id).classList.contains("invalido")) validarCampo(id); });
    $(id).addEventListener("input", vistaPrevia);
  });

  $("cui").addEventListener("input", () => {
    $("cui").value = $("cui").value.replace(/\D/g, "").slice(0, 13);
    const c = cuiIndicado();
    if (c) { // CUI completo y válido: preselecciona su departamento y municipio
      UI.error("cui", "");
      $("departamento").value = String(c.depto);
      cargarMunicipios(c.depto, c.muni);
    }
    vistaPrevia();
  });
  $("telefono").addEventListener("input", () => { $("telefono").value = $("telefono").value.replace(/\D/g, "").slice(0, 8); });
  $("departamento").addEventListener("change", () => { UI.error("departamento", ""); cargarMunicipios($("departamento").value); });
  $("municipio").addEventListener("change", () => { if ($("municipio").value) UI.error("municipio", ""); });

  form.addEventListener("submit", async e => {
    e.preventDefault();
    UI.mensaje("mensaje-form", "");
    const invalidos = CAMPOS.filter(id => validarCampo(id));
    if (invalidos.length) { $(invalidos[0]).focus(); return; }

    const datos = {
      correo: $("correo").value.trim().toLowerCase(),
      password: $("password").value,
      nombres: $("nombres").value.trim(),
      apellidos: $("apellidos").value.trim(),
      fechaNacimiento: $("nacimiento").value,
      cui: $("cui").value,
      nit: $("nit").value.trim().toUpperCase().replace("-", "") || "CF",
      departamentoId: Number($("departamento").value),
      municipioId: Number($("municipio").value),
      telefono: $("telefono").value
    };

    UI.ocupado(boton, true, "Creando cuenta…");
    const r = await API.registrar(datos);
    UI.ocupado(boton, false);

    if (r.ok) {
      form.hidden = true;
      $("exito").hidden = false;
      $("exito").focus();
      return;
    }
    const codigo = r.data && r.data.codigo;
    if (r.status === 409 && codigo === "CORREO_EXISTE") { UI.error("correo", "Ya existe una cuenta con este correo."); $("correo").focus(); }
    else if (r.status === 409 && codigo === "CUI_EXISTE") { UI.error("cui", "Ya existe una cuenta con este CUI."); $("cui").focus(); }
    else if (r.status === 400 && r.data && r.data.errores) {
      Object.keys(r.data.errores).forEach(c => UI.error(c, r.data.errores[c]));
    } else if (r.status === 0) {
      UI.mensaje("mensaje-form", "No hay conexión con el servidor. Revisa tu internet e intenta de nuevo.", "error-general");
    } else {
      UI.mensaje("mensaje-form", "No pudimos crear tu cuenta. Intenta de nuevo en unos minutos.", "error-general");
    }
  });

  vistaPrevia();
})();
