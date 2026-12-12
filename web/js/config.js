// Configuración general del frontend.
// USE_MOCK = true  -> las pantallas funcionan sin servidor (para desarrollar en tu PC).
// USE_MOCK = false -> usa la API real de Spring Boot detrás de Nginx (/api).
window.ORNATO_CONFIG = {
  API_BASE: "/api",
  USE_MOCK: false,
  // Formato del codigo de verificacion que emite PostgreSQL:
  // 12 caracteres hexadecimales en mayuscula (boleto.codigo_verificacion).
  CODIGO_BOLETO: /^[0-9A-F]{12}$/,
  CODIGO_EJEMPLO: "7F3A9C2E8B14"
};
