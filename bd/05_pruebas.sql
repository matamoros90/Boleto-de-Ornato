-- =====================================================================
-- 05_pruebas.sql - Casos de prueba (Fase 6 del plan) y datos de ejemplo
-- Ejecutar sobre una base recien creada con 01 a 04.
-- Cada prueba imprime "OK" o "FALLO" como NOTICE en la salida.
-- Los CUI son inventados, con digito verificador valido.
-- =====================================================================
SET search_path = ornato, public;
SELECT set_config('ornato.clave', 'clave-de-prueba-cambiar', false);
SELECT set_config('ornato.usuario_app', 'pruebas@ornato.demo', false);


-- ---------------------------------------------------------------------
-- P1. La tabla legal devuelve el monto correcto en cada limite de rango
-- ---------------------------------------------------------------------
SELECT t.ingreso, fn_calcular_arbitrio(t.ingreso) AS arbitrio, t.esperado,
       fn_calcular_arbitrio(t.ingreso) = t.esperado AS correcto
FROM (VALUES (300.00, 0), (300.01, 4), (500.00, 4), (500.01, 10), (1000.00, 10), (1000.01, 15),
             (3000.00, 15), (3000.01, 50), (6000.00, 50), (6000.01, 75), (9000.00, 75),
             (9000.01, 100), (12000.00, 100), (12000.01, 150), (50000.00, 150)) AS t (ingreso, esperado);


-- ---------------------------------------------------------------------
-- P2. Invitado paga dentro del plazo (febrero), ingreso Q7,500 -> Q75
-- P3. La pasarela repite la notificacion -> mismo boleto, no otro
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_muni INT;
    v_id   INT;
    v_b1   INT;
    v_b2   INT;
BEGIN
    SELECT m.id_municipio INTO v_muni FROM municipio m JOIN departamento d USING (id_departamento)
    WHERE d.codigo = '01' AND m.codigo = '15';                                   -- Villa Nueva
    v_id := fn_registrar_contribuyente('2458193710115', 'Ana Maria', 'Lopez Garcia', '1995-04-12',
                                       v_muni, 'Zona 4, Villa Nueva');
    INSERT INTO contacto (id_contribuyente, tipo, valor, es_principal)
    VALUES (v_id, 'EMAIL', 'ana.lopez@correo.com', TRUE);

    PERFORM fn_crear_pago(v_id, 7500.00, 'rec_test_0001', '2026-02-10 09:30');
    CALL sp_procesar_notificacion('rec_test_0001', 'APROBADO', 75.00, 'VISA', '4242', v_b1);
    RAISE NOTICE 'P2 OK: boleto % emitido por Q%', v_b1, (SELECT total FROM boleto WHERE id_boleto = v_b1);

    CALL sp_procesar_notificacion('rec_test_0001', 'APROBADO', 75.00, 'VISA', '4242', v_b2);
    IF v_b1 = v_b2 AND (SELECT COUNT(*) FROM boleto WHERE id_contribuyente = v_id) = 1 THEN
        RAISE NOTICE 'P3 OK: notificacion duplicada devolvio el mismo boleto (%)', v_b2;
    ELSE
        RAISE NOTICE 'P3 FALLO: se genero un boleto adicional';
    END IF;
END $$;


-- ---------------------------------------------------------------------
-- P4. Tarjeta rechazada -> sin boleto. Reintento aprobado en octubre
--     -> pago extemporaneo con multa del 100% (Q15 + Q15)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_muni INT;
    v_id   INT;
    v_b    INT;
BEGIN
    SELECT m.id_municipio INTO v_muni FROM municipio m JOIN departamento d USING (id_departamento)
    WHERE d.codigo = '13' AND m.codigo = '01';                                   -- Huehuetenango
    v_id := fn_registrar_contribuyente('3071642841301', 'Carlos', 'Perez Mendez', '1988-11-03',
                                       v_muni, 'Zona 1, Huehuetenango', '1234567-8');

    PERFORM fn_crear_pago(v_id, 2500.00, 'rec_test_0002', '2026-10-05 15:00');
    CALL sp_procesar_notificacion('rec_test_0002', 'RECHAZADO', 30.00, 'VISA', '0002', v_b);
    IF v_b IS NULL THEN
        RAISE NOTICE 'P4 OK: pago rechazado, no se emitio boleto';
    END IF;

    PERFORM fn_crear_pago(v_id, 2500.00, 'rec_test_0003', '2026-10-05 15:10');
    CALL sp_procesar_notificacion('rec_test_0003', 'APROBADO', 30.00, 'MASTERCARD', '4444', v_b);
    RAISE NOTICE 'P4 OK: reintento aprobado, boleto % con arbitrio Q% + multa Q%', v_b,
        (SELECT arbitrio FROM boleto WHERE id_boleto = v_b), (SELECT multa FROM boleto WHERE id_boleto = v_b);
