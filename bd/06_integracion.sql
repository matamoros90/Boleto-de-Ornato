-- =====================================================================
-- 06_integracion.sql - Puente entre la BD, el backend y el frontend
-- Ejecutar como postgres DESPUES de 04_roles.sql.  Propuesta, no modifica
-- los scripts 01 a 05 de Emerson.
--
-- Principios:
--   1. El backend nunca manda un id_contribuyente: manda el id_usuario de
--      la sesion y la BD resuelve a quien pertenece cada dato (evita IDOR).
--   2. Registro obligatorio: no existe contribuyente sin cuenta.
--   3. app_ornato solo ejecuta funciones; no escribe tablas criticas.
-- =====================================================================
SET search_path = ornato, public;


-- ---------------------------------------------------------------------
-- 1. Menores de 18 anos: exentos (el frontend ya los trata asi)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_motivo_exencion(p_id_contribuyente INT, p_ingreso NUMERIC, p_fecha DATE DEFAULT CURRENT_DATE)
RETURNS TEXT
LANGUAGE plpgsql STABLE SET search_path = ornato, public AS $$
DECLARE
    v_c contribuyente%ROWTYPE;
BEGIN
    SELECT * INTO v_c FROM contribuyente WHERE id_contribuyente = p_id_contribuyente;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el contribuyente %', p_id_contribuyente;
    END IF;
    IF fn_edad(v_c.fecha_nacimiento, p_fecha) < 18 THEN
        RETURN 'MENOR DE 18 AÑOS';
    ELSIF fn_edad(v_c.fecha_nacimiento, p_fecha) > 65 THEN
        RETURN 'MAYOR DE 65 AÑOS';
    ELSIF v_c.tipo_exencion = 'ENFERMEDAD' AND p_ingreso = 0 THEN
        RETURN 'ENFERMEDAD QUE IMPIDE TRABAJAR Y SIN INGRESOS';
    ELSIF v_c.tipo_exencion = 'JUBILADO' THEN
        RETURN 'JUBILADO';
    ELSIF p_ingreso <= 300 THEN
        RETURN 'INGRESO MENSUAL HASTA Q300.00';
    END IF;
    RETURN NULL;
END $$;


-- ---------------------------------------------------------------------
-- 2. Solicitud de anulacion (la pide el usuario, la resuelve un ADMIN)
-- ---------------------------------------------------------------------
CREATE TABLE solicitud_anulacion (
    id_solicitud    INT GENERATED ALWAYS AS IDENTITY,
    id_boleto       INT          NOT NULL,
    id_usuario      INT          NOT NULL,
    motivo          VARCHAR(250) NOT NULL,
    estado          VARCHAR(10)  NOT NULL DEFAULT 'PENDIENTE',
    fecha_solicitud TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_solicitud_anulacion PRIMARY KEY (id_solicitud),
    CONSTRAINT fk_solicitud_boleto  FOREIGN KEY (id_boleto)  REFERENCES boleto (id_boleto),
    CONSTRAINT fk_solicitud_usuario FOREIGN KEY (id_usuario) REFERENCES usuario (id_usuario),
    CONSTRAINT ck_solicitud_estado  CHECK (estado IN ('PENDIENTE', 'APROBADA', 'RECHAZADA')),
    CONSTRAINT ck_solicitud_motivo  CHECK (length(trim(motivo)) >= 10)
);
CREATE UNIQUE INDEX uq_solicitud_pendiente ON solicitud_anulacion (id_boleto) WHERE estado = 'PENDIENTE';

CREATE TRIGGER tg_auditar_solicitud AFTER INSERT OR UPDATE ON solicitud_anulacion
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_solicitud');


