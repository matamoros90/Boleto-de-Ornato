(function () {
  const $ = id => document.getElementById(id);
  const UI = window.OrnatoUI, API = window.OrnatoApi;
  let perfil = null, calculo = null, ingreso = 0, temporizador = null, version = 0;

  const dinero = n => "Q" + Number(n).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  $("anio").textContent = new Date().getFullYear();

  function irAPaso(n) {
    $("seccion-1").hidden = n !== 1;
    $("seccion-2").hidden = n !== 2;
    $("paso-1").toggleAttribute("aria-current", n === 1);
    $("paso-2").toggleAttribute("aria-current", n === 2);
    if (n === 1) $("paso-1").setAttribute("aria-current", "step");
    if (n === 2) $("paso-2").setAttribute("aria-current", "step");
    window.scrollTo(0, 0);
  }

  async function cargarPerfil() {
    const r = await API.perfil();
    if (r.status === 401) { window.location.href = "login.html"; return; }
    if (!r.ok) {
      $("d-nombre").textContent = "No disponible";
      $("btn-continuar").disabled = true;
      UI.mensaje("mensaje-form", "No pudimos cargar tus datos. Inicia sesión de nuevo.", "error-general");
      return;
    }
    perfil = r.data;
    $("d-nombre").textContent = perfil.nombres + " " + perfil.apellidos;
    $("d-cui").textContent = perfil.cuiEnmascarado; // el servidor envía el CUI ya enmascarado
    $("d-nit").textContent = perfil.nit;
    $("d-lugar").textContent = perfil.municipio + ", " + perfil.departamento;
  }

  function errorIngreso() {
    const texto = $("ingreso").value.trim();
    if (texto === "") return "Escribe tu ingreso mensual.";
    const n = Number(texto);
    if (!Number.isFinite(n) || n < 0) return "Escribe un monto válido, por ejemplo 3500.";
    if (n > 10000000) return "El monto es demasiado alto. Revísalo.";
    return "";
  }

  async function calcular() {
    const miVersion = ++version;
    const mensaje = errorIngreso();
    UI.error("ingreso", $("ingreso").value.trim() === "" ? "" : mensaje);
    calculo = null;
    if (mensaje) { $("calculo").hidden = true; return; }
    const r = await API.calcular({ ingresoMensual: Number($("ingreso").value) });
    if (miVersion !== version) return; // llegó una respuesta vieja
    if (!r.ok) { $("calculo").hidden = true; UI.mensaje("mensaje-form", "No pudimos calcular tu arbitrio. Intenta de nuevo.", "error-general"); return; }
    UI.mensaje("mensaje-form", "");
    calculo = r.data;
    ingreso = Number($("ingreso").value);
    $("c-arbitrio").textContent = dinero(calculo.arbitrio);
    $("c-multa").textContent = dinero(calculo.multa);
    $("c-total").textContent = dinero(calculo.total);
    $("c-nota").textContent = calculo.exento ? calculo.motivo
      : calculo.extemporaneo ? "Pagas fuera del plazo (enero y febrero), por eso se suma una multa del 100 %." : "";
    $("calculo").hidden = false;
  }

  $("ingreso").addEventListener("input", () => { clearTimeout(temporizador); temporizador = setTimeout(calcular, 300); });

  $("form-ingreso").addEventListener("submit", async e => {
    e.preventDefault();
    const mensaje = errorIngreso();
    UI.error("ingreso", mensaje);
    if (mensaje) { $("ingreso").focus(); return; }
    clearTimeout(temporizador);
    await calcular();
    if (!calculo) return;
    $("r-nombre").textContent = perfil.nombres + " " + perfil.apellidos;
    $("r-cui").textContent = perfil.cuiEnmascarado;
    $("r-lugar").textContent = perfil.municipio + ", " + perfil.departamento;
    $("r-ingreso").textContent = dinero(ingreso);
    $("r-arbitrio").textContent = dinero(calculo.arbitrio);
    $("r-multa").textContent = dinero(calculo.multa);
    $("r-total").textContent = dinero(calculo.total);
    // Un exento no paga y la ley no le exige boleto: no se ofrece emitirlo.
    $("r-aviso").textContent = calculo.exento
      ? calculo.motivo + " No necesitas pagar el arbitrio de ornato de este año."
      : "Pagarás en el sitio seguro de la pasarela. Nosotros nunca vemos los datos de tu tarjeta.";
    $("btn-pagar").hidden = Boolean(calculo.exento);
    irAPaso(2);
  });

  $("btn-volver").addEventListener("click", () => { UI.mensaje("mensaje-form", ""); irAPaso(1); $("ingreso").focus(); });

  $("btn-pagar").addEventListener("click", async () => {
    UI.mensaje("mensaje-form", "");
    UI.ocupado($("btn-pagar"), true, "Un momento…");
    const r = await API.crearPago({ ingresoMensual: ingreso });
    if (r.ok && r.data && r.data.urlPago) { window.location.href = r.data.urlPago; return; }
    UI.ocupado($("btn-pagar"), false);
    const codigo = r.data && r.data.codigo;
    if (r.status === 409 && codigo === "BOLETO_YA_EMITIDO") UI.mensaje("mensaje-form", "Ya tienes un boleto vigente de este año. Búscalo en Mis boletos.", "error-general");
    else if (r.status === 0) UI.mensaje("mensaje-form", "No hay conexión con el servidor. Intenta de nuevo.", "error-general");
    else UI.mensaje("mensaje-form", "No pudimos iniciar el pago. Intenta de nuevo en unos minutos.", "error-general");
  });

  UI.enlazarSalir();
  cargarPerfil();
})();
