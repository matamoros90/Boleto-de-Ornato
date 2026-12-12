-- =====================================================================
-- 09_editar_perfil.sql - La persona corrige su direccion, telefono y NIT
-- Ejecutar como postgres DESPUES de 08_varios_boletos.sql.
--
-- Hasta ahora la direccion quedaba en 'CIUDAD' y el telefono solo se
-- escribia al crear la cuenta. Esta funcion permite cambiarlos despues.
--
--   Se puede cambiar:  direccion, telefono, NIT.
--   NO se puede:       nombres, apellidos, CUI, fecha de nacimiento ni
--                      municipio. Son los datos que identifican a la
--                      persona; si estan mal se corrigen con el area
--                      responsable, no desde la cuenta.
--
-- Es SECURITY DEFINER y recibe el id_usuario de la SESION (no del
-- navegador), igual que fn_perfil: nadie puede editar el perfil de otra
-- persona cambiando un numero. Cada cambio queda en la bitacora, porque
-- el disparador de contribuyente ya lo audita.
--
-- Errores (SQLSTATE) que el backend traduce a HTTP 400 / 409:
--   OR006 USUARIO_SIN_PERFIL    OR014 DIRECCION_INVALIDA
--   OR015 TELEFONO_INVALIDO     OR016 NIT_INVALIDO
--
-- Se puede ejecutar mas de una vez (CREATE OR REPLACE): sirve tanto para
-- una instalacion nueva como para un servidor que ya esta corriendo.
-- =====================================================================
SET search_path = ornato, public;

BEGIN;

CREATE OR REPLACE FUNCTION fn_actualizar_perfil(
    p_id_usuario INT,
    p_direccion  TEXT,
    p_telefono   TEXT,      -- vacio = quitar el telefono
    p_nit        TEXT       -- vacio = CF (consumidor final)
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_c   INT;
    v_dir TEXT := upper(trim(coalesce(p_direccion, '')));
    v_tel TEXT := regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g');
    v_nit TEXT := upper(trim(coalesce(nullif(trim(p_nit), ''), 'CF')));
    v_id_tel INT;
BEGIN
    SELECT id_contribuyente INTO v_c FROM cuenta_contribuyente WHERE id_usuario = p_id_usuario;
    IF v_c IS NULL THEN
        RAISE EXCEPTION 'USUARIO_SIN_PERFIL' USING ERRCODE = 'OR006';
    END IF;

    IF char_length(v_dir) < 5 OR char_length(v_dir) > 250 THEN
        RAISE EXCEPTION 'DIRECCION_INVALIDA' USING ERRCODE = 'OR014';
    END IF;
    IF v_tel <> '' AND v_tel !~ '^[0-9]{8}$' THEN
        RAISE EXCEPTION 'TELEFONO_INVALIDO' USING ERRCODE = 'OR015';
    END IF;
    -- Misma regla que ck_contribuyente_nit
    IF v_nit <> 'CF' AND v_nit !~ '^[0-9]{1,12}-?[0-9K]$' THEN
        RAISE EXCEPTION 'NIT_INVALIDO' USING ERRCODE = 'OR016';
    END IF;

    UPDATE contribuyente SET direccion = v_dir, nit = v_nit WHERE id_contribuyente = v_c;

    -- Telefono: la persona tiene uno solo. Se actualiza, se crea o se quita.
    SELECT id_contacto INTO v_id_tel FROM contacto
    WHERE id_contribuyente = v_c AND tipo = 'TELEFONO'
    ORDER BY es_principal DESC, id_contacto LIMIT 1;

    IF v_tel = '' THEN
        DELETE FROM contacto WHERE id_contribuyente = v_c AND tipo = 'TELEFONO';
    ELSE
        -- Primero se borran los demas telefonos: asi uq_contacto no choca si
        -- el numero nuevo ya estaba guardado en otra fila.
        DELETE FROM contacto
        WHERE id_contribuyente = v_c AND tipo = 'TELEFONO'
          AND id_contacto IS DISTINCT FROM v_id_tel;
        IF v_id_tel IS NULL THEN
            INSERT INTO contacto (id_contribuyente, tipo, valor, es_principal)
            VALUES (v_c, 'TELEFONO', v_tel, TRUE);
        ELSE
            UPDATE contacto SET valor = v_tel, es_principal = TRUE WHERE id_contacto = v_id_tel;
        END IF;
    END IF;
END $$;

-- Solo la aplicacion la llama; PUBLIC no necesita ejecutarla.
REVOKE ALL ON FUNCTION fn_actualizar_perfil(INT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_actualizar_perfil(INT, TEXT, TEXT, TEXT) TO app_ornato;

COMMIT;