-- ---------------------------------------------------------------------
-- 3. Registro de cuenta: usuario + contribuyente + vinculo + contactos
--    en UNA transaccion. Recibe los codigos INE que usa el frontend
--    (departamento 1-22, municipio = el numero que va en el CUI).
--    Errores (SQLSTATE) que el backend traduce a HTTP 409/400:
--      OR001 CUI_INVALIDO  OR002 CUI_EXISTE  OR003 CORREO_EXISTE
--      OR004 MUNICIPIO_NO_EXISTE  OR005 FECHA_INVALIDA
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_registrar_cuenta(
    p_correo           TEXT,
    p_contrasena_hash  TEXT,       -- bcrypt generado por el backend
    p_cui              TEXT,
    p_nombres          TEXT,
    p_apellidos        TEXT,
    p_fecha_nacimiento DATE,
    p_departamento     INT,
    p_municipio        INT,
    p_nit              TEXT DEFAULT 'CF',
    p_direccion        TEXT DEFAULT 'CIUDAD',
    p_telefono         TEXT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_id_muni INT;
    v_id_user INT;
    v_id_c    INT;
BEGIN
    -- Para que la bitacora atribuya el alta a la persona que se registra:
    -- todavia no tiene sesion, asi que el correo se fija aqui mismo.
    PERFORM set_config('ornato.usuario_app', lower(trim(p_correo)), true);

    IF NOT fn_validar_cui(p_cui) THEN
        RAISE EXCEPTION 'CUI_INVALIDO' USING ERRCODE = 'OR001';
    END IF;
    IF p_fecha_nacimiento IS NULL OR p_fecha_nacimiento > CURRENT_DATE
       OR p_fecha_nacimiento < DATE '1900-01-01' THEN
        RAISE EXCEPTION 'FECHA_INVALIDA' USING ERRCODE = 'OR005';
    END IF;
    IF EXISTS (SELECT 1 FROM contribuyente WHERE cui_hash = fn_hash_cui(p_cui)) THEN
        RAISE EXCEPTION 'CUI_EXISTE' USING ERRCODE = 'OR002';
    END IF;
    IF EXISTS (SELECT 1 FROM usuario WHERE lower(correo) = lower(trim(p_correo))) THEN
        RAISE EXCEPTION 'CORREO_EXISTE' USING ERRCODE = 'OR003';
    END IF;

    SELECT m.id_municipio INTO v_id_muni
    FROM municipio m JOIN departamento d USING (id_departamento)
    WHERE d.codigo = lpad(p_departamento::TEXT, 2, '0') AND m.codigo = lpad(p_municipio::TEXT, 2, '0');
    IF v_id_muni IS NULL THEN
        RAISE EXCEPTION 'MUNICIPIO_NO_EXISTE' USING ERRCODE = 'OR004';
    END IF;

    -- Siempre rol USUARIO y exencion NINGUNA: las exenciones las otorga un ADMIN
    INSERT INTO usuario (id_rol, correo, contrasena_hash)
    SELECT id_rol, lower(trim(p_correo)), p_contrasena_hash FROM rol WHERE nombre = 'USUARIO'
    RETURNING id_usuario INTO v_id_user;

    INSERT INTO contribuyente (id_municipio, cui_cifrado, cui_hash, cui_ultimos4, nombres, apellidos,
                               fecha_nacimiento, direccion, nit, tipo_exencion)
    VALUES (v_id_muni, fn_cifrar_cui(p_cui), fn_hash_cui(p_cui), right(p_cui, 4),
            upper(trim(p_nombres)), upper(trim(p_apellidos)), p_fecha_nacimiento,
            upper(trim(coalesce(nullif(p_direccion, ''), 'CIUDAD'))),
            upper(trim(coalesce(nullif(p_nit, ''), 'CF'))), 'NINGUNA')
    RETURNING id_contribuyente INTO v_id_c;

    INSERT INTO cuenta_contribuyente (id_usuario, id_contribuyente) VALUES (v_id_user, v_id_c);
    INSERT INTO contacto (id_contribuyente, tipo, valor, es_principal)
    VALUES (v_id_c, 'EMAIL', lower(trim(p_correo)), TRUE);
    IF p_telefono IS NOT NULL AND trim(p_telefono) <> '' THEN
        -- Solo digitos; la tabla exige exactamente 8 (telefono de Guatemala)
        INSERT INTO contacto (id_contribuyente, tipo, valor, es_principal)
        VALUES (v_id_c, 'TELEFONO', regexp_replace(p_telefono, '\D', '', 'g'), TRUE);
    END IF;
    RETURN v_id_user;
EXCEPTION WHEN unique_violation THEN
    -- Carrera entre dos registros simultaneos
    RAISE EXCEPTION 'CORREO_EXISTE' USING ERRCODE = 'OR003';
END $$;


-- ---------------------------------------------------------------------
-- 4. Lecturas de la sesion (siempre filtradas por id_usuario)
-- ---------------------------------------------------------------------
-- GET /perfil
CREATE FUNCTION fn_perfil(p_id_usuario INT)
RETURNS TABLE (correo VARCHAR, nombres VARCHAR, apellidos VARCHAR, fecha_nacimiento DATE, cui TEXT,
               nit VARCHAR, direccion VARCHAR, departamento_codigo INT, municipio_codigo INT,
               departamento VARCHAR, municipio VARCHAR, telefono VARCHAR, tipo_exencion VARCHAR, rol VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT u.correo, c.nombres, c.apellidos, c.fecha_nacimiento, fn_enmascarar_cui(c.cui_ultimos4),
           c.nit, c.direccion, d.codigo::INT, m.codigo::INT, d.nombre, m.nombre,
           (SELECT t.valor FROM contacto t WHERE t.id_contribuyente = c.id_contribuyente
              AND t.tipo = 'TELEFONO' ORDER BY t.es_principal DESC, t.id_contacto LIMIT 1),
           c.tipo_exencion, r.nombre
    FROM usuario u
    JOIN rol r                  ON r.id_rol = u.id_rol
    JOIN cuenta_contribuyente cc ON cc.id_usuario = u.id_usuario
    JOIN contribuyente c        ON c.id_contribuyente = cc.id_contribuyente
    JOIN municipio m            ON m.id_municipio = c.id_municipio
    JOIN departamento d         ON d.id_departamento = m.id_departamento
    WHERE u.id_usuario = p_id_usuario AND u.activo;
$$;

-- GET /boletos  (mis boletos)
CREATE FUNCTION fn_mis_boletos(p_id_usuario INT)
RETURNS TABLE (codigo CHAR(12), serie CHAR(1), numero INT, anio_fiscal SMALLINT, arbitrio NUMERIC,
               multa NUMERIC, total NUMERIC, estado VARCHAR, fecha_emision TIMESTAMP, solicitud_pendiente BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT b.codigo_verificacion, b.serie, b.numero, pl.anio_fiscal, b.arbitrio, b.multa, b.total, b.estado,
           b.fecha_emision,
           EXISTS (SELECT 1 FROM solicitud_anulacion s WHERE s.id_boleto = b.id_boleto AND s.estado = 'PENDIENTE')
    FROM cuenta_contribuyente cc
    JOIN boleto b      ON b.id_contribuyente = cc.id_contribuyente
    JOIN plazo_pago pl ON pl.id_plazo = b.id_plazo
    WHERE cc.id_usuario = p_id_usuario
    ORDER BY b.fecha_emision DESC;
$$;

-- GET /boletos/{codigo}  (comprobante completo; solo si el boleto es del usuario)
-- Devuelve exactamente lo que dibuja comprobante.html. En lugar del ingreso
-- declarado se envia el RANGO de la tarifa: el boleto no debe mostrar el
-- ingreso exacto de la persona.
CREATE FUNCTION fn_mi_boleto(p_id_usuario INT, p_codigo TEXT)
RETURNS TABLE (codigo CHAR(12), anio SMALLINT, nombre TEXT, cui_enmascarado TEXT, nit VARCHAR,
               municipio TEXT, departamento VARCHAR, rango_min NUMERIC, rango_max NUMERIC,
               arbitrio NUMERIC, multa NUMERIC, total NUMERIC, total_letras TEXT,
               estado VARCHAR, fecha TIMESTAMP, tarjeta_marca VARCHAR, tarjeta_ultimos4 CHAR(4))
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT b.codigo_verificacion, pl.anio_fiscal, c.nombres || ' ' || c.apellidos,
           fn_enmascarar_cui(c.cui_ultimos4), c.nit, m.nombre::TEXT, d.nombre,
           t.ingreso_min, t.ingreso_max, b.arbitrio, b.multa, b.total, fn_numero_a_letras(b.total),
           b.estado, b.fecha_emision, p.marca_tarjeta, p.ultimos4_tarjeta
    FROM boleto b
    JOIN cuenta_contribuyente cc ON cc.id_contribuyente = b.id_contribuyente
    JOIN contribuyente c         ON c.id_contribuyente = b.id_contribuyente
    JOIN municipio m             ON m.id_municipio = c.id_municipio
    JOIN departamento d          ON d.id_departamento = m.id_departamento
    JOIN plazo_pago pl           ON pl.id_plazo = b.id_plazo
    JOIN tarifa_ornato t         ON t.id_tarifa = b.id_tarifa
    JOIN pago p                  ON p.id_pago = b.id_pago
    WHERE cc.id_usuario = p_id_usuario AND b.codigo_verificacion = upper(trim(p_codigo));
$$;

-- GET /departamentos/{id}/municipios
-- OJO: devuelve id = codigo INE (01, 02, ...), que es el numero que viaja en
-- el CUI y el que el frontend vuelve a enviar en el registro.
CREATE FUNCTION fn_municipios(p_departamento INT)
RETURNS TABLE (id INT, nombre VARCHAR)
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT m.codigo::INT, m.nombre
    FROM municipio m JOIN departamento d USING (id_departamento)
    WHERE d.codigo = lpad(p_departamento::TEXT, 2, '0')
    ORDER BY m.codigo;
$$;


-- ---------------------------------------------------------------------
-- 5. Cotizar e iniciar pago (la fecha SIEMPRE es la del servidor)
-- ---------------------------------------------------------------------
-- POST /boletos/calculo
CREATE FUNCTION fn_cotizar(p_id_usuario INT, p_ingreso NUMERIC)
RETURNS TABLE (exento BOOLEAN, motivo TEXT, arbitrio NUMERIC, multa NUMERIC, total NUMERIC, fecha_limite DATE)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_c      INT;
    v_plazo  plazo_pago%ROWTYPE;
    v_motivo TEXT;
    v_arb    NUMERIC;
    v_multa  NUMERIC;
BEGIN
    SELECT id_contribuyente INTO v_c FROM cuenta_contribuyente WHERE id_usuario = p_id_usuario;
    IF v_c IS NULL THEN RAISE EXCEPTION 'USUARIO_SIN_PERFIL' USING ERRCODE = 'OR006'; END IF;
    SELECT * INTO v_plazo FROM plazo_pago WHERE anio_fiscal = EXTRACT(YEAR FROM CURRENT_DATE);
    IF NOT FOUND THEN RAISE EXCEPTION 'SIN_PLAZO_CONFIGURADO' USING ERRCODE = 'OR007'; END IF;

    v_motivo := fn_motivo_exencion(v_c, p_ingreso, CURRENT_DATE);
    IF v_motivo IS NOT NULL THEN
        RETURN QUERY SELECT TRUE, v_motivo, 0::NUMERIC, 0::NUMERIC, 0::NUMERIC, v_plazo.fecha_limite;
        RETURN;
    END IF;
    v_arb   := fn_calcular_arbitrio(p_ingreso);
    v_multa := fn_calcular_multa(v_arb, v_plazo.id_plazo, CURRENT_TIMESTAMP::TIMESTAMP);
    RETURN QUERY SELECT FALSE, NULL::TEXT, v_arb, v_multa, v_arb + v_multa, v_plazo.fecha_limite;
END $$;

-- POST /pagos : crea el pago PENDIENTE y devuelve su id (el backend arma el checkout)
CREATE FUNCTION fn_iniciar_pago(p_id_usuario INT, p_ingreso NUMERIC, p_referencia TEXT)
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
    IF EXISTS (SELECT 1 FROM boleto b JOIN plazo_pago pl ON pl.id_plazo = b.id_plazo
               WHERE b.id_contribuyente = v_c AND b.estado = 'VIGENTE'
                 AND pl.anio_fiscal = EXTRACT(YEAR FROM CURRENT_DATE)) THEN
        RAISE EXCEPTION 'BOLETO_YA_EMITIDO' USING ERRCODE = 'OR010';
    END IF;
    RETURN fn_crear_pago(v_c, p_ingreso, p_referencia, CURRENT_TIMESTAMP::TIMESTAMP);
END $$;

-- GET /pagos/ultimo/estado
CREATE FUNCTION fn_estado_ultimo_pago(p_id_usuario INT)
RETURNS TABLE (estado VARCHAR, codigo CHAR(12), monto NUMERIC, fecha TIMESTAMP)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
    SELECT p.estado, b.codigo_verificacion, p.monto, p.fecha_actualizacion
    FROM cuenta_contribuyente cc
    JOIN pago p        ON p.id_contribuyente = cc.id_contribuyente
    LEFT JOIN boleto b ON b.id_pago = p.id_pago
    WHERE cc.id_usuario = p_id_usuario
    ORDER BY p.id_pago DESC LIMIT 1;
$$;


-- ---------------------------------------------------------------------
-- 6. Anulacion: el usuario solicita, el ADMIN resuelve
-- ---------------------------------------------------------------------
-- POST /boletos/{codigo}/solicitud-anulacion
CREATE FUNCTION fn_solicitar_anulacion(p_id_usuario INT, p_codigo TEXT, p_motivo TEXT)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_boleto INT;
    v_id     INT;
BEGIN
    SELECT b.id_boleto INTO v_boleto
    FROM boleto b JOIN cuenta_contribuyente cc ON cc.id_contribuyente = b.id_contribuyente
    WHERE cc.id_usuario = p_id_usuario AND b.codigo_verificacion = upper(trim(p_codigo)) AND b.estado = 'VIGENTE';
    IF v_boleto IS NULL THEN
        RAISE EXCEPTION 'BOLETO_NO_ENCONTRADO' USING ERRCODE = 'OR008';
    END IF;
    INSERT INTO solicitud_anulacion (id_boleto, id_usuario, motivo)
    VALUES (v_boleto, p_id_usuario, trim(p_motivo))
    RETURNING id_solicitud INTO v_id;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'SOLICITUD_YA_PENDIENTE' USING ERRCODE = 'OR009';
END $$;

-- El ADMIN aprueba (anula el boleto con sp_anular_boleto) o rechaza
CREATE PROCEDURE sp_resolver_solicitud(p_id_admin INT, p_id_solicitud INT, p_aprobar BOOLEAN)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_s solicitud_anulacion%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                   WHERE u.id_usuario = p_id_admin AND u.activo AND r.nombre = 'ADMIN') THEN
        RAISE EXCEPTION 'Solo un administrador activo puede resolver solicitudes';
    END IF;
    SELECT * INTO v_s FROM solicitud_anulacion WHERE id_solicitud = p_id_solicitud AND estado = 'PENDIENTE' FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La solicitud % no existe o ya fue resuelta', p_id_solicitud;
    END IF;
    IF p_aprobar THEN
        CALL sp_anular_boleto(v_s.id_boleto, p_id_admin, v_s.motivo);
    END IF;
    UPDATE solicitud_anulacion SET estado = CASE WHEN p_aprobar THEN 'APROBADA' ELSE 'RECHAZADA' END
     WHERE id_solicitud = p_id_solicitud;
END $$;


-- ---------------------------------------------------------------------
-- 7. Reporte del ADMIN: {anio, boletosEmitidos, anulados, totalRecaudado, porMes}
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_reporte_recaudacion(p_id_admin INT, p_anio INT)
RETURNS TABLE (anio INT, boletos_emitidos BIGINT, anulados BIGINT, total_recaudado NUMERIC, por_mes JSONB)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                   WHERE u.id_usuario = p_id_admin AND u.activo AND r.nombre = 'ADMIN') THEN
        RAISE EXCEPTION 'SOLO_ADMIN' USING ERRCODE = 'OR012';
    END IF;
    RETURN QUERY
    WITH b AS (
        SELECT bo.estado, bo.total, EXTRACT(MONTH FROM bo.fecha_emision)::INT AS mes
        FROM boleto bo JOIN plazo_pago pl ON pl.id_plazo = bo.id_plazo
        WHERE pl.anio_fiscal = p_anio
    ),
    -- Los 12 meses siempre presentes: el panel dibuja una fila por mes
    meses AS (
        SELECT g.mes,
               count(b.*) FILTER (WHERE b.estado = 'VIGENTE')            AS boletos,
               coalesce(sum(b.total) FILTER (WHERE b.estado = 'VIGENTE'), 0) AS total
        FROM generate_series(1, 12) AS g(mes)
        LEFT JOIN b ON b.mes = g.mes
        GROUP BY g.mes
    )
    SELECT p_anio,
           (SELECT count(*) FROM b WHERE estado = 'VIGENTE'),
           (SELECT count(*) FROM b WHERE estado = 'ANULADO'),
           (SELECT coalesce(sum(total), 0) FROM b WHERE estado = 'VIGENTE'),
           (SELECT jsonb_agg(jsonb_build_object('mes', mes, 'boletos', boletos, 'total', total)
                             ORDER BY mes) FROM meses);
END $$;

-- GET /admin/boletos?q=   (codigo, nombre o ultimos 4 del DPI)
CREATE FUNCTION fn_admin_boletos(p_id_admin INT, p_q TEXT DEFAULT NULL)
RETURNS TABLE (codigo CHAR(12), anio SMALLINT, nombre TEXT, cui_enmascarado TEXT, total NUMERIC,
               estado VARCHAR, fecha TIMESTAMP, motivo_anulacion VARCHAR, solicitud VARCHAR)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
DECLARE
    v_q TEXT := lower(trim(coalesce(p_q, '')));
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                   WHERE u.id_usuario = p_id_admin AND u.activo AND r.nombre = 'ADMIN') THEN
        RAISE EXCEPTION 'SOLO_ADMIN' USING ERRCODE = 'OR012';
    END IF;
    RETURN QUERY
    SELECT b.codigo_verificacion, pl.anio_fiscal, c.nombres || ' ' || c.apellidos,
           fn_enmascarar_cui(c.cui_ultimos4), b.total, b.estado, b.fecha_emision,
           a.motivo, s.motivo
    FROM boleto b
    JOIN contribuyente c          ON c.id_contribuyente = b.id_contribuyente
    JOIN plazo_pago pl            ON pl.id_plazo = b.id_plazo
    LEFT JOIN boleto_anulacion a  ON a.id_boleto = b.id_boleto
    LEFT JOIN solicitud_anulacion s ON s.id_boleto = b.id_boleto AND s.estado = 'PENDIENTE'
    WHERE v_q = ''
       OR lower(b.codigo_verificacion) LIKE '%' || v_q || '%'
       OR lower(c.nombres || ' ' || c.apellidos) LIKE '%' || v_q || '%'
       OR c.cui_ultimos4 = v_q
    ORDER BY b.fecha_emision DESC
    LIMIT 200;
