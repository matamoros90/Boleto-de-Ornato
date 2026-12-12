-- =====================================================================
-- 02_funciones.sql - Logica almacenada (PL/pgSQL), disparadores y vistas
-- Ejecutar despues de 01_ddl.sql
--
-- La clave de cifrado NO vive en la base de datos. La aplicacion la
-- toma de su archivo .env y la envia al abrir cada conexion:
--     SELECT set_config('ornato.clave', '<clave>', false);
-- Opcional, para la bitacora:
--     SELECT set_config('ornato.usuario_app', '<correo del usuario>', false);
-- =====================================================================
SET search_path = ornato, public;


-- =====================================================================
-- 1. CIFRADO Y ENMASCARAMIENTO DEL CUI
-- =====================================================================
CREATE FUNCTION fn_clave() RETURNS TEXT
LANGUAGE plpgsql STABLE SET search_path = ornato, public AS $$
DECLARE
    v_clave TEXT := current_setting('ornato.clave', true);
BEGIN
    IF v_clave IS NULL OR v_clave = '' THEN
        RAISE EXCEPTION 'Falta la clave de cifrado. Ejecute: SELECT set_config(''ornato.clave'', ''<clave>'', false);';
    END IF;
    RETURN v_clave;
END $$;

-- Huella para buscar sin descifrar (HMAC-SHA256 con la clave)
CREATE FUNCTION fn_hash_cui(p_cui TEXT) RETURNS CHAR(64)
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT encode(hmac(p_cui, fn_clave(), 'sha256'), 'hex');
$$;

CREATE FUNCTION fn_cifrar_cui(p_cui TEXT) RETURNS BYTEA
LANGUAGE sql VOLATILE SET search_path = ornato, public AS $$
    SELECT pgp_sym_encrypt(p_cui, fn_clave());
$$;

-- Solo para el DBA. 04_roles.sql le quita el permiso a la aplicacion.
CREATE FUNCTION fn_descifrar_cui(p_cui_cifrado BYTEA) RETURNS TEXT
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT pgp_sym_decrypt(p_cui_cifrado, fn_clave());
$$;

-- '0115' -> '**** ***** 0115'
CREATE FUNCTION fn_enmascarar_cui(p_ultimos4 TEXT) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT '**** ***** ' || p_ultimos4;
$$;

-- 'ANA MARIA LOPEZ' -> 'A** M**** L****'
CREATE FUNCTION fn_enmascarar_nombre(p_nombre TEXT) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT string_agg(left(palabra, 1) || repeat('*', length(palabra) - 1), ' ')
    FROM regexp_split_to_table(trim(p_nombre), '\s+') AS palabra;
$$;


-- =====================================================================
-- 2. VALIDACIONES Y CALCULOS (Decreto 121-96)
-- =====================================================================

-- CUI: 8 digitos + 1 verificador + 2 departamento + 2 municipio.
-- El verificador es (d1*2 + d2*3 + ... + d8*9) mod 11.
CREATE FUNCTION fn_validar_cui(p_cui TEXT) RETURNS BOOLEAN
LANGUAGE plpgsql STABLE SET search_path = ornato, public AS $$
DECLARE
    v_suma INT := 0;
BEGIN
    IF p_cui IS NULL OR p_cui !~ '^[0-9]{13}$' THEN
        RETURN FALSE;
    END IF;
    FOR i IN 1..8 LOOP
        v_suma := v_suma + substr(p_cui, i, 1)::INT * (i + 1);
    END LOOP;
    IF v_suma % 11 <> substr(p_cui, 9, 1)::INT THEN
        RETURN FALSE;
    END IF;
    -- El municipio debe existir dentro del departamento indicado
    RETURN EXISTS (
        SELECT 1 FROM departamento
        WHERE codigo = substr(p_cui, 10, 2)
          AND substr(p_cui, 12, 2)::INT BETWEEN 1 AND cantidad_municipios);
END $$;

CREATE FUNCTION fn_edad(p_fecha_nacimiento DATE, p_fecha DATE DEFAULT CURRENT_DATE) RETURNS INT
LANGUAGE sql IMMUTABLE AS $$
    SELECT EXTRACT(YEAR FROM age(p_fecha, p_fecha_nacimiento))::INT;
$$;