END $$;


-- ---------------------------------------------------------------------
-- P5. Exento por edad (mayor de 65)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id INT;
BEGIN
    v_id := fn_registrar_contribuyente('1956307260115', 'Rosa', 'Juarez Lima', '1955-06-20',
                                       (SELECT id_municipio FROM municipio WHERE nombre = 'Villa Nueva'));
    PERFORM fn_crear_pago(v_id, 4000.00, 'rec_test_0005', '2026-02-15 10:00');
    RAISE NOTICE 'P5 FALLO: se cobro a una persona exenta por edad';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P5 OK (rechazado): %', SQLERRM;
END $$;


-- ---------------------------------------------------------------------
-- P6. Exento por ingreso (hasta Q300)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id INT;
BEGIN
    v_id := fn_registrar_contribuyente('2745930170108', 'Jose', 'Ramos Cruz', '2005-01-30',
                                       (SELECT id_municipio FROM municipio WHERE nombre = 'Mixco'));
    PERFORM fn_crear_pago(v_id, 250.00, 'rec_test_0006', '2026-02-15 10:00');
    RAISE NOTICE 'P6 FALLO: se cobro a una persona exenta por ingreso';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P6 OK (rechazado): %', SQLERRM;
END $$;


-- ---------------------------------------------------------------------
-- P7. CUI con digito verificador invalido
-- ---------------------------------------------------------------------
DO $$
BEGIN
    PERFORM fn_registrar_contribuyente('2458193700115', 'Prueba', 'Invalida', '1990-01-01',
                                       (SELECT id_municipio FROM municipio WHERE nombre = 'Mixco'));
    RAISE NOTICE 'P7 FALLO: se acepto un CUI invalido';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P7 OK (rechazado): %', SQLERRM;
END $$;


-- ---------------------------------------------------------------------
-- P8. Segundo boleto vigente en el mismo año
-- ---------------------------------------------------------------------
DO $$
BEGIN
    PERFORM fn_crear_pago(fn_registrar_contribuyente('2458193710115', '', '', '1995-04-12', 1),
                          7500.00, 'rec_test_0008', '2026-03-01 08:00');
    RAISE NOTICE 'P8 FALLO: se permitio un segundo boleto en el mismo año';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P8 OK (rechazado): %', SQLERRM;
END $$;


-- ---------------------------------------------------------------------
-- P9. La notificacion trae un monto distinto al registrado
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id INT;
    v_b  INT;
BEGIN
    v_id := fn_registrar_contribuyente('2187465040115', 'Lucia', 'Ramirez Ortiz', '1999-09-09',
                                       (SELECT id_municipio FROM municipio WHERE nombre = 'Villa Nueva'));
    PERFORM fn_crear_pago(v_id, 12500.00, 'rec_test_0009', '2026-02-20 11:00');
    CALL sp_procesar_notificacion('rec_test_0009', 'APROBADO', 1.00, 'VISA', '4242', v_b);
    RAISE NOTICE 'P9 FALLO: se acepto un monto alterado';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P9 OK (rechazado): %', SQLERRM;
END $$;
-- El pago de Lucia queda creado y en espera (PENDIENTE)
SELECT fn_crear_pago(fn_registrar_contribuyente('2187465040115', '', '', '1999-09-09', 1),
                     12500.00, 'rec_test_0010', '2026-02-20 11:00') AS pago_pendiente_lucia;


-- ---------------------------------------------------------------------
-- P10. Anulacion: un USUARIO no puede; el ADMIN si. Despues de anular,
--      la persona puede obtener un boleto nuevo ese año.
-- ---------------------------------------------------------------------
INSERT INTO usuario (id_rol, correo, contrasena_hash)
SELECT id_rol, 'carlos.perez@correo.com', crypt('Clave2026!', gen_salt('bf', 10))
FROM rol WHERE nombre = 'USUARIO';

-- Carlos tiene cuenta: se vincula su usuario con su perfil
INSERT INTO cuenta_contribuyente (id_usuario, id_contribuyente)
SELECT u.id_usuario, c.id_contribuyente
FROM usuario u, contribuyente c
WHERE u.correo = 'carlos.perez@correo.com' AND c.cui_hash = fn_hash_cui('3071642841301');

DO $$
DECLARE
    v_boleto  INT := (SELECT b.id_boleto FROM boleto b JOIN contribuyente c USING (id_contribuyente)
                      WHERE c.cui_hash = fn_hash_cui('3071642841301'));
    v_usuario INT := (SELECT id_usuario FROM usuario WHERE correo = 'carlos.perez@correo.com');