END $$;

-- GET /admin/bitacora  -> {fecha, usuario, accion, detalle}
CREATE FUNCTION fn_admin_bitacora(p_id_admin INT, p_limite INT DEFAULT 200)
RETURNS TABLE (fecha TIMESTAMP, usuario VARCHAR, accion TEXT, detalle TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ornato, public AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                   WHERE u.id_usuario = p_id_admin AND u.activo AND r.nombre = 'ADMIN') THEN
        RAISE EXCEPTION 'SOLO_ADMIN' USING ERRCODE = 'OR012';
    END IF;
    RETURN QUERY
    SELECT bi.fecha, bi.usuario_app,
           bi.operacion || ' ' || upper(bi.tabla),
           'Registro ' || bi.id_registro
    FROM bitacora bi
    ORDER BY bi.id_bitacora DESC
    LIMIT least(greatest(coalesce(p_limite, 200), 1), 1000);
END $$;


-- ---------------------------------------------------------------------
-- 7b. Verificacion publica: agrega el municipio que pinta verificar.html
-- ---------------------------------------------------------------------
DROP FUNCTION fn_verificar_boleto(TEXT);
CREATE FUNCTION fn_verificar_boleto(p_codigo TEXT)
RETURNS TABLE (serie CHAR(1), numero INT, anio SMALLINT, titular TEXT, cui_enmascarado TEXT,
               municipio VARCHAR, total NUMERIC, estado VARCHAR, fecha TIMESTAMP)
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT b.serie, b.numero, pl.anio_fiscal,
           fn_enmascarar_nombre(c.nombres || ' ' || c.apellidos),
           fn_enmascarar_cui(c.cui_ultimos4), m.nombre,
           b.total, b.estado, b.fecha_emision
    FROM boleto b
    JOIN contribuyente c ON c.id_contribuyente = b.id_contribuyente
    JOIN municipio m     ON m.id_municipio = c.id_municipio
    JOIN plazo_pago pl   ON pl.id_plazo = b.id_plazo
    WHERE b.codigo_verificacion = upper(trim(p_codigo));