-- Art. 9: monto segun el ingreso mensual. 0 = no hay rango (hasta Q300).
CREATE FUNCTION fn_calcular_arbitrio(p_ingreso NUMERIC) RETURNS NUMERIC
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT COALESCE(
        (SELECT arbitrio FROM tarifa_ornato WHERE p_ingreso BETWEEN ingreso_min AND ingreso_max),
        0);
$$;

-- Art. 5: multa del 100% si se paga despues de la fecha limite del año.
CREATE FUNCTION fn_calcular_multa(p_arbitrio NUMERIC, p_id_plazo SMALLINT, p_fecha_pago TIMESTAMP)
RETURNS NUMERIC
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT CASE WHEN p_fecha_pago::DATE > fecha_limite THEN p_arbitrio ELSE 0 END
    FROM plazo_pago WHERE id_plazo = p_id_plazo;
$$;

-- Art. 13: devuelve el motivo si la persona esta exenta, o NULL si debe pagar.
CREATE FUNCTION fn_motivo_exencion(p_id_contribuyente INT, p_ingreso NUMERIC, p_fecha DATE DEFAULT CURRENT_DATE)
RETURNS TEXT
LANGUAGE plpgsql STABLE SET search_path = ornato, public AS $$
DECLARE
    v_c contribuyente%ROWTYPE;
BEGIN
    SELECT * INTO v_c FROM contribuyente WHERE id_contribuyente = p_id_contribuyente;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el contribuyente %', p_id_contribuyente;
    END IF;
    IF fn_edad(v_c.fecha_nacimiento, p_fecha) > 65 THEN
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

-- 0 a 999 en letras (auxiliar de fn_numero_a_letras)
CREATE FUNCTION fn_letras_999(p_n INT) RETURNS TEXT
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_unidades TEXT[] := ARRAY['UNO','DOS','TRES','CUATRO','CINCO','SEIS','SIETE','OCHO','NUEVE','DIEZ',
        'ONCE','DOCE','TRECE','CATORCE','QUINCE','DIECISÉIS','DIECISIETE','DIECIOCHO','DIECINUEVE','VEINTE',
        'VEINTIUNO','VEINTIDÓS','VEINTITRÉS','VEINTICUATRO','VEINTICINCO','VEINTISÉIS','VEINTISIETE',
        'VEINTIOCHO','VEINTINUEVE'];
    v_decenas  TEXT[] := ARRAY['','','TREINTA','CUARENTA','CINCUENTA','SESENTA','SETENTA','OCHENTA','NOVENTA'];
    v_centenas TEXT[] := ARRAY['CIENTO','DOSCIENTOS','TRESCIENTOS','CUATROCIENTOS','QUINIENTOS',
        'SEISCIENTOS','SETECIENTOS','OCHOCIENTOS','NOVECIENTOS'];
    v_c INT := p_n / 100;
    v_r INT := p_n % 100;
    v_txt TEXT;
BEGIN
    IF p_n = 100 THEN
        RETURN 'CIEN';
    END IF;
    IF v_c > 0 THEN
        v_txt := v_centenas[v_c];
    END IF;
    IF v_r BETWEEN 1 AND 29 THEN
        v_txt := concat_ws(' ', v_txt, v_unidades[v_r]);
    ELSIF v_r >= 30 THEN
        v_txt := concat_ws(' ', v_txt, v_decenas[v_r / 10]);
        IF v_r % 10 > 0 THEN
            v_txt := v_txt || ' Y ' || v_unidades[v_r % 10];
        END IF;
    END IF;
    RETURN COALESCE(v_txt, '');
END $$;

-- 75.00 -> 'SETENTA Y CINCO QUETZALES CON 00/100'
CREATE FUNCTION fn_numero_a_letras(p_monto NUMERIC) RETURNS TEXT
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_entero    BIGINT := trunc(p_monto);
    v_centavos  INT    := round((p_monto - trunc(p_monto)) * 100);
    v_millones  INT    := v_entero / 1000000;
    v_miles     INT    := (v_entero / 1000) % 1000;
    v_resto     INT    := v_entero % 1000;
    v_txt       TEXT;
