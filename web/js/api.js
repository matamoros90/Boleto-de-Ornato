// Capa de acceso a la API. Si cambia el contrato con el integrante C, solo se toca este archivo.
// Todas las funciones devuelven { ok, status, data }.
(function () {
  const cfg = window.ORNATO_CONFIG;
  const espera = ms => new Promise(r => setTimeout(r, ms));
  const ok = (data, status) => ({ ok: true, status: status || 200, data });
  const fallo = (status, data) => ({ ok: false, status, data: data || null });

  // El servidor deja el token CSRF en una cookie legible (ornato_csrf) y
  // exige el mismo valor en la cabecera X-CSRF-Token al escribir.
  function tokenCsrf() {
    const m = /(?:^|;\s*)ornato_csrf=([^;]+)/.exec(document.cookie || "");
    return m ? decodeURIComponent(m[1]) : "";
  }

  async function peticion(ruta, opciones) {
    const op = opciones || {};
    const cabeceras = { "Content-Type": "application/json" };
    if (op.method && op.method !== "GET") cabeceras["X-CSRF-Token"] = tokenCsrf();
    try {
      const control = new AbortController();
      const corte = setTimeout(() => control.abort(), 20000); // no dejar el botón colgado
      const res = await fetch(cfg.API_BASE + ruta, Object.assign({
        credentials: "same-origin", // la sesión viaja en cookie HttpOnly
        signal: control.signal,
        headers: cabeceras
      }, op));
      clearTimeout(corte);
      let data = null;
      try { data = await res.json(); } catch (e) { /* respuesta sin cuerpo */ }
      return { ok: res.ok, status: res.status, data };
    } catch (e) {
      return { ok: false, status: 0, data: null }; // sin conexión con el servidor
    }
  }
  const enviar = (ruta, cuerpo) => peticion(ruta, { method: "POST", body: JSON.stringify(cuerpo || {}) });
  const cod = encodeURIComponent;

  // =====================================================================
  //  SIMULACIÓN (solo desarrollo). Imita al servidor para poder probar todo
  //  sin backend. Los datos viven en localStorage/sessionStorage del navegador.
  //  La regla real vive en PostgreSQL (fn_calcular_arbitrio, fn_calcular_multa...).
  // =====================================================================
  const MOCK = {};
  const ANIO = new Date().getFullYear();

  const ses = {
    leer(k) { try { const t = sessionStorage.getItem(k); return t === null ? null : JSON.parse(t); } catch (e) { return null; } },
    poner(k, v) { try { if (v === null) sessionStorage.removeItem(k); else sessionStorage.setItem(k, JSON.stringify(v)); } catch (e) { /* sin almacenamiento */ } }
  };
  function hash(s) { let h = 5381; for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0; return String(h); }

  const MUNICIPIOS_DEMO = {
    1: ["Guatemala", "Santa Catarina Pinula", "San José Pinula", "Mixco", "Villa Nueva"],
    13: ["Huehuetenango", "Chiantla", "Malacatancito", "Cuilco", "Nentón", "San Pedro Necta",
         "Jacaltenango", "Soloma", "Ixtahuacán", "Santa Bárbara", "La Libertad", "La Democracia",
         "San Miguel Acatán", "San Rafael La Independencia", "Todos Santos Cuchumatán",
         "San Juan Atitán", "Santa Eulalia", "San Mateo Ixtatán", "Colotenango",
         "San Sebastián Huehuetenango", "Tectitán", "Concepción Huista", "San Juan Ixcoy",
         "San Antonio Huista", "San Sebastián Coatán", "Santa Cruz Barillas", "Aguacatán",
         "San Rafael Petzal", "San Gaspar Ixchil", "Santiago Chimaltenango", "Santa Ana Huista",
         "Unión Cantinil"]
  };
  const nombreMunicipio = (d, m) => (MUNICIPIOS_DEMO[d] || [])[m - 1] || "Municipio " + m;
  const nombreDepto = id => { const x = (window.OrnatoCat ? window.OrnatoCat.nombreDepartamento(id) : ""); return x || "Departamento " + id; };

  const TARIFAS = [[300, 500, 4], [500, 1000, 10], [1000, 3000, 15], [3000, 6000, 50],
                   [6000, 9000, 75], [9000, 12000, 100], [12000, Infinity, 150]];
  const PERFIL_DEMO = { nombres: "Ana María", apellidos: "Pérez López", cui: "1234567891301", nit: "CF",
    fechaNacimiento: "1995-05-20", municipio: "Huehuetenango", departamento: "Huehuetenango",
    direccion: "CIUDAD", telefono: null };

  function edadDe(iso) {
    const [a, m, d] = iso.split("-").map(Number);
    const hoy = new Date();
    let e = hoy.getFullYear() - a;
    if (hoy.getMonth() + 1 < m || (hoy.getMonth() + 1 === m && hoy.getDate() < d)) e--;
    return e;
  }
  function calculo(ingreso, fechaNac) {
    if (!(ingreso >= 0)) return null;
    const edad = edadDe(fechaNac);
    if (edad < 18) return { exento: true, motivo: "El arbitrio de ornato corresponde a personas de 18 años o más.", arbitrio: 0, multa: 0, total: 0 };
    if (edad > 65) return { exento: true, motivo: "Las personas mayores de 65 años están exentas.", arbitrio: 0, multa: 0, total: 0 };
    if (ingreso <= 300) return { exento: true, motivo: "Con ingresos de Q300.00 o menos no se paga arbitrio.", arbitrio: 0, multa: 0, total: 0 };
    const t = TARIFAS.find(x => ingreso > x[0] && ingreso <= x[1]);
    const limite = new Date(ANIO, 2, 0, 23, 59, 59); // último día de febrero
    const extemporaneo = new Date() > limite;
    return { exento: false, extemporaneo, arbitrio: t[2], multa: extemporaneo ? t[2] : 0, total: t[2] * (extemporaneo ? 2 : 1) };
  }

  const U = ["", "UNO", "DOS", "TRES", "CUATRO", "CINCO", "SEIS", "SIETE", "OCHO", "NUEVE", "DIEZ", "ONCE", "DOCE", "TRECE",
    "CATORCE", "QUINCE", "DIECISÉIS", "DIECISIETE", "DIECIOCHO", "DIECINUEVE", "VEINTE", "VEINTIUNO", "VEINTIDÓS", "VEINTITRÉS",
    "VEINTICUATRO", "VEINTICINCO", "VEINTISÉIS", "VEINTISIETE", "VEINTIOCHO", "VEINTINUEVE"];
  const D = ["", "", "", "TREINTA", "CUARENTA", "CINCUENTA", "SESENTA", "SETENTA", "OCHENTA", "NOVENTA"];
  const C = ["", "CIENTO", "DOSCIENTOS", "TRESCIENTOS", "CUATROCIENTOS", "QUINIENTOS", "SEISCIENTOS", "SETECIENTOS", "OCHOCIENTOS", "NOVECIENTOS"];
  function totalEnLetras(n) { // el real es fn_numero_a_letras (PostgreSQL); esta versión cubre 0 a 999
    if (n === 1) return "UN QUETZAL EXACTO";
    let t = "";
    if (n === 0) t = "CERO"; else if (n === 100) t = "CIEN";
    else {
      const c = Math.floor(n / 100), r = n % 100;
      if (c) t = C[c];
      if (r) { if (t) t += " "; if (r < 30) t += U[r]; else { t += D[Math.floor(r / 10)]; if (r % 10) t += " Y " + U[r % 10]; } }
    }
    return t + " QUETZALES EXACTOS";
  }
  const enmascararNombre = n => n.split(" ").map(w => w.charAt(0) + "***").join(" ");

  // ---- Base de datos simulada ----
  const KEY = "ornato_mock_db";
  function semilla() {
    const f = (a, m, d) => new Date(a, m - 1, d, 10, 0, 0).toISOString();
    const mk = (codigo, anio, nombre, u4, ingreso, arb, mul, fecha, estado, prop, mun, motivo) => ({
      codigo, anio, nombre, cuiUlt4: u4, clave: hash("seed" + codigo), nit: "CF", municipio: mun, departamento: "Huehuetenango",
      ingreso, arbitrio: arb, multa: mul, total: arb + mul, estado, fecha, tarjetaUlt4: "4242", propietario: prop, motivoAnulacion: motivo || ""
    });
    const db = {
      boletos: [
        mk("OR-DEMO2025", 2025, "Ana María Pérez López", "1301", 4000, 50, 0, f(2025, 1, 18), "VIGENTE", "demo", "Huehuetenango"),
        mk("OR-K7M2Q9XA", 2025, "Luis Fernando Gómez Ramos", "4421", 8000, 75, 0, f(2025, 2, 10), "VIGENTE", "otros", "Chiantla"),
        mk("OR-P4T8W3ZC", 2025, "María José Castillo Díaz", "0987", 2000, 15, 15, f(2025, 3, 22), "VIGENTE", "otros", "Malacatancito"),
        mk("OR-H2N6R5YD", ANIO, "Carlos Enrique Mérida López", "7765", 11000, 100, 0, f(ANIO, 1, 14), "VIGENTE", "otros", "Huehuetenango"),
        mk("OR-B9F3J7LE", ANIO, "Sofía Alejandra Tzoc Pérez", "3320", 600, 10, 0, f(ANIO, 2, 2), "VIGENTE", "otros", "Chiantla"),
        mk("OR-V5C8D2GM", ANIO, "Julio César Ixcoy Matías", "5518", 1500, 15, 0, f(ANIO, 2, 27), "ANULADO", "otros", "Aguacatán", "Datos del contribuyente incorrectos."),
        mk("OR-S3X7Y4QN", ANIO, "Rosa Elena Mendoza Gaspar", "9902", 3500, 50, 50, f(ANIO, 3, 16), "VIGENTE", "otros", "Huehuetenango")
      ],
      bitacora: [
        { fecha: f(ANIO, 1, 14), usuario: "carlos@demo.com", accion: "EMISION", detalle: "Boleto 7F3A9C2E8B14" },
        { fecha: f(ANIO, 2, 27), usuario: "julio@demo.com", accion: "EMISION", detalle: "Boleto C2D8E1A47B35" },
        { fecha: f(ANIO, 3, 1), usuario: "admin@demo.com", accion: "ANULACION", detalle: "Boleto C2D8E1A47B35" }
      ]
    };
    guardar(db);
    return db;
  }
  function bd() { try { const t = localStorage.getItem(KEY); if (t) return JSON.parse(t); } catch (e) { /* ignorar */ } return semilla(); }
  function guardar(db) { try { localStorage.setItem(KEY, JSON.stringify(db)); } catch (e) { /* ignorar */ } }
  function nuevoCodigo(db) { // igual que PostgreSQL: 12 hexadecimales en mayuscula
    const hex = "0123456789ABCDEF";
    let c;
    do { c = ""; for (let i = 0; i < 12; i++) c += hex[Math.floor(Math.random() * 16)]; }
    while (db.boletos.some(b => b.codigo === c));
    return c;
  }
  function crearBoleto(db, pedido, ult4) {
    const p = pedido.p, c = pedido.c;
    const b = { codigo: nuevoCodigo(db), anio: ANIO, nombre: p.nombres + " " + p.apellidos, cuiUlt4: p.cui.slice(-4), clave: hash(p.cui),
      nit: p.nit || "CF", municipio: p.municipio, departamento: p.departamento, ingreso: pedido.ingreso, arbitrio: c.arbitrio, multa: c.multa,
      total: c.total, estado: "VIGENTE", fecha: new Date().toISOString(), tarjetaUlt4: ult4 || "", propietario: p.propietario, motivoAnulacion: "" };
    db.boletos.push(b);
    db.bitacora.push({ fecha: b.fecha, usuario: p.correo || "ana@demo.com", accion: "EMISION", detalle: "Boleto " + b.codigo });
    guardar(db);
    return b;
  }
  const requerirAdmin = () => { const r = ses.leer("ornato_rol"); return !r ? fallo(401) : r !== "ADMIN" ? fallo(403) : null; };

  MOCK.municipios = async id => {
    await espera(250);
    const lista = MUNICIPIOS_DEMO[id] || Array.from({ length: 5 }, (_, i) => "Municipio " + (i + 1) + " (demo)");
    return ok(lista.map((n, i) => ({ id: i + 1, nombre: n })));
  };
  MOCK.registrar = async d => {
    await espera(600);
    if (d.correo === "existe@demo.com") return fallo(409, { codigo: "CORREO_EXISTE" });
    if (d.cui === "0000000000000") return fallo(409, { codigo: "CUI_EXISTE" });
    return ok({ ok: true }, 201);
  };
  MOCK.login = async d => {
    await espera(500);
    if (d.correo === "admin@demo.com" && d.password === "admin1234") { ses.poner("ornato_rol", "ADMIN"); return ok({ ok: true, rol: "ADMIN" }); }
    if (d.password === "demo1234") { ses.poner("ornato_rol", "USUARIO"); return ok({ ok: true, rol: "USUARIO" }); }
    return fallo(401, { codigo: "CREDENCIALES_INVALIDAS" });
  };
  MOCK.cerrarSesion = async () => { ses.poner("ornato_rol", null); ses.poner("ornato_pedido", null); ses.poner("ornato_resultado", null); return ok({ ok: true }); };
  MOCK.perfil = async () => {
    await espera(300);
    if (!ses.leer("ornato_rol")) return fallo(401);
    const p = PERFIL_DEMO;
    return ok({ nombres: p.nombres, apellidos: p.apellidos, cuiEnmascarado: "•••••••••" + p.cui.slice(-4), nit: p.nit,
      fechaNacimiento: p.fechaNacimiento, direccion: p.direccion, telefono: p.telefono,
      departamento: p.departamento, municipio: p.municipio, rol: "USUARIO" });
  };
  MOCK.actualizarPerfil = async d => {
    await espera(300);
    if (!ses.leer("ornato_rol")) return fallo(401);
    const errores = {};
    const dir = String(d.direccion || "").trim();
    const tel = String(d.telefono || "").replace(/\D/g, "");
    const nit = String(d.nit || "").trim().toUpperCase() || "CF";
    if (dir.length < 5) errores.direccion = "Escribe tu dirección completa (al menos 5 caracteres).";
    if (tel && tel.length !== 8) errores.telefono = "Escribe 8 dígitos, sin guion.";
    if (nit !== "CF" && !/^\d{1,12}-?[0-9K]$/.test(nit)) errores.nit = "Escribe solo tu NIT, por ejemplo 1234567-8, o déjalo vacío.";
    if (Object.keys(errores).length) return fallo(400, { errores });
    Object.assign(PERFIL_DEMO, { direccion: dir.toUpperCase(), telefono: tel || null, nit });
    return MOCK.perfil();
  };
  MOCK.calcular = async d => {
    await espera(200);
    const c = calculo(Number(d.ingresoMensual), d.fechaNacimiento || PERFIL_DEMO.fechaNacimiento);
    return c ? ok(c) : fallo(400, { errores: { ingresoMensual: "Ingreso no válido." } });
  };
  MOCK.crearPago = async d => {
    await espera(400);
    if (!ses.leer("ornato_rol")) return fallo(401);
    const p = Object.assign({ propietario: "demo" }, PERFIL_DEMO);
    const ingreso = Number(d.ingresoMensual);
    const c = calculo(ingreso, p.fechaNacimiento);
    if (!c) return fallo(400, { errores: { ingresoMensual: "Ingreso no válido." } });
    const db = bd();
    if (db.boletos.some(b => b.clave === hash(p.cui) && b.anio === ANIO && b.estado === "VIGENTE")) return fallo(409, { codigo: "BOLETO_YA_EMITIDO" });
    const pedido = { p, ingreso, c };
    if (c.exento) return fallo(409, { codigo: "CONTRIBUYENTE_EXENTO" });
    ses.poner("ornato_pedido", pedido);
    ses.poner("ornato_resultado", null);
    return ok({ urlPago: "pasarela-simulada.html" }, 201);
  };
  let sondeos = 0;
  MOCK.estadoPago = async () => {
    await espera(300);
    sondeos++;
    const r = ses.leer("ornato_resultado");
    return ok(!r || sondeos < 3 ? { estado: "PENDIENTE" } : r);
  };
  // Pasarela simulada: en producción esta parte es el sitio de Recurrente y esta pantalla no existe.
  MOCK.pedido = async () => { const p = ses.leer("ornato_pedido"); return p ? { total: p.c.total } : null; };
  MOCK.pagar = async numero => {
    await espera(800);
    const n = String(numero).replace(/\D/g, "");
    const pedido = ses.leer("ornato_pedido");
    if (!pedido) return { resultado: "SIN_PEDIDO" };
    if (n === "4242424242424242") {
      const b = crearBoleto(bd(), pedido, n.slice(-4));
      ses.poner("ornato_resultado", { estado: "APROBADO", codigo: b.codigo });
      return { resultado: "APROBADO" };
    }
    if (n === "4000000000000002") { ses.poner("ornato_resultado", { estado: "RECHAZADO" }); return { resultado: "RECHAZADO" }; }
    return { resultado: "INVALIDA" };
  };
  MOCK.misBoletos = async () => {
    await espera(300);
    if (!ses.leer("ornato_rol")) return fallo(401);
    const l = bd().boletos.filter(b => b.propietario === "demo").sort((a, b) => b.fecha.localeCompare(a.fecha));
    return ok(l.map(b => ({ codigo: b.codigo, anio: b.anio, total: b.total, estado: b.estado, fecha: b.fecha, solicitud: Boolean(b.solicitud) })));
  };
  MOCK.solicitarAnulacion = async (codigo, motivo) => {
    await espera(300);
    if (!ses.leer("ornato_rol")) return fallo(401);
    if (!motivo || motivo.trim().length < 10) return fallo(400, { errores: { motivo: "Escribe al menos 10 caracteres." } });
    const db = bd();
    const b = db.boletos.find(x => x.codigo === codigo && x.propietario === "demo"); // solo boletos propios
    if (!b) return fallo(404);
    if (b.estado === "ANULADO") return fallo(409, { codigo: "YA_ANULADO" });
    if (b.solicitud) return fallo(409, { codigo: "SOLICITUD_EXISTENTE" });
    b.solicitud = { motivo: motivo.trim(), fecha: new Date().toISOString() };
    db.bitacora.push({ fecha: b.solicitud.fecha, usuario: "ana@demo.com", accion: "SOLICITUD_ANULACION", detalle: "Boleto " + codigo });
    guardar(db);
    return ok({ ok: true }, 201);
  };
  MOCK.boleto = async codigo => {
    await espera(250);
    const b = bd().boletos.find(x => x.codigo === String(codigo).trim().toUpperCase());
    if (!b) return fallo(404);
    return ok({ codigo: b.codigo, anio: b.anio, nombre: b.nombre, cuiEnmascarado: "•••••••••" + b.cuiUlt4, nit: b.nit, municipio: b.municipio,
      departamento: b.departamento, rangoMin: (TARIFAS.find(x => b.arbitrio === x[2]) || [0, 0])[0] + 0.01,
      rangoMax: (TARIFAS.find(x => b.arbitrio === x[2]) || [0, 0])[1], arbitrio: b.arbitrio, multa: b.multa, total: b.total,
      totalLetras: totalEnLetras(b.total), estado: b.estado, fecha: b.fecha, tarjetaMarca: "VISA", tarjetaUlt4: b.tarjetaUlt4 });
  };
  MOCK.verificar = async codigo => {
    await espera(250);
    const b = bd().boletos.find(x => x.codigo === String(codigo).trim().toUpperCase());
    if (!b) return fallo(404);
    return ok({ estado: b.estado, anio: b.anio, titular: enmascararNombre(b.nombre), cuiEnmascarado: "•••••••••" + b.cuiUlt4,
      municipio: b.municipio, total: b.total, fecha: b.fecha });
  };
  MOCK.adminBoletos = async q => {
    const e = requerirAdmin(); if (e) return e;
    await espera(250);
    const t = String(q || "").trim().toLowerCase();
    const l = bd().boletos.filter(b => !t || b.codigo.toLowerCase().includes(t) || b.nombre.toLowerCase().includes(t) || b.cuiUlt4 === t)
      .sort((a, b) => b.fecha.localeCompare(a.fecha));
    return ok(l.map(b => ({ codigo: b.codigo, anio: b.anio, nombre: b.nombre, cuiEnmascarado: "•••••••••" + b.cuiUlt4, total: b.total,
      estado: b.estado, fecha: b.fecha, motivoAnulacion: b.motivoAnulacion, solicitud: b.solicitud ? b.solicitud.motivo : "" })));
  };
  MOCK.anular = async (codigo, motivo) => {
    const e = requerirAdmin(); if (e) return e;
    await espera(300);
    if (!motivo || motivo.trim().length < 10) return fallo(400, { errores: { motivo: "Escribe al menos 10 caracteres." } });
    const db = bd();
    const b = db.boletos.find(x => x.codigo === codigo);
    if (!b) return fallo(404);
    if (b.estado === "ANULADO") return fallo(409, { codigo: "YA_ANULADO" });
    b.estado = "ANULADO"; b.motivoAnulacion = motivo.trim(); b.solicitud = null;
    db.bitacora.push({ fecha: new Date().toISOString(), usuario: "admin@demo.com", accion: "ANULACION", detalle: "Boleto " + codigo });
    guardar(db);
    return ok({ ok: true });
  };
  MOCK.recaudacion = async anio => {
    const e = requerirAdmin(); if (e) return e;
    await espera(250);
    const a = Number(anio) || ANIO;
    const delAnio = bd().boletos.filter(b => b.anio === a);
    const vig = delAnio.filter(b => b.estado === "VIGENTE");
    const meses = Array.from({ length: 12 }, (_, i) => ({ mes: i + 1, boletos: 0, total: 0 }));
    vig.forEach(b => { const m = new Date(b.fecha).getMonth(); meses[m].boletos++; meses[m].total += b.total; });
    return ok({ anio: a, boletosEmitidos: vig.length, anulados: delAnio.length - vig.length, totalRecaudado: vig.reduce((s, b) => s + b.total, 0), porMes: meses });
  };
  MOCK.bitacora = async () => {
    const e = requerirAdmin(); if (e) return e;
    await espera(250);
    return ok(bd().bitacora.slice().sort((a, b) => b.fecha.localeCompare(a.fecha)));
  };

  // =====================================================================
  //  CONTRATO PROPUESTO (a acordar con el integrante C)
  // =====================================================================
  const real = {
    municipios: id => peticion("/departamentos/" + cod(id) + "/municipios"),
    registrar: d => enviar("/auth/registro", d),
    login: d => enviar("/auth/login", d),
    cerrarSesion: () => enviar("/auth/logout"),
    perfil: () => peticion("/perfil"),
    actualizarPerfil: d => peticion("/perfil", { method: "PUT", body: JSON.stringify(d || {}) }),
    calcular: d => enviar("/boletos/calculo", d),
    crearPago: d => enviar("/pagos", d),
    estadoPago: () => peticion("/pagos/ultimo/estado"),
    misBoletos: () => peticion("/boletos"),
    solicitarAnulacion: (c, motivo) => enviar("/boletos/" + cod(c) + "/solicitud-anulacion", { motivo }),
    boleto: c => peticion("/boletos/" + cod(c)),
    verificar: c => peticion("/verificacion/" + cod(c)),
    adminBoletos: q => peticion("/admin/boletos?q=" + cod(q || "")),
    anular: (c, motivo) => enviar("/admin/boletos/" + cod(c) + "/anulacion", { motivo }),
    recaudacion: anio => peticion("/admin/reportes/recaudacion?anio=" + cod(anio)),
    bitacora: () => peticion("/admin/bitacora")
  };
  const api = {};
  Object.keys(real).forEach(k => { api[k] = cfg.USE_MOCK ? MOCK[k] : real[k]; });
  // Pasarela de prueba. En produccion el pago ocurre en el sitio de Recurrente
  // y el servidor arranca con ornato.modo-prueba=false, que apaga /pagos/prueba.
  api._pasarela = cfg.USE_MOCK
    ? { pedido: MOCK.pedido, pagar: MOCK.pagar }
    : {
        pedido: async () => { const r = await peticion("/pagos/ultimo"); return r.ok ? r.data : null; },
        pagar: async numero => {
          const r = await enviar("/pagos/prueba", { numero: String(numero).replace(/\D/g, "") });
          return r.ok && r.data ? r.data : { resultado: r.status === 404 ? "SIN_PEDIDO" : "INVALIDA" };
        }
      };
  window.OrnatoApi = api;
})();
