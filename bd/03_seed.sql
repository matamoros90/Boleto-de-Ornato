-- =====================================================================
-- 03_seed.sql - Datos de carga inicial
-- Ejecutar despues de 02_funciones.sql
-- =====================================================================
SET search_path = ornato, public;

-- ---------------------------------------------------------------------
-- Roles de acceso
-- ---------------------------------------------------------------------
INSERT INTO rol (nombre, descripcion) VALUES
('ADMIN',   'Administrador: busqueda, anulacion, reportes y bitacora'),
('USUARIO', 'Contribuyente con cuenta registrada');

-- ---------------------------------------------------------------------
-- Departamentos (codigo INE) y cantidad de municipios de cada uno.
-- cantidad_municipios la usa fn_validar_cui. Total: 340 municipios.
-- ---------------------------------------------------------------------
INSERT INTO departamento (codigo, nombre, cantidad_municipios) VALUES
('01', 'Guatemala',      17),
('02', 'El Progreso',     8),
('03', 'Sacatepéquez',   16),
('04', 'Chimaltenango',  16),
('05', 'Escuintla',      14),
('06', 'Santa Rosa',     14),
('07', 'Sololá',         19),
('08', 'Totonicapán',     8),
('09', 'Quetzaltenango', 24),
('10', 'Suchitepéquez',  21),
('11', 'Retalhuleu',      9),
('12', 'San Marcos',     30),
('13', 'Huehuetenango',  33),
('14', 'Quiché',         21),
('15', 'Baja Verapaz',    8),
('16', 'Alta Verapaz',   17),
('17', 'Petén',          14),
('18', 'Izabal',          5),
('19', 'Zacapa',         11),
('20', 'Chiquimula',     11),
('21', 'Jalapa',          7),
('22', 'Jutiapa',        17);

-- ---------------------------------------------------------------------
-- Municipios (codigo INE dentro del departamento)
-- Cargados: los 17 del departamento de Guatemala y la cabecera de
-- Huehuetenango. PENDIENTE: completar con el listado oficial del INE.
-- ---------------------------------------------------------------------
INSERT INTO municipio (id_departamento, codigo, nombre)
SELECT d.id_departamento, m.codigo, m.nombre
FROM departamento d
JOIN (VALUES
    ('01', '01', 'Guatemala'),
    ('01', '02', 'Santa Catarina Pinula'),
    ('01', '03', 'San José Pinula'),
    ('01', '04', 'San José del Golfo'),
    ('01', '05', 'Palencia'),
    ('01', '06', 'Chinautla'),
    ('01', '07', 'San Pedro Ayampuc'),
    ('01', '08', 'Mixco'),
    ('01', '09', 'San Pedro Sacatepéquez'),
    ('01', '10', 'San Juan Sacatepéquez'),
    ('01', '11', 'San Raymundo'),
    ('01', '12', 'Chuarrancho'),
    ('01', '13', 'Fraijanes'),
    ('01', '14', 'Amatitlán'),
    ('01', '15', 'Villa Nueva'),
    ('01', '16', 'Villa Canales'),
    ('01', '17', 'San Miguel Petapa'),
    ('13', '01', 'Huehuetenango')
) AS m (cod_depto, codigo, nombre) ON m.cod_depto = d.codigo;

-- ---------------------------------------------------------------------
-- Tabla legal (Decreto 121-96, art. 9)
-- ---------------------------------------------------------------------
INSERT INTO tarifa_ornato (ingreso_min, ingreso_max, arbitrio) VALUES
(   300.01,   500.00,   4.00),
(   500.01,  1000.00,  10.00),
(  1000.01,  3000.00,  15.00),
(  3000.01,  6000.00,  50.00),
(  6000.01,  9000.00,  75.00),
(  9000.01, 12000.00, 100.00),
( 12000.01, DEFAULT,  150.00);

-- ---------------------------------------------------------------------
-- Plazos de pago (art. 3: enero y febrero). Si el concejo municipal da
-- prorroga, se cambia la fecha (maximo el 31 de marzo).
-- ---------------------------------------------------------------------
INSERT INTO plazo_pago (anio_fiscal, fecha_limite) VALUES
(2026, '2026-02-28'),
(2027, '2027-02-28');

-- ---------------------------------------------------------------------
-- Administrador inicial. La contrasena se guarda con bcrypt (compatible
-- con BCryptPasswordEncoder de Spring). CAMBIARLA despues de instalar.
-- ---------------------------------------------------------------------
INSERT INTO usuario (id_rol, correo, contrasena_hash)
SELECT id_rol, 'admin@ornato.demo', crypt('(pon tu contraseña)', gen_salt('bf', 10))
FROM rol WHERE nombre = 'ADMIN';