BEGIN
    IF v_millones = 1 THEN
        v_txt := 'UN MILLÓN';
    ELSIF v_millones > 1 THEN
        v_txt := regexp_replace(regexp_replace(fn_letras_999(v_millones), 'VEINTIUNO$', 'VEINTIÚN'), 'UNO$', 'UN') || ' MILLONES';
    END IF;
    IF v_miles = 1 THEN
        v_txt := concat_ws(' ', v_txt, 'MIL');
    ELSIF v_miles > 1 THEN
        v_txt := concat_ws(' ', v_txt,
            regexp_replace(regexp_replace(fn_letras_999(v_miles), 'VEINTIUNO$', 'VEINTIÚN'), 'UNO$', 'UN') || ' MIL');
    END IF;
    IF v_resto > 0 THEN
        v_txt := concat_ws(' ', v_txt, fn_letras_999(v_resto));
    END IF;
    IF v_entero = 0 THEN
        v_txt := 'CERO';
    END IF;

    -- "veintiun quetzales", "un quetzal"
    v_txt := regexp_replace(regexp_replace(v_txt, 'VEINTIUNO$', 'VEINTIÚN'), 'UNO$', 'UN');
    IF v_millones > 0 AND v_miles = 0 AND v_resto = 0 THEN
        v_txt := v_txt || ' DE';
    END IF;
    RETURN v_txt || CASE WHEN v_entero = 1 THEN ' QUETZAL' ELSE ' QUETZALES' END
                 || ' CON ' || lpad(v_centavos::TEXT, 2, '0') || '/100';
END $$;


-- =====================================================================
-- 3. OPERACIONES DEL FLUJO
-- =====================================================================

-- Registra al contribuyente. Si el CUI ya existe devuelve su id y NO
-- modifica ni revela los datos de ese registro (caso del invitado que
-- usa un CUI que ya tiene cuenta).
CREATE FUNCTION fn_registrar_contribuyente(
    p_cui              TEXT,
    p_nombres          TEXT,
    p_apellidos        TEXT,
    p_fecha_nacimiento DATE,
    p_id_municipio     INT,
    p_direccion        TEXT DEFAULT 'CIUDAD',
    p_nit              TEXT DEFAULT 'CF',
    p_tipo_exencion    TEXT DEFAULT 'NINGUNA'
) RETURNS INT
LANGUAGE plpgsql SET search_path = ornato, public AS $$
DECLARE
    v_hash CHAR(64);
    v_id   INT;
BEGIN
    IF NOT fn_validar_cui(p_cui) THEN
        RAISE EXCEPTION 'CUI invalido (longitud, digito verificador o municipio)';
    END IF;
    v_hash := fn_hash_cui(p_cui);

    SELECT id_contribuyente INTO v_id FROM contribuyente WHERE cui_hash = v_hash;
    IF FOUND THEN
        RETURN v_id;
    END IF;

    INSERT INTO contribuyente (id_municipio, cui_cifrado, cui_hash, cui_ultimos4, nombres, apellidos,
                               fecha_nacimiento, direccion, nit, tipo_exencion)
    VALUES (p_id_municipio, fn_cifrar_cui(p_cui), v_hash, right(p_cui, 4),
            upper(trim(p_nombres)), upper(trim(p_apellidos)), p_fecha_nacimiento,
            upper(trim(p_direccion)), upper(trim(p_nit)), p_tipo_exencion)
    RETURNING id_contribuyente INTO v_id;
    RETURN v_id;
END $$;

-- Paso 1 del pago: registra el cobro en PENDIENTE con el monto calculado.
-- p_fecha existe para poder probar fechas dentro y fuera del plazo.
CREATE FUNCTION fn_crear_pago(
    p_id_contribuyente    INT,
    p_ingreso_declarado   NUMERIC,
    p_referencia_pasarela TEXT,
    p_fecha               TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) RETURNS INT
LANGUAGE plpgsql SET search_path = ornato, public AS $$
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

    IF EXISTS (SELECT 1 FROM boleto WHERE id_contribuyente = p_id_contribuyente
                                      AND id_plazo = v_id_plazo AND estado = 'VIGENTE') THEN
        RAISE EXCEPTION 'El contribuyente ya tiene un boleto vigente para este año';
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

