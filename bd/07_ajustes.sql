-- =====================================================================
-- 07_ajustes.sql - Ultimos ajustes antes de publicar
-- Ejecutar como postgres DESPUES de 06_integracion.sql.
--
-- 1. La bitacora ya no dice "INVITADO": el registro es obligatorio.
-- 2. Plazos de pago de varios anios, para que el sitio no deje de
--    funcionar el 1 de enero.
-- 3. Dos operaciones que el backend necesita y no existian:
--    anular por codigo de boleto y consultar el pago pendiente.
-- 4. Aviso si quedaron credenciales de ejemplo.
-- =====================================================================
SET search_path = ornato, public;


-- ---------------------------------------------------------------------
-- 1. Bitacora: quien no tiene sesion es el propio sistema (un webhook),
--    nunca un "invitado", porque sin cuenta no se puede emitir nada.
-- ---------------------------------------------------------------------
-- Se conserva current_setting: el backend manda el correo del usuario en
-- cada transaccion con set_config('ornato.usuario_app', ...). Solo cambia
-- el valor de respaldo, para cuando no hay sesion (el webhook de la pasarela).
ALTER TABLE bitacora ALTER COLUMN usuario_app
  SET DEFAULT COALESCE(NULLIF(current_setting('ornato.usuario_app', true), ''), 'SISTEMA');

COMMENT ON FUNCTION fn_registrar_contribuyente(TEXT, TEXT, TEXT, DATE, INT, TEXT, TEXT, TEXT) IS
'Uso interno y de pruebas. La aplicacion NO la llama: con registro obligatorio
 entra por fn_registrar_cuenta, que rechaza un CUI ya registrado en lugar de
 devolver el contribuyente existente.';


-- ---------------------------------------------------------------------
-- 2. Plazos de pago. Art. 5: el plazo vence el ultimo dia de febrero;
--    si la municipalidad otorga prorroga, se corre la fecha hasta el
--    31 de marzo con un UPDATE sobre el anio que corresponda.
-- ---------------------------------------------------------------------
INSERT INTO plazo_pago (anio_fiscal, fecha_limite)
SELECT a, (make_date(a, 3, 1) - 1)                    -- 28 o 29 de febrero
FROM generate_series(EXTRACT(YEAR FROM CURRENT_DATE)::INT,
                     EXTRACT(YEAR FROM CURRENT_DATE)::INT + 5) AS g(a)
ON CONFLICT (anio_fiscal) DO NOTHING;


-- ---------------------------------------------------------------------
-- 3a. Anulacion por codigo de boleto, que es lo que viaja en la URL del
--     panel (POST /admin/boletos/{codigo}/anulacion). Si el usuario
--     habia pedido la anulacion, la solicitud queda APROBADA.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_anular_por_codigo(p_id_admin INT, p_codigo TEXT, p_motivo TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_boleto INT;
BEGIN
    SELECT id_boleto INTO v_boleto FROM boleto
     WHERE codigo_verificacion = upper(trim(p_codigo));
    IF v_boleto IS NULL THEN
        RAISE EXCEPTION 'BOLETO_NO_ENCONTRADO' USING ERRCODE = 'OR008';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM boleto WHERE id_boleto = v_boleto AND estado = 'VIGENTE') THEN
        RAISE EXCEPTION 'YA_ANULADO' USING ERRCODE = 'OR013';
    END IF;

    CALL sp_anular_boleto(v_boleto, p_id_admin, p_motivo);

    UPDATE solicitud_anulacion SET estado = 'APROBADA'
     WHERE id_boleto = v_boleto AND estado = 'PENDIENTE';
END $$;


-- ---------------------------------------------------------------------
-- 3b. Pago en espera del usuario. Lo usa la pantalla de pago para
--     mostrar el monto, y el modo de prueba para simular la pasarela.
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_pago_pendiente(p_id_usuario INT)
RETURNS TABLE (id_pago INT, monto NUMERIC, referencia VARCHAR, numero_factura VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT p.id_pago, p.monto, p.referencia_pasarela, p.numero_factura
    FROM cuenta_contribuyente cc
    JOIN pago p ON p.id_contribuyente = cc.id_contribuyente
    WHERE cc.id_usuario = p_id_usuario AND p.estado = 'PENDIENTE'
    ORDER BY p.id_pago DESC
    LIMIT 1;
$$;


-- ---------------------------------------------------------------------
-- 3c. Datos de acceso para iniciar sesion. Devuelve el hash para que el
--     backend lo compare con bcrypt; nunca la contrasena.
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_credenciales(p_correo TEXT)
RETURNS TABLE (id_usuario INT, correo VARCHAR, contrasena_hash VARCHAR, rol VARCHAR, activo BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT u.id_usuario, u.correo, u.contrasena_hash, r.nombre, u.activo
    FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
    WHERE lower(u.correo) = lower(trim(p_correo));
$$;

GRANT EXECUTE ON FUNCTION fn_pago_pendiente(INT), fn_credenciales(TEXT) TO app_ornato;
GRANT EXECUTE ON PROCEDURE sp_anular_por_codigo(INT, TEXT, TEXT) TO app_ornato;


-- ---------------------------------------------------------------------
-- 4. Aviso de credenciales de ejemplo. No se puede comprobar la clave
--    de app_ornato desde aqui, pero si la del administrador sembrado.
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM usuario
               WHERE correo = 'admin@ornato.demo'
                 AND contrasena_hash = crypt('(pon tu contraseña)', contrasena_hash)) THEN
        RAISE WARNING 'El administrador admin@ornato.demo sigue con la clave de ejemplo. Cambiela antes de publicar el sitio.';
    END IF;
END $$;
