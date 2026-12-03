-- Esquema de la base de pedidos de LogiAndes para la Tarea 3 (se ejecuta en el primario como postgres).
-- La contraseña del rol app la fija crear-esquema.sh desde /etc/logiandes/app.pass (no está aquí).
\set ON_ERROR_STOP on

SELECT 'CREATE ROLE app LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app')\gexec
SELECT 'CREATE DATABASE pedidos OWNER app' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'pedidos')\gexec
\connect pedidos
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE, CREATE ON SCHEMA public TO app;
SET ROLE app;

-- Tabla del experimento de conmutación: un identificador secuencial asignado por el cliente.
CREATE TABLE IF NOT EXISTS prueba_failover (
    id         bigint PRIMARY KEY,
    corrida    text        NOT NULL,
    creado     timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Tabla de negocio para la prueba de borrado accidental y restauración PITR.
CREATE TABLE IF NOT EXISTS pedidos (
    id           bigserial PRIMARY KEY,
    cliente_id   integer      NOT NULL,
    estado       text         NOT NULL CHECK (estado IN ('registrado', 'en_ruta', 'entregado', 'cancelado')),
    total        numeric(12,2) NOT NULL,
    creado       timestamptz  NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS pedidos_estado_idx ON pedidos (estado);
RESET ROLE;