$$;


-- ---------------------------------------------------------------------
-- 8. Privilegios: app_ornato solo EJECUTA funciones
-- ---------------------------------------------------------------------
-- Los procedimientos del flujo pasan a SECURITY DEFINER para que la
-- aplicacion no necesite escribir pago, boleto ni usuario directamente.
ALTER FUNCTION fn_crear_pago(INT, NUMERIC, TEXT, TIMESTAMP) SECURITY DEFINER;
ALTER PROCEDURE sp_emitir_boleto(INT, INT)                  SECURITY DEFINER;
ALTER PROCEDURE sp_procesar_notificacion(TEXT, TEXT, NUMERIC, TEXT, TEXT, INT) SECURITY DEFINER;
ALTER PROCEDURE sp_anular_boleto(INT, INT, TEXT)            SECURITY DEFINER;

-- La app ya no llama estas dos (aceptan fecha o id arbitrarios)
REVOKE EXECUTE ON FUNCTION fn_crear_pago(INT, NUMERIC, TEXT, TIMESTAMP) FROM app_ornato;
REVOKE EXECUTE ON FUNCTION fn_registrar_contribuyente(TEXT, TEXT, TEXT, DATE, INT, TEXT, TEXT, TEXT) FROM app_ornato;
REVOKE EXECUTE ON PROCEDURE sp_emitir_boleto(INT, INT) FROM app_ornato;

