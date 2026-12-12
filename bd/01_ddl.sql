-- =====================================================================
-- 01_ddl.sql - Definicion de tablas
-- Proyecto: Generador de Boletos de Ornato en Linea
-- Base: ornato_db | Esquema: ornato | PostgreSQL 17
--
-- Criterios del catedratico aplicados:
--   1. Orden de columnas: PK, luego FK, luego atributos.
--   2. Todas las columnas NOT NULL; si un dato puede faltar, DEFAULT.
--   3. Las tablas hijas tienen PK propia (distinta de la FK).
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS ornato;
SET search_path = ornato, public;

CREATE SEQUENCE seq_numero_boleto  START 1;
CREATE SEQUENCE seq_numero_factura START 1;


-- ---------------------------------------------------------------------
-- CONTROL DE ACCESO
-- ---------------------------------------------------------------------
CREATE TABLE rol (
    id_rol       SMALLINT GENERATED ALWAYS AS IDENTITY,
    nombre       VARCHAR(20)  NOT NULL,
    descripcion  VARCHAR(150) NOT NULL DEFAULT '',
    CONSTRAINT pk_rol PRIMARY KEY (id_rol),
    CONSTRAINT uq_rol_nombre UNIQUE (nombre),
    CONSTRAINT ck_rol_nombre CHECK (nombre IN ('ADMIN', 'USUARIO'))
);