-- Comprueba que el pago este APROBADO, calcula los montos e inserta el
-- boleto. Si ya existe boleto para ese pago, devuelve el mismo (no duplica).
CREATE PROCEDURE sp_emitir_boleto(IN p_id_pago INT, INOUT p_id_boleto INT DEFAULT NULL)
LANGUAGE plpgsql SET search_path = ornato, public AS $$
DECLARE
    v_pago      pago%ROWTYPE;
    v_id_tarifa SMALLINT;
    v_arbitrio  NUMERIC;
    v_multa     NUMERIC;
BEGIN
    SELECT * INTO v_pago FROM pago WHERE id_pago = p_id_pago FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el pago %', p_id_pago;
    END IF;

    SELECT id_boleto INTO p_id_boleto FROM boleto WHERE id_pago = p_id_pago;
    IF FOUND THEN
        RETURN;                                     -- notificacion duplicada
    END IF;

    IF v_pago.estado <> 'APROBADO' THEN
        RAISE EXCEPTION 'El pago % no esta aprobado (estado: %)', p_id_pago, v_pago.estado;
    END IF;

    SELECT id_tarifa, arbitrio INTO v_id_tarifa, v_arbitrio
    FROM tarifa_ornato WHERE v_pago.ingreso_declarado BETWEEN ingreso_min AND ingreso_max;
    IF v_id_tarifa IS NULL THEN
        RAISE EXCEPTION 'El ingreso declarado (Q%) no tiene tarifa: contribuyente exento', v_pago.ingreso_declarado;
    END IF;
    v_multa := fn_calcular_multa(v_arbitrio, v_pago.id_plazo, v_pago.fecha_creacion);

    IF v_arbitrio + v_multa <> v_pago.monto THEN
        RAISE EXCEPTION 'El monto cobrado (Q%) no coincide con el calculado (Q%)', v_pago.monto, v_arbitrio + v_multa;
    END IF;

    BEGIN
        INSERT INTO boleto (id_pago, id_contribuyente, id_plazo, id_tarifa, arbitrio, multa, total)
        VALUES (v_pago.id_pago, v_pago.id_contribuyente, v_pago.id_plazo, v_id_tarifa,
                v_arbitrio, v_multa, v_arbitrio + v_multa)
        RETURNING id_boleto INTO p_id_boleto;
    EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'El contribuyente ya tiene un boleto vigente para este año. El pago % requiere reembolso.', p_id_pago;
    END;
END $$;

-- Notificacion (webhook) de la pasarela. La aplicacion la llama DESPUES
-- de verificar la firma. Comprueba monto, actualiza el estado y, si fue
-- aprobado, emite el boleto. Es segura ante notificaciones repetidas.
CREATE PROCEDURE sp_procesar_notificacion(
    IN    p_referencia_pasarela TEXT,
    IN    p_estado              TEXT,
    IN    p_monto               NUMERIC,
    IN    p_marca_tarjeta       TEXT,
    IN    p_ultimos4            TEXT,
    INOUT p_id_boleto           INT DEFAULT NULL
)
LANGUAGE plpgsql SET search_path = ornato, public AS $$
DECLARE
    v_pago pago%ROWTYPE;
BEGIN
    IF p_estado NOT IN ('APROBADO', 'RECHAZADO') THEN
        RAISE EXCEPTION 'Estado no valido: %', p_estado;
    END IF;

    SELECT * INTO v_pago FROM pago WHERE referencia_pasarela = p_referencia_pasarela FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe un pago con la referencia %', p_referencia_pasarela;
    END IF;
    IF p_monto <> v_pago.monto THEN
        RAISE EXCEPTION 'El monto notificado (Q%) no coincide con el registrado (Q%)', p_monto, v_pago.monto;
    END IF;

    IF v_pago.estado = 'PENDIENTE' THEN
        UPDATE pago
           SET estado = p_estado, marca_tarjeta = upper(p_marca_tarjeta), ultimos4_tarjeta = p_ultimos4,
               fecha_actualizacion = CURRENT_TIMESTAMP
         WHERE id_pago = v_pago.id_pago;
    ELSIF v_pago.estado <> p_estado THEN
        RAISE EXCEPTION 'Notificacion contradictoria: el pago ya estaba %', v_pago.estado;
    END IF;

    IF p_estado = 'APROBADO' THEN
        CALL sp_emitir_boleto(v_pago.id_pago, p_id_boleto);
    ELSE
        p_id_boleto := NULL;
    END IF;