-- Sin escritura directa en tablas criticas
REVOKE INSERT, UPDATE ON usuario, contribuyente, cuenta_contribuyente, pago, boleto, boleto_anulacion FROM app_ornato;
GRANT  UPDATE (contrasena_hash)            ON usuario        TO app_ornato;   -- cambio de clave
GRANT  UPDATE (direccion, nit)             ON contribuyente  TO app_ornato;   -- editar perfil
-- contacto (telefono) conserva INSERT/UPDATE/DELETE

GRANT EXECUTE ON FUNCTION fn_registrar_cuenta(TEXT, TEXT, TEXT, TEXT, TEXT, DATE, INT, INT, TEXT, TEXT, TEXT),
                          fn_perfil(INT), fn_mis_boletos(INT), fn_mi_boleto(INT, TEXT),
                          fn_cotizar(INT, NUMERIC), fn_iniciar_pago(INT, NUMERIC, TEXT),
                          fn_estado_ultimo_pago(INT), fn_solicitar_anulacion(INT, TEXT, TEXT),
                          fn_reporte_recaudacion(INT, INT), fn_municipios(INT),
                          fn_admin_boletos(INT, TEXT), fn_admin_bitacora(INT, INT),
                          fn_verificar_boleto(TEXT) TO app_ornato;
GRANT EXECUTE ON PROCEDURE sp_resolver_solicitud(INT, INT, BOOLEAN) TO app_ornato;
GRANT SELECT ON solicitud_anulacion TO app_ornato;
