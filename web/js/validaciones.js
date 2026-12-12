// Validaciones del navegador. Son una ayuda para el usuario; el control real lo hacen
// el servidor y la base de datos (fn_validar_cui). Cada función devuelve "" si todo está bien.
(function () {
  const TEXTO_NOMBRE = /^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ][A-Za-zÁÉÍÓÚÜÑáéíóúüñ' .-]{1,59}$/;

  function validarCUI(cui) {
    if (!/^\d{13}$/.test(cui)) return { valido: false, motivo: "El CUI tiene 13 dígitos, sin espacios." };
    const depto = Number(cui.slice(9, 11));
    const muni = Number(cui.slice(11, 13));
    if (depto < 1 || depto > 22) return { valido: false, motivo: "El código de departamento del CUI no existe." };
    if (muni < 1) return { valido: false, motivo: "El código de municipio del CUI no es válido." };
    // Dígito verificador: los 8 primeros dígitos por pesos 2..9, suma módulo 11.
    let suma = 0;
    for (let i = 0; i < 8; i++) suma += Number(cui[i]) * (i + 2);
    if (suma % 11 !== Number(cui[8])) return { valido: false, motivo: "El CUI no es válido. Revisa los dígitos." };
    return { valido: true, depto, muni };
  }

  function edad(anio, mes, dia) {
    const hoy = new Date();
    let e = hoy.getFullYear() - anio;
    const mesHoy = hoy.getMonth() + 1;
    if (mesHoy < mes || (mesHoy === mes && hoy.getDate() < dia)) e--;
    return e;
  }

  window.OrnatoVal = {
    validarCUI,
    correo(v) {
      if (!v) return "Escribe tu correo electrónico.";
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v)) return "Revisa el formato, por ejemplo nombre@correo.com.";
      return "";
    },
    password(v) {
      if (v.length < 8) return "Usa al menos 8 caracteres.";
      if (!/[A-Za-z]/.test(v) || !/\d/.test(v)) return "Combina letras y números.";
      return "";
    },
    password2(v, original) {
      if (!v) return "Repite tu contraseña.";
      return v === original ? "" : "Las contraseñas no coinciden.";
    },
    nombre(v, etiqueta) {
      if (!v.trim()) return "Escribe tus " + etiqueta + ".";
      return TEXTO_NOMBRE.test(v.trim()) ? "" : "Usa solo letras en tus " + etiqueta + ".";
    },
    nacimiento(v) {
      if (!v) return "Indica tu fecha de nacimiento.";
      const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
      if (!m) return "La fecha no es válida.";
      const [anio, mes, dia] = [Number(m[1]), Number(m[2]), Number(m[3])];
      const f = new Date(anio, mes - 1, dia);
      if (f.getFullYear() !== anio || f.getMonth() !== mes - 1 || f.getDate() !== dia || anio < 1900) return "La fecha no es válida.";
      if (f > new Date()) return "La fecha no puede ser futura.";
      if (edad(anio, mes, dia) < 18) return "El boleto de ornato corresponde a personas de 18 años o más.";
      return "";
    },
    cui(v) {
      if (!v) return "Escribe tu CUI.";
      const r = validarCUI(v);
      return r.valido ? "" : r.motivo;
    },
    direccion(v) {
      const t = v.trim();
      if (t.length < 5) return "Escribe tu dirección completa (al menos 5 caracteres).";
      if (t.length > 250) return "La dirección es muy larga (máximo 250 caracteres).";
      return "";
    },
    nit(v) {
      if (!v) return ""; // vacío = CF (consumidor final)
      return /^\d{4,12}-?[0-9Kk]$/.test(v) ? "" : "Escribe solo tu NIT, por ejemplo 1234567-8, o déjalo vacío.";
    },
    telefono(v) {
      if (!v) return ""; // opcional
      return /^\d{8}$/.test(v) ? "" : "Escribe 8 dígitos, sin guion.";
    },
    seleccion(v, etiqueta) {
      return v ? "" : "Selecciona tu " + etiqueta + ".";
    }
  };
})();