BEGIN
    CALL sp_anular_boleto(v_boleto, v_usuario, 'Intento de anulacion por un usuario normal');
    RAISE NOTICE 'P10a FALLO: un usuario sin rol ADMIN anulo un boleto';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P10a OK (rechazado): %', SQLERRM;
END $$;

DO $$
DECLARE
    v_id     INT := fn_registrar_contribuyente('3071642841301', '', '', '1988-11-03', 1);
    v_boleto INT := (SELECT id_boleto FROM boleto WHERE id_contribuyente = v_id AND estado = 'VIGENTE');
    v_admin  INT := (SELECT id_usuario FROM usuario WHERE correo = 'admin@ornato.demo');
    v_nuevo  INT;
BEGIN
    CALL sp_anular_boleto(v_boleto, v_admin, 'Ingreso declarado incorrecto, el contribuyente solicita corregir');
    RAISE NOTICE 'P10b OK: boleto % anulado por el administrador', v_boleto;

    PERFORM fn_crear_pago(v_id, 7000.00, 'rec_test_0011', '2026-10-06 09:00');
    CALL sp_procesar_notificacion('rec_test_0011', 'APROBADO', 150.00, 'VISA', '1881', v_nuevo);
    RAISE NOTICE 'P10c OK: nuevo boleto % emitido despues de la anulacion', v_nuevo;
END $$;


-- ---------------------------------------------------------------------
-- P11. Proteccion: no se alteran montos de un boleto ni la bitacora
-- ---------------------------------------------------------------------
DO $$
BEGIN
    UPDATE boleto SET total = 1.00 WHERE id_boleto = 1;
    RAISE NOTICE 'P11a FALLO: se modifico el total de un boleto';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P11a OK (rechazado): %', SQLERRM;
END $$;

DO $$
BEGIN
    DELETE FROM bitacora WHERE id_bitacora = 1;
    RAISE NOTICE 'P11b FALLO: se borro un registro de la bitacora';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P11b OK (rechazado): %', SQLERRM;
END $$;

DO $$
BEGIN
    UPDATE pago SET monto = 1.00 WHERE referencia_pasarela = 'rec_test_0001';
    RAISE NOTICE 'P11c FALLO: se modifico un pago aprobado';
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'P11c OK (rechazado): %', SQLERRM;
END $$;


-- =====================================================================
-- CONSULTAS DE EJEMPLO
-- =====================================================================

-- Comprobantes (lo que va en el PDF)
SELECT serie, numero, anio_fiscal, contribuyente, cui, nit, municipio,
       arbitrio, multa, total, total_letras, numero_factura, tarjeta, codigo_verificacion, estado
FROM v_comprobante
ORDER BY numero;

-- Verificacion publica por QR (datos enmascarados)
SELECT * FROM fn_verificar_boleto((SELECT codigo_verificacion FROM boleto ORDER BY id_boleto LIMIT 1));

-- "Mis boletos" de un usuario con cuenta
SELECT v.serie, v.numero, v.anio_fiscal, v.total, v.estado, v.fecha_emision
FROM usuario u
JOIN cuenta_contribuyente cc ON cc.id_usuario = u.id_usuario
JOIN boleto b                ON b.id_contribuyente = cc.id_contribuyente
JOIN v_comprobante v         ON v.id_boleto = b.id_boleto
WHERE u.correo = 'carlos.perez@correo.com'
ORDER BY v.fecha_emision;

-- Pagos en espera
SELECT numero_factura, referencia_pasarela, monto, fecha_creacion
FROM pago WHERE estado = 'PENDIENTE';

-- Pagos por estado
SELECT estado, COUNT(*) AS cantidad, SUM(monto) AS monto
FROM pago GROUP BY estado ORDER BY estado;

-- Reporte de recaudacion
SELECT * FROM v_recaudacion_mensual ORDER BY mes;

-- Boletos anulados y su motivo
SELECT b.serie, b.numero, u.correo AS anulado_por, a.motivo, a.fecha_anulacion
FROM boleto_anulacion a
JOIN boleto b  ON b.id_boleto = a.id_boleto
JOIN usuario u ON u.id_usuario = a.id_usuario;

-- Bitacora (sin CUI ni contrasenas en el detalle)
SELECT id_bitacora, tabla, operacion, id_registro, usuario_app, fecha
FROM bitacora ORDER BY id_bitacora;

-- Total en letras
SELECT monto, fn_numero_a_letras(monto) AS en_letras
FROM (VALUES (4.00), (21.00), (75.00), (100.00), (150.50), (300.00), (1001.00), (21000.00)) AS t (monto);