END $$;

-- Anulacion de un boleto (solo ADMIN, con motivo)
CREATE PROCEDURE sp_anular_boleto(p_id_boleto INT, p_id_usuario INT, p_motivo TEXT)
LANGUAGE plpgsql SET search_path = ornato, public AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                   WHERE u.id_usuario = p_id_usuario AND u.activo AND r.nombre = 'ADMIN') THEN
        RAISE EXCEPTION 'Solo un administrador activo puede anular boletos';
    END IF;

    UPDATE boleto SET estado = 'ANULADO'
     WHERE id_boleto = p_id_boleto AND estado = 'VIGENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El boleto % no existe o ya esta anulado', p_id_boleto;
    END IF;

    INSERT INTO boleto_anulacion (id_boleto, id_usuario, motivo)
    VALUES (p_id_boleto, p_id_usuario, trim(p_motivo));
END $$;

-- Consulta publica por codigo QR (datos personales enmascarados)
CREATE FUNCTION fn_verificar_boleto(p_codigo TEXT)
RETURNS TABLE (serie CHAR(1), numero INT, anio_fiscal SMALLINT, contribuyente TEXT, cui TEXT,
               total NUMERIC, estado VARCHAR, fecha_emision TIMESTAMP)
LANGUAGE sql STABLE SET search_path = ornato, public AS $$
    SELECT b.serie, b.numero, pl.anio_fiscal,
           fn_enmascarar_nombre(c.nombres || ' ' || c.apellidos),
           fn_enmascarar_cui(c.cui_ultimos4),
           b.total, b.estado, b.fecha_emision
    FROM boleto b
    JOIN contribuyente c ON c.id_contribuyente = b.id_contribuyente
    JOIN plazo_pago pl   ON pl.id_plazo = b.id_plazo
    WHERE b.codigo_verificacion = upper(trim(p_codigo));
$$;


-- =====================================================================
-- 4. DISPARADORES
-- =====================================================================

-- La bitacora no se modifica, no se borra y no se vacia
CREATE FUNCTION fn_tg_bitacora_inmutable() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'La bitacora no se puede modificar ni eliminar';
END $$;

CREATE TRIGGER tg_bitacora_inmutable BEFORE UPDATE OR DELETE ON bitacora
FOR EACH ROW EXECUTE FUNCTION fn_tg_bitacora_inmutable();
CREATE TRIGGER tg_bitacora_no_truncar BEFORE TRUNCATE ON bitacora
FOR EACH STATEMENT EXECUTE FUNCTION fn_tg_bitacora_inmutable();

-- Los montos de un boleto emitido no se alteran. Lo unico permitido es
-- pasar de VIGENTE a ANULADO. Tampoco se puede borrar.
CREATE FUNCTION fn_tg_proteger_boleto() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Los boletos no se eliminan; use sp_anular_boleto';
    END IF;
    IF (to_jsonb(NEW) - 'estado') <> (to_jsonb(OLD) - 'estado') THEN
        RAISE EXCEPTION 'Los datos de un boleto emitido no se pueden modificar';
    END IF;
    IF NOT (OLD.estado = 'VIGENTE' AND NEW.estado = 'ANULADO') THEN
        RAISE EXCEPTION 'Cambio de estado no permitido: % -> %', OLD.estado, NEW.estado;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_proteger_boleto BEFORE UPDATE OR DELETE ON boleto
FOR EACH ROW EXECUTE FUNCTION fn_tg_proteger_boleto();

-- Un pago solo cambia una vez (PENDIENTE -> APROBADO/RECHAZADO) y solo
-- en sus columnas de resultado. No se borra.
CREATE FUNCTION fn_tg_proteger_pago() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_editables TEXT[] := ARRAY['estado', 'marca_tarjeta', 'ultimos4_tarjeta', 'fecha_actualizacion'];
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Los pagos no se eliminan';
    END IF;
    IF OLD.estado <> 'PENDIENTE' THEN
        RAISE EXCEPTION 'El pago % ya fue % y no se puede modificar', OLD.id_pago, OLD.estado;
    END IF;
    IF (to_jsonb(NEW) - v_editables) <> (to_jsonb(OLD) - v_editables) THEN
        RAISE EXCEPTION 'Solo se puede actualizar el resultado del pago (estado y tarjeta)';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_proteger_pago BEFORE UPDATE OR DELETE ON pago
