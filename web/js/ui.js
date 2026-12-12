// Utilidades de interfaz. Todo contenido dinámico se escribe con textContent (nunca innerHTML),
// para cumplir el control "escape de todo contenido dinámico" del plan.
window.OrnatoUI = {
  error(id, mensaje) {
    const campo = document.getElementById(id);
    const aviso = document.getElementById("err-" + id);
    if (aviso) aviso.textContent = mensaje || "";
    if (campo) {
      campo.classList.toggle("invalido", Boolean(mensaje));
      campo.setAttribute("aria-invalid", mensaje ? "true" : "false");
    }
  },
  mensaje(idContenedor, texto, tipo) {
    const caja = document.getElementById(idContenedor);
    if (!caja) return;
    caja.textContent = texto || "";
    caja.className = "mensaje" + (texto ? " " + tipo : "");
  },
  ocupado(boton, estaOcupado, textoOcupado) {
    if (estaOcupado) { boton.dataset.texto = boton.textContent; boton.textContent = textoOcupado; }
    else if (boton.dataset.texto) { boton.textContent = boton.dataset.texto; }
    boton.disabled = estaOcupado;
  },
  el(etiqueta, texto, clase) {
    const n = document.createElement(etiqueta);
    if (texto !== undefined && texto !== null) n.textContent = texto;
    if (clase) n.className = clase;
    return n;
  },
  dinero(n) {
    return "Q" + Number(n).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  },
  fecha(iso) {
    return new Date(iso).toLocaleDateString("es", { day: "numeric", month: "long", year: "numeric" });
  },
  enlazarSalir() {
    const a = document.getElementById("salir");
    if (!a) return;
    a.addEventListener("click", async e => {
      e.preventDefault();
      await window.OrnatoApi.cerrarSesion();
      window.location.href = "login.html";
    });
  }
};
