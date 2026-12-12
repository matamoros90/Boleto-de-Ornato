-- =====================================================================
-- 08_varios_boletos.sql - Varios boletos por persona y anio
-- Ejecutar como postgres DESPUES de 07_ajustes.sql.
--
-- Cambio de regla. Antes: un solo boleto VIGENTE por persona y anio.
-- Ahora: una persona puede tramitar todos los que necesite.
--   1. Se quita el indice unico parcial uq_boleto_vigente y queda un indice
--      comun para las consultas por persona y anio.
--   2. fn_crear_pago ya no rechaza si ya existe un boleto vigente.
--   3. fn_iniciar_pago ya no responde BOLETO_YA_EMITIDO (409).
-- sp_procesar_notificacion no cambia: su manejo de unique_violation solo
-- se activaba por el indice que aqui se quita.
--
-- Efecto en 05_pruebas.sql: la prueba P8 (segundo boleto vigente en el
-- mismo anio) ya no aplica; con este script el segundo boleto SI se emite.
--
-- Para volver a la regla anterior: anular los boletos repetidos, borrar
-- ix_boleto_contribuyente_plazo, recrear uq_boleto_vigente (ver 01_ddl.sql)
-- y volver a cargar fn_crear_pago (02_funciones.sql, con SECURITY DEFINER)
-- y fn_iniciar_pago (06_integracion.sql).
-- =====================================================================
SET search_path = ornato, public;

BEGIN;

DROP INDEX IF EXISTS uq_boleto_vigente;
CREATE INDEX IF NOT EXISTS ix_boleto_contribuyente_plazo ON boleto (id_contribuyente, id_plazo);

-- Mismo cuerpo que 02_funciones.sql, sin el chequeo de boleto vigente.
-- Conserva SECURITY DEFINER (lo fija 06_integracion.sql).
CREATE OR REPLACE FUNCTION fn_crear_pago(
    p_id_contribuyente    INT,
    p_ingreso_declarado   NUMERIC,
    p_referencia_pasarela TEXT,
    p_fecha               TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_id_plazo SMALLINT;
    v_motivo   TEXT;
    v_arbitrio NUMERIC;
    v_id       INT;
BEGIN
    SELECT id_plazo INTO v_id_plazo FROM plazo_pago WHERE anio_fiscal = EXTRACT(YEAR FROM p_fecha);
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No hay plazo de pago configurado para el año %', EXTRACT(YEAR FROM p_fecha);
    END IF;

    v_motivo := fn_motivo_exencion(p_id_contribuyente, p_ingreso_declarado, p_fecha::DATE);
    IF v_motivo IS NOT NULL THEN
        RAISE EXCEPTION 'Contribuyente exento: %', v_motivo;
    END IF;

    v_arbitrio := fn_calcular_arbitrio(p_ingreso_declarado);
    INSERT INTO pago (id_contribuyente, id_plazo, ingreso_declarado, monto, referencia_pasarela,
                      fecha_creacion, fecha_actualizacion)
    VALUES (p_id_contribuyente, v_id_plazo, p_ingreso_declarado,
            v_arbitrio + fn_calcular_multa(v_arbitrio, v_id_plazo, p_fecha),
            p_referencia_pasarela, p_fecha, p_fecha)
    RETURNING id_pago INTO v_id;
    RETURN v_id;
END $$;

-- Mismo cuerpo que 06_integracion.sql, sin el chequeo BOLETO_YA_EMITIDO.
CREATE OR REPLACE FUNCTION fn_iniciar_pago(p_id_usuario INT, p_ingreso NUMERIC, p_referencia TEXT)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_c INT;
BEGIN
    SELECT id_contribuyente INTO v_c FROM cuenta_contribuyente WHERE id_usuario = p_id_usuario;
    IF v_c IS NULL THEN RAISE EXCEPTION 'USUARIO_SIN_PERFIL' USING ERRCODE = 'OR006'; END IF;

    -- Traduce los mensajes de texto de fn_crear_pago a codigos estables, para
    -- que el backend no tenga que comparar cadenas en espanol.
    IF fn_motivo_exencion(v_c, p_ingreso, CURRENT_DATE) IS NOT NULL THEN
        RAISE EXCEPTION 'CONTRIBUYENTE_EXENTO' USING ERRCODE = 'OR011';
    END IF;
    RETURN fn_crear_pago(v_c, p_ingreso, p_referencia, CURRENT_TIMESTAMP::TIMESTAMP);
END $$;

COMMIT;