FOR EACH ROW EXECUTE FUNCTION fn_tg_proteger_pago();

-- Auditoria: guarda cada cambio en la bitacora sin datos sensibles.
-- SECURITY DEFINER: la aplicacion no tiene permiso de escribir en la
-- bitacora; solo este disparador puede hacerlo.
CREATE FUNCTION fn_tg_auditar() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ornato, pg_temp AS $$
DECLARE
    v_ocultar TEXT[] := ARRAY['cui_cifrado', 'cui_hash', 'contrasena_hash'];
    v_fila    JSONB;
    v_detalle JSONB;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_fila    := to_jsonb(OLD) - v_ocultar;
        v_detalle := v_fila;
    ELSIF TG_OP = 'UPDATE' THEN
        v_fila    := to_jsonb(NEW) - v_ocultar;
        v_detalle := jsonb_build_object('anterior', to_jsonb(OLD) - v_ocultar, 'nuevo', v_fila);
    ELSE
        v_fila    := to_jsonb(NEW) - v_ocultar;
        v_detalle := v_fila;
    END IF;

    INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
    VALUES (TG_TABLE_NAME, TG_OP, (v_fila ->> TG_ARGV[0])::INT, v_detalle);
    RETURN NULL;
END $$;

CREATE TRIGGER tg_auditar_usuario AFTER INSERT OR UPDATE OR DELETE ON usuario
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_usuario');
CREATE TRIGGER tg_auditar_contribuyente AFTER INSERT OR UPDATE OR DELETE ON contribuyente
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_contribuyente');
CREATE TRIGGER tg_auditar_cuenta AFTER INSERT OR UPDATE OR DELETE ON cuenta_contribuyente
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_cuenta_contribuyente');
CREATE TRIGGER tg_auditar_pago AFTER INSERT OR UPDATE ON pago
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_pago');
CREATE TRIGGER tg_auditar_boleto AFTER INSERT OR UPDATE ON boleto
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_boleto');
CREATE TRIGGER tg_auditar_anulacion AFTER INSERT ON boleto_anulacion
FOR EACH ROW EXECUTE FUNCTION fn_tg_auditar('id_boleto_anulacion');


-- =====================================================================
-- 5. VISTAS
-- =====================================================================

-- Datos que necesita el comprobante PDF (CUI enmascarado, total en letras)
CREATE VIEW v_comprobante AS
SELECT b.id_boleto, b.serie, b.numero, pl.anio_fiscal,
       c.nombres || ' ' || c.apellidos            AS contribuyente,
       fn_enmascarar_cui(c.cui_ultimos4)          AS cui,
       c.nit, c.direccion,
       m.nombre || ', ' || d.nombre               AS municipio,
       b.concepto, b.arbitrio, b.multa, b.total,
       fn_numero_a_letras(b.total)                AS total_letras,
       p.numero_factura,
       p.marca_tarjeta || ' **** ' || p.ultimos4_tarjeta AS tarjeta,
       b.codigo_verificacion, b.estado, b.fecha_emision
FROM boleto b
JOIN pago p          ON p.id_pago = b.id_pago
JOIN contribuyente c ON c.id_contribuyente = b.id_contribuyente
JOIN municipio m     ON m.id_municipio = c.id_municipio
JOIN departamento d  ON d.id_departamento = m.id_departamento
JOIN plazo_pago pl   ON pl.id_plazo = b.id_plazo;

-- Recaudacion por mes (solo boletos vigentes)
CREATE VIEW v_recaudacion_mensual AS
SELECT pl.anio_fiscal,
       to_char(b.fecha_emision, 'YYYY-MM') AS mes,
       COUNT(*)                            AS boletos,
       SUM(b.arbitrio)                     AS arbitrios,
       SUM(b.multa)                        AS multas,
       SUM(b.total)                        AS total
FROM boleto b
JOIN plazo_pago pl ON pl.id_plazo = b.id_plazo
WHERE b.estado = 'VIGENTE'
GROUP BY pl.anio_fiscal, to_char(b.fecha_emision, 'YYYY-MM');