CREATE TABLE usuario (
    id_usuario       INT GENERATED ALWAYS AS IDENTITY,
    id_rol           SMALLINT     NOT NULL,
    correo           VARCHAR(150) NOT NULL,
    contrasena_hash  VARCHAR(100) NOT NULL,           -- bcrypt, lo genera la aplicacion
    activo           BOOLEAN      NOT NULL DEFAULT TRUE,
    fecha_creacion   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_usuario PRIMARY KEY (id_usuario),
    CONSTRAINT fk_usuario_rol FOREIGN KEY (id_rol) REFERENCES rol (id_rol),
    CONSTRAINT ck_usuario_correo CHECK (correo ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    CONSTRAINT ck_usuario_bcrypt CHECK (contrasena_hash ~ '^\$2[aby]\$')
);
CREATE UNIQUE INDEX uq_usuario_correo ON usuario (lower(correo));


-- ---------------------------------------------------------------------
-- CATALOGO TERRITORIAL
-- ---------------------------------------------------------------------
CREATE TABLE departamento (
    id_departamento     SMALLINT GENERATED ALWAYS AS IDENTITY,
    codigo              CHAR(2)     NOT NULL,
    nombre              VARCHAR(50) NOT NULL,
    cantidad_municipios SMALLINT    NOT NULL,
    CONSTRAINT pk_departamento PRIMARY KEY (id_departamento),
    CONSTRAINT uq_departamento_codigo UNIQUE (codigo),
    CONSTRAINT uq_departamento_nombre UNIQUE (nombre),
    CONSTRAINT ck_departamento_codigo CHECK (codigo ~ '^[0-9]{2}$'),
    CONSTRAINT ck_departamento_municipios CHECK (cantidad_municipios > 0)
);

CREATE TABLE municipio (
    id_municipio     INT GENERATED ALWAYS AS IDENTITY,
    id_departamento  SMALLINT    NOT NULL,
    codigo           CHAR(2)     NOT NULL,
    nombre           VARCHAR(80) NOT NULL,
    CONSTRAINT pk_municipio PRIMARY KEY (id_municipio),
    CONSTRAINT fk_municipio_departamento FOREIGN KEY (id_departamento) REFERENCES departamento (id_departamento),
    CONSTRAINT uq_municipio_codigo UNIQUE (id_departamento, codigo),   -- codigo unico dentro del departamento
    CONSTRAINT ck_municipio_codigo CHECK (codigo ~ '^[0-9]{2}$')
);


-- ---------------------------------------------------------------------
-- CONTRIBUYENTES
-- ---------------------------------------------------------------------
-- El CUI se guarda de 3 formas:
--   cui_cifrado  -> CUI completo cifrado con pgcrypto
--   cui_hash     -> huella HMAC-SHA256 para buscar sin descifrar (indice unico)
--   cui_ultimos4 -> para mostrarlo enmascarado
CREATE TABLE contribuyente (
    id_contribuyente INT GENERATED ALWAYS AS IDENTITY,
    id_municipio     INT          NOT NULL,                 -- municipio de residencia
    cui_cifrado      BYTEA        NOT NULL,
    cui_hash         CHAR(64)     NOT NULL,
    cui_ultimos4     CHAR(4)      NOT NULL,
    nombres          VARCHAR(100) NOT NULL,
    apellidos        VARCHAR(100) NOT NULL,
    fecha_nacimiento DATE         NOT NULL,
    direccion        VARCHAR(250) NOT NULL DEFAULT 'CIUDAD',
    nit              VARCHAR(15)  NOT NULL DEFAULT 'CF',
    tipo_exencion    VARCHAR(20)  NOT NULL DEFAULT 'NINGUNA',
    fecha_registro   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_contribuyente PRIMARY KEY (id_contribuyente),
    CONSTRAINT fk_contribuyente_municipio FOREIGN KEY (id_municipio) REFERENCES municipio (id_municipio),
    CONSTRAINT uq_contribuyente_cui UNIQUE (cui_hash),
    CONSTRAINT ck_contribuyente_ultimos4 CHECK (cui_ultimos4 ~ '^[0-9]{4}$'),
    CONSTRAINT ck_contribuyente_nit CHECK (nit = 'CF' OR nit ~ '^[0-9]{1,12}-?[0-9Kk]$'),
    -- Art. 13: jubilados y personas con enfermedad que les impide trabajar y sin ingresos
    CONSTRAINT ck_contribuyente_exencion CHECK (tipo_exencion IN ('NINGUNA', 'JUBILADO', 'ENFERMEDAD'))
);

-- Vinculo 1 a 1 entre una cuenta de usuario y su perfil de contribuyente
CREATE TABLE cuenta_contribuyente (
    id_cuenta_contribuyente INT GENERATED ALWAYS AS IDENTITY,
    id_usuario              INT       NOT NULL,
    id_contribuyente        INT       NOT NULL,
    fecha_vinculacion       TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_cuenta_contribuyente PRIMARY KEY (id_cuenta_contribuyente),
    CONSTRAINT fk_cuenta_usuario FOREIGN KEY (id_usuario) REFERENCES usuario (id_usuario),
    CONSTRAINT fk_cuenta_contribuyente FOREIGN KEY (id_contribuyente) REFERENCES contribuyente (id_contribuyente),
    CONSTRAINT uq_cuenta_usuario UNIQUE (id_usuario),
    CONSTRAINT uq_cuenta_contribuyente UNIQUE (id_contribuyente)
);

CREATE TABLE contacto (
    id_contacto      INT GENERATED ALWAYS AS IDENTITY,
    id_contribuyente INT          NOT NULL,
    tipo             VARCHAR(10)  NOT NULL,
    valor            VARCHAR(150) NOT NULL,
    es_principal     BOOLEAN      NOT NULL DEFAULT FALSE,
    CONSTRAINT pk_contacto PRIMARY KEY (id_contacto),
    CONSTRAINT fk_contacto_contribuyente FOREIGN KEY (id_contribuyente) REFERENCES contribuyente (id_contribuyente),
    CONSTRAINT uq_contacto UNIQUE (id_contribuyente, tipo, valor),
    CONSTRAINT ck_contacto_tipo CHECK (tipo IN ('EMAIL', 'TELEFONO')),
    CONSTRAINT ck_contacto_valor CHECK (
        (tipo = 'EMAIL'    AND valor ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') OR
        (tipo = 'TELEFONO' AND valor ~ '^[0-9]{8}$'))
);


-- ---------------------------------------------------------------------
-- REGLAS DE LA LEY
-- ---------------------------------------------------------------------
-- Tabla legal de montos (Decreto 121-96, art. 9). La restriccion EXCLUDE
-- impide que dos rangos se traslapen.
CREATE TABLE tarifa_ornato (
    id_tarifa    SMALLINT GENERATED ALWAYS AS IDENTITY,
    ingreso_min  NUMERIC(12,2) NOT NULL,
    ingreso_max  NUMERIC(12,2) NOT NULL DEFAULT 99999999.99,
    arbitrio     NUMERIC(8,2)  NOT NULL,
    CONSTRAINT pk_tarifa_ornato PRIMARY KEY (id_tarifa),
    CONSTRAINT ck_tarifa_rango    CHECK (ingreso_min < ingreso_max),
    CONSTRAINT ck_tarifa_arbitrio CHECK (arbitrio > 0),
    CONSTRAINT ex_tarifa_traslape EXCLUDE USING gist (numrange(ingreso_min, ingreso_max, '[]') WITH &&)
);

-- Fecha limite de pago de cada año (art. 3: enero y febrero; la prorroga
-- no puede pasar del ultimo dia de marzo).
CREATE TABLE plazo_pago (
    id_plazo     SMALLINT GENERATED ALWAYS AS IDENTITY,
    anio_fiscal  SMALLINT NOT NULL,
    fecha_limite DATE     NOT NULL,
    CONSTRAINT pk_plazo_pago PRIMARY KEY (id_plazo),
    CONSTRAINT uq_plazo_anio UNIQUE (anio_fiscal),
    CONSTRAINT ck_plazo_fecha CHECK (
        fecha_limite BETWEEN make_date(anio_fiscal, 3, 1) - 1 AND make_date(anio_fiscal, 3, 31))
);


-- ---------------------------------------------------------------------
-- PAGOS Y BOLETOS
-- ---------------------------------------------------------------------
-- Transacciones de la pasarela. NUNCA se guarda el numero de tarjeta,
-- el codigo de seguridad ni la fecha de vencimiento.
CREATE TABLE pago (
    id_pago             INT GENERATED ALWAYS AS IDENTITY,
    id_contribuyente    INT           NOT NULL,
    id_plazo            SMALLINT      NOT NULL,                     -- año fiscal que se paga
    ingreso_declarado   NUMERIC(12,2) NOT NULL,
    monto               NUMERIC(8,2)  NOT NULL,
    numero_factura      VARCHAR(20)   NOT NULL DEFAULT ('FAC-' || lpad(nextval('seq_numero_factura')::TEXT, 8, '0')),
    referencia_pasarela VARCHAR(100)  NOT NULL,                     -- identificador del cobro
    marca_tarjeta       VARCHAR(20)   NOT NULL DEFAULT 'N/D',
    ultimos4_tarjeta    CHAR(4)       NOT NULL DEFAULT '----',
    estado              VARCHAR(10)   NOT NULL DEFAULT 'PENDIENTE',
    fecha_creacion      TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_actualizacion TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_pago PRIMARY KEY (id_pago),
    CONSTRAINT fk_pago_contribuyente FOREIGN KEY (id_contribuyente) REFERENCES contribuyente (id_contribuyente),
    CONSTRAINT fk_pago_plazo FOREIGN KEY (id_plazo) REFERENCES plazo_pago (id_plazo),
    CONSTRAINT uq_pago_factura    UNIQUE (numero_factura),
    CONSTRAINT uq_pago_referencia UNIQUE (referencia_pasarela),
    -- Permite que boleto apunte a (pago, contribuyente, plazo) y que nunca discrepen
    CONSTRAINT uq_pago_llave_boleto UNIQUE (id_pago, id_contribuyente, id_plazo),
    CONSTRAINT ck_pago_estado   CHECK (estado IN ('PENDIENTE', 'APROBADO', 'RECHAZADO')),
    CONSTRAINT ck_pago_monto    CHECK (monto > 0),
    CONSTRAINT ck_pago_ingreso  CHECK (ingreso_declarado >= 0),
    CONSTRAINT ck_pago_ultimos4 CHECK (ultimos4_tarjeta ~ '^([0-9]{4}|----)$')
);
CREATE INDEX ix_pago_estado ON pago (estado);

-- Comprobantes emitidos. arbitrio, multa y total son una "foto" del
-- momento de emision: si la ley cambia, los boletos viejos no cambian.
CREATE TABLE boleto (
    id_boleto           INT GENERATED ALWAYS AS IDENTITY,
    id_pago             INT          NOT NULL,
    id_contribuyente    INT          NOT NULL,
    id_plazo            SMALLINT     NOT NULL,
    id_tarifa           SMALLINT     NOT NULL,
    serie               CHAR(1)      NOT NULL DEFAULT 'K',
    numero              INT          NOT NULL DEFAULT nextval('seq_numero_boleto'),
    concepto            VARCHAR(100) NOT NULL DEFAULT 'ARBITRIO DE ORNATO MUNICIPAL',
    arbitrio            NUMERIC(8,2) NOT NULL,
    multa               NUMERIC(8,2) NOT NULL DEFAULT 0,
    total               NUMERIC(8,2) NOT NULL,
    codigo_verificacion CHAR(12)     NOT NULL DEFAULT upper(encode(gen_random_bytes(6), 'hex')),
    estado              VARCHAR(10)  NOT NULL DEFAULT 'VIGENTE',
    fecha_emision       TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_boleto PRIMARY KEY (id_boleto),
    CONSTRAINT fk_boleto_pago FOREIGN KEY (id_pago, id_contribuyente, id_plazo)
        REFERENCES pago (id_pago, id_contribuyente, id_plazo),
    CONSTRAINT fk_boleto_tarifa FOREIGN KEY (id_tarifa) REFERENCES tarifa_ornato (id_tarifa),
    CONSTRAINT uq_boleto_pago   UNIQUE (id_pago),                 -- un pago emite un solo boleto
    CONSTRAINT uq_boleto_numero UNIQUE (serie, numero),
    CONSTRAINT uq_boleto_codigo UNIQUE (codigo_verificacion),
    CONSTRAINT ck_boleto_total  CHECK (total = arbitrio + multa),
    CONSTRAINT ck_boleto_multa  CHECK (multa IN (0, arbitrio)),  -- multa del 100% o nada (art. 5)
    CONSTRAINT ck_boleto_estado CHECK (estado IN ('VIGENTE', 'ANULADO'))
);
-- Un solo boleto VIGENTE por persona y año (los anulados no cuentan)
CREATE UNIQUE INDEX uq_boleto_vigente ON boleto (id_contribuyente, id_plazo) WHERE estado = 'VIGENTE';

-- Motivo de cada anulacion (asi boleto no necesita columnas que quedarian vacias)
CREATE TABLE boleto_anulacion (
    id_boleto_anulacion INT GENERATED ALWAYS AS IDENTITY,
    id_boleto           INT          NOT NULL,
    id_usuario          INT          NOT NULL,                  -- administrador que anula
    motivo              VARCHAR(250) NOT NULL,
    fecha_anulacion     TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_boleto_anulacion PRIMARY KEY (id_boleto_anulacion),
    CONSTRAINT fk_anulacion_boleto  FOREIGN KEY (id_boleto)  REFERENCES boleto (id_boleto),
    CONSTRAINT fk_anulacion_usuario FOREIGN KEY (id_usuario) REFERENCES usuario (id_usuario),
    CONSTRAINT uq_anulacion_boleto UNIQUE (id_boleto),
    CONSTRAINT ck_anulacion_motivo CHECK (length(trim(motivo)) >= 10)
);


-- ---------------------------------------------------------------------
-- AUDITORIA
-- ---------------------------------------------------------------------
-- Sin FK a usuario a proposito: el registro debe sobrevivir aunque el
-- usuario se desactive, y tambien registra acciones de invitados.
CREATE TABLE bitacora (
    id_bitacora  BIGINT GENERATED ALWAYS AS IDENTITY,
    tabla        VARCHAR(50)  NOT NULL,
    operacion    VARCHAR(10)  NOT NULL,
    id_registro  INT          NOT NULL,
    detalle      JSONB        NOT NULL DEFAULT '{}',
    usuario_app  VARCHAR(150) NOT NULL DEFAULT COALESCE(NULLIF(current_setting('ornato.usuario_app', true), ''), 'INVITADO'),
    usuario_bd   VARCHAR(63)  NOT NULL DEFAULT current_user,
    fecha        TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_bitacora PRIMARY KEY (id_bitacora),
    CONSTRAINT ck_bitacora_operacion CHECK (operacion IN ('INSERT', 'UPDATE', 'DELETE'))
);
CREATE INDEX ix_bitacora_tabla_registro ON bitacora (tabla, id_registro);
