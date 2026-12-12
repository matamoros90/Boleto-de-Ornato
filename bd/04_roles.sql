-- =====================================================================
-- 04_roles.sql - Usuario de la aplicacion y privilegios
-- Ejecutar como postgres (o el dueño del esquema), despues de 03_seed.sql
--
-- app_ornato es el usuario con el que se conecta Spring Boot:
--   - Puede leer y escribir datos, pero NO crear, alterar ni borrar tablas.
--   - No puede borrar pagos, boletos ni la bitacora.
--   - No puede descifrar el CUI (fn_descifrar_cui es solo del DBA).
-- =====================================================================
SET search_path = ornato, public;

-- Crea el usuario si todavia no existe (el plan lo crea en la Fase 2)
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_ornato') THEN
        CREATE ROLE app_ornato LOGIN PASSWORD 'CAMBIAR_ESTA_CLAVE';
    END IF;
END $$;

-- Punto de partida: sin permisos
REVOKE ALL ON SCHEMA ornato FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA ornato FROM app_ornato;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ornato FROM PUBLIC;
REVOKE ALL ON ALL PROCEDURES IN SCHEMA ornato FROM PUBLIC;

GRANT USAGE ON SCHEMA ornato TO app_ornato;

-- Catalogos: solo lectura
GRANT SELECT ON rol, departamento, municipio, tarifa_ornato, plazo_pago TO app_ornato;

-- Datos de usuarios y contribuyentes
GRANT SELECT, INSERT, UPDATE ON usuario, contribuyente, cuenta_contribuyente TO app_ornato;
GRANT SELECT, INSERT, UPDATE, DELETE ON contacto TO app_ornato;

-- Pagos y boletos: sin DELETE (los disparadores ademas impiden alterar montos)
GRANT SELECT, INSERT, UPDATE ON pago, boleto TO app_ornato;
GRANT SELECT, INSERT ON boleto_anulacion TO app_ornato;

-- Bitacora: solo lectura (la escribe el disparador fn_tg_auditar)
GRANT SELECT ON bitacora TO app_ornato;

-- Vistas
GRANT SELECT ON v_comprobante, v_recaudacion_mensual TO app_ornato;

-- Secuencias de numero de boleto y de factura
GRANT USAGE ON ALL SEQUENCES IN SCHEMA ornato TO app_ornato;

-- Funciones y procedimientos (todos menos el descifrado del CUI)
GRANT EXECUTE ON ALL FUNCTIONS  IN SCHEMA ornato TO app_ornato;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA ornato TO app_ornato;
REVOKE EXECUTE ON FUNCTION fn_descifrar_cui(BYTEA) FROM app_ornato;

-- Que la aplicacion encuentre las tablas sin escribir "ornato."
ALTER ROLE app_ornato SET search_path = ornato, public;
