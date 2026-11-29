-- 00_create_database.sql : database, schemas and audit log (idempotent)
IF DB_ID('olist_dwh') IS NULL
    CREATE DATABASE olist_dwh;
GO
USE olist_dwh;
GO
IF SCHEMA_ID('bronze') IS NULL EXEC('CREATE SCHEMA bronze');
IF SCHEMA_ID('silver') IS NULL EXEC('CREATE SCHEMA silver');
IF SCHEMA_ID('gold')   IS NULL EXEC('CREATE SCHEMA gold');
IF SCHEMA_ID('audit')  IS NULL EXEC('CREATE SCHEMA audit');
GO
IF OBJECT_ID('audit.etl_run_log') IS NULL
CREATE TABLE audit.etl_run_log
(
    log_id        BIGINT IDENTITY(1,1) PRIMARY KEY,
    run_id        UNIQUEIDENTIFIER NOT NULL,
    layer_name    VARCHAR(20)  NOT NULL,
    step_name     VARCHAR(100) NOT NULL,
    status        VARCHAR(20)  NOT NULL,   -- started | success | failed
    rows_affected BIGINT NULL,
    message       NVARCHAR(2000) NULL,
    logged_at     DATETIME2(0) NOT NULL DEFAULT SYSDATETIME()
);
GO
