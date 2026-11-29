-- 01_bronze.sql : raw landing tables (all text, exactly as the CSV arrived) + loader
USE olist_dwh;
GO
IF OBJECT_ID('bronze.customers') IS NULL
CREATE TABLE bronze.customers (customer_id NVARCHAR(100), customer_unique_id NVARCHAR(100), customer_zip_code_prefix NVARCHAR(100), customer_city NVARCHAR(200), customer_state NVARCHAR(100));
IF OBJECT_ID('bronze.geolocation') IS NULL
CREATE TABLE bronze.geolocation (geolocation_zip_code_prefix NVARCHAR(100), geolocation_lat NVARCHAR(100), geolocation_lng NVARCHAR(100), geolocation_city NVARCHAR(200), geolocation_state NVARCHAR(100));
IF OBJECT_ID('bronze.orders') IS NULL
CREATE TABLE bronze.orders (order_id NVARCHAR(100), customer_id NVARCHAR(100), order_status NVARCHAR(100), order_purchase_timestamp NVARCHAR(100), order_approved_at NVARCHAR(100), order_delivered_carrier_date NVARCHAR(100), order_delivered_customer_date NVARCHAR(100), order_estimated_delivery_date NVARCHAR(100));
IF OBJECT_ID('bronze.order_items') IS NULL
CREATE TABLE bronze.order_items (order_id NVARCHAR(100), order_item_id NVARCHAR(100), product_id NVARCHAR(100), seller_id NVARCHAR(100), shipping_limit_date NVARCHAR(100), price NVARCHAR(100), freight_value NVARCHAR(100));
IF OBJECT_ID('bronze.order_payments') IS NULL
CREATE TABLE bronze.order_payments (order_id NVARCHAR(100), payment_sequential NVARCHAR(100), payment_type NVARCHAR(100), payment_installments NVARCHAR(100), payment_value NVARCHAR(100));
IF OBJECT_ID('bronze.order_reviews') IS NULL
CREATE TABLE bronze.order_reviews (review_id NVARCHAR(100), order_id NVARCHAR(100), review_score NVARCHAR(100), review_comment_title NVARCHAR(500), review_comment_message NVARCHAR(MAX), review_creation_date NVARCHAR(100), review_answer_timestamp NVARCHAR(100));
IF OBJECT_ID('bronze.products') IS NULL
CREATE TABLE bronze.products (product_id NVARCHAR(100), product_category_name NVARCHAR(200), product_name_lenght NVARCHAR(100), product_description_lenght NVARCHAR(100), product_photos_qty NVARCHAR(100), product_weight_g NVARCHAR(100), product_length_cm NVARCHAR(100), product_height_cm NVARCHAR(100), product_width_cm NVARCHAR(100));
IF OBJECT_ID('bronze.sellers') IS NULL
CREATE TABLE bronze.sellers (seller_id NVARCHAR(100), seller_zip_code_prefix NVARCHAR(100), seller_city NVARCHAR(200), seller_state NVARCHAR(100));
IF OBJECT_ID('bronze.product_category_translation') IS NULL
CREATE TABLE bronze.product_category_translation (product_category_name NVARCHAR(200), product_category_name_english NVARCHAR(200));
GO

-- Truncate-and-reload each table from @raw_path (no hard-coded path). Re-runnable.
CREATE OR ALTER PROCEDURE bronze.load_all @raw_path NVARCHAR(400), @run_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @run_id = ISNULL(@run_id, NEWID());
    IF NULLIF(LTRIM(RTRIM(@raw_path)), '') IS NULL
    BEGIN
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,message) VALUES (@run_id,'bronze','load_all','failed','raw_path is empty: set the raw_data_path parameter');
        THROW 50002, 'raw_path is empty: set the raw_data_path parameter to the folder holding the 9 CSV files', 1;
    END
    IF RIGHT(@raw_path, 1) <> '\' SET @raw_path += '\';

    DECLARE @map TABLE (tbl SYSNAME, file_name NVARCHAR(200));
    INSERT @map VALUES
      ('customers','olist_customers_dataset.csv'),
      ('geolocation','olist_geolocation_dataset.csv'),
      ('orders','olist_orders_dataset.csv'),
      ('order_items','olist_order_items_dataset.csv'),
      ('order_payments','olist_order_payments_dataset.csv'),
      ('order_reviews','olist_order_reviews_dataset.csv'),
      ('products','olist_products_dataset.csv'),
      ('sellers','olist_sellers_dataset.csv'),
      ('product_category_translation','product_category_name_translation.csv');

    DECLARE @t SYSNAME, @f NVARCHAR(200), @sql NVARCHAR(MAX), @n BIGINT;
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT tbl, file_name FROM @map;
    OPEN c; FETCH NEXT FROM c INTO @t, @f;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        BEGIN TRY
            INSERT audit.etl_run_log(run_id,layer_name,step_name,status) VALUES (@run_id,'bronze',@t,'started');
            BEGIN TRAN;   -- truncate + load succeed or fail together, so a bad file never leaves an empty table
            SET @sql = N'TRUNCATE TABLE bronze.' + QUOTENAME(@t) + N';
                BULK INSERT bronze.' + QUOTENAME(@t) + N' FROM ''' + REPLACE(@raw_path + @f,'''','''''') + N'''
                WITH (FORMAT=''CSV'', FIELDQUOTE=''"'', FIRSTROW=2, CODEPAGE=''65001'', TABLOCK);';
            EXEC sys.sp_executesql @sql;
            SET @n = @@ROWCOUNT;
            COMMIT;
            INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'bronze',@t,'success',@n);
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK;
            INSERT audit.etl_run_log(run_id,layer_name,step_name,status,message) VALUES (@run_id,'bronze',@t,'failed',LEFT(ERROR_MESSAGE(),2000));
            THROW;
        END CATCH
        FETCH NEXT FROM c INTO @t, @f;
    END
    CLOSE c; DEALLOCATE c;
END
GO
