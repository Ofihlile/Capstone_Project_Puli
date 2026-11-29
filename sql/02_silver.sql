-- 02_silver.sql : typed, trimmed, de-duplicated tables + loader (truncate & reload = re-runnable)
USE olist_dwh;
GO
IF OBJECT_ID('silver.customers') IS NULL
CREATE TABLE silver.customers (customer_id VARCHAR(50) NOT NULL PRIMARY KEY, customer_unique_id VARCHAR(50) NOT NULL, zip_code_prefix CHAR(5) NULL, city VARCHAR(100) NULL, state CHAR(2) NULL);
IF OBJECT_ID('silver.geolocation') IS NULL
CREATE TABLE silver.geolocation (zip_code_prefix CHAR(5) NOT NULL PRIMARY KEY, latitude DECIMAL(18,8) NULL, longitude DECIMAL(18,8) NULL, city VARCHAR(100) NULL, state CHAR(2) NULL);
IF OBJECT_ID('silver.sellers') IS NULL
CREATE TABLE silver.sellers (seller_id VARCHAR(50) NOT NULL PRIMARY KEY, zip_code_prefix CHAR(5) NULL, city VARCHAR(100) NULL, state CHAR(2) NULL);
IF OBJECT_ID('silver.products') IS NULL
CREATE TABLE silver.products (product_id VARCHAR(50) NOT NULL PRIMARY KEY, category_name_pt VARCHAR(100) NOT NULL, category_name_en VARCHAR(100) NOT NULL, name_length INT NULL, description_length INT NULL, photos_qty INT NULL, weight_g INT NULL, length_cm INT NULL, height_cm INT NULL, width_cm INT NULL);
IF OBJECT_ID('silver.orders') IS NULL
CREATE TABLE silver.orders (order_id VARCHAR(50) NOT NULL PRIMARY KEY, customer_id VARCHAR(50) NOT NULL, order_status VARCHAR(20) NOT NULL, purchase_ts DATETIME2(0) NULL, approved_ts DATETIME2(0) NULL, delivered_carrier_ts DATETIME2(0) NULL, delivered_customer_ts DATETIME2(0) NULL, estimated_delivery_ts DATETIME2(0) NULL, is_delivery_date_missing BIT NOT NULL);
IF OBJECT_ID('silver.order_items') IS NULL
CREATE TABLE silver.order_items (order_id VARCHAR(50) NOT NULL, order_item_id INT NOT NULL, product_id VARCHAR(50) NOT NULL, seller_id VARCHAR(50) NOT NULL, shipping_limit_ts DATETIME2(0) NULL, price DECIMAL(18,2) NOT NULL, freight_value DECIMAL(18,2) NOT NULL, PRIMARY KEY (order_id, order_item_id));
IF OBJECT_ID('silver.order_payments') IS NULL
CREATE TABLE silver.order_payments (order_id VARCHAR(50) NOT NULL, payment_sequential INT NOT NULL, payment_type VARCHAR(30) NOT NULL, payment_installments INT NOT NULL, payment_value DECIMAL(18,2) NOT NULL, PRIMARY KEY (order_id, payment_sequential));
IF OBJECT_ID('silver.order_reviews') IS NULL
CREATE TABLE silver.order_reviews (review_id VARCHAR(50) NOT NULL, order_id VARCHAR(50) NOT NULL, review_score TINYINT NOT NULL, comment_title NVARCHAR(500) NULL, comment_message NVARCHAR(MAX) NULL, creation_ts DATETIME2(0) NULL, answer_ts DATETIME2(0) NULL, PRIMARY KEY (review_id, order_id));
GO

CREATE OR ALTER PROCEDURE silver.load_all @run_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @run_id = ISNULL(@run_id, NEWID());
    DECLARE @step VARCHAR(100), @n BIGINT;

    BEGIN TRY
        BEGIN TRAN;

        SET @step = 'customers';
        TRUNCATE TABLE silver.customers;
        INSERT silver.customers
        SELECT customer_id, MAX(customer_unique_id), MAX(RIGHT('00000' + TRIM(customer_zip_code_prefix), 5)),
               MAX(LOWER(TRIM(customer_city))), MAX(UPPER(TRIM(customer_state)))
        FROM bronze.customers WHERE NULLIF(TRIM(customer_id),'') IS NOT NULL GROUP BY customer_id;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        -- 1M rows -> one row per zip prefix: average coordinates, most frequent city/state
        SET @step = 'geolocation';
        TRUNCATE TABLE silver.geolocation;
        ;WITH g AS (
            SELECT RIGHT('00000' + TRIM(geolocation_zip_code_prefix), 5) zip,
                   TRY_CAST(geolocation_lat AS DECIMAL(18,8)) lat, TRY_CAST(geolocation_lng AS DECIMAL(18,8)) lng,
                   LOWER(TRIM(geolocation_city)) city, UPPER(TRIM(geolocation_state)) st
            FROM bronze.geolocation),
        agg AS (SELECT zip, AVG(lat) lat, AVG(lng) lng FROM g GROUP BY zip),
        top_city AS (SELECT zip, city, st, ROW_NUMBER() OVER (PARTITION BY zip ORDER BY COUNT(*) DESC, city) rn FROM g GROUP BY zip, city, st)
        INSERT silver.geolocation
        SELECT a.zip, a.lat, a.lng, t.city, t.st FROM agg a JOIN top_city t ON t.zip = a.zip AND t.rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        SET @step = 'sellers';
        TRUNCATE TABLE silver.sellers;
        INSERT silver.sellers
        SELECT seller_id, MAX(RIGHT('00000' + TRIM(seller_zip_code_prefix), 5)), MAX(LOWER(TRIM(seller_city))), MAX(UPPER(TRIM(seller_state)))
        FROM bronze.sellers WHERE NULLIF(TRIM(seller_id),'') IS NOT NULL GROUP BY seller_id;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        -- missing category -> 'unknown'; 2 categories absent from translation file are mapped by hand
        SET @step = 'products';
        TRUNCATE TABLE silver.products;
        INSERT silver.products
        SELECT p.product_id,
               COALESCE(NULLIF(TRIM(p.product_category_name),''), 'unknown'),
               COALESCE(NULLIF(TRIM(t.product_category_name_english),''),
                        CASE TRIM(p.product_category_name)
                             WHEN 'pc_gamer' THEN 'pc_gamer'
                             WHEN 'portateis_cozinha_e_preparadores_de_alimentos' THEN 'portable_kitchen_food_preparers'
                             ELSE NULLIF(TRIM(p.product_category_name),'') END, 'unknown'),
               TRY_CAST(p.product_name_lenght AS INT), TRY_CAST(p.product_description_lenght AS INT), TRY_CAST(p.product_photos_qty AS INT),
               TRY_CAST(p.product_weight_g AS INT), TRY_CAST(p.product_length_cm AS INT), TRY_CAST(p.product_height_cm AS INT), TRY_CAST(p.product_width_cm AS INT)
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY (SELECT 1)) rn FROM bronze.products) p
        LEFT JOIN bronze.product_category_translation t ON TRIM(t.product_category_name) = TRIM(p.product_category_name)
        WHERE p.rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        SET @step = 'orders';
        TRUNCATE TABLE silver.orders;
        INSERT silver.orders
        SELECT order_id, customer_id, LOWER(TRIM(order_status)),
               TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2(0)), TRY_CAST(NULLIF(order_approved_at,'') AS DATETIME2(0)),
               TRY_CAST(NULLIF(order_delivered_carrier_date,'') AS DATETIME2(0)), TRY_CAST(NULLIF(order_delivered_customer_date,'') AS DATETIME2(0)),
               TRY_CAST(NULLIF(order_estimated_delivery_date,'') AS DATETIME2(0)),
               CASE WHEN LOWER(TRIM(order_status)) = 'delivered' AND NULLIF(order_delivered_customer_date,'') IS NULL THEN 1 ELSE 0 END
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY (SELECT 1)) rn FROM bronze.orders) o WHERE rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        SET @step = 'order_items';
        TRUNCATE TABLE silver.order_items;
        INSERT silver.order_items
        SELECT order_id, CAST(order_item_id AS INT), product_id, seller_id, TRY_CAST(NULLIF(shipping_limit_date,'') AS DATETIME2(0)),
               CAST(price AS DECIMAL(18,2)), CAST(freight_value AS DECIMAL(18,2))
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY order_id, order_item_id ORDER BY (SELECT 1)) rn FROM bronze.order_items) i WHERE rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        SET @step = 'order_payments';
        TRUNCATE TABLE silver.order_payments;
        INSERT silver.order_payments
        SELECT order_id, CAST(payment_sequential AS INT), LOWER(TRIM(payment_type)), CAST(payment_installments AS INT), CAST(payment_value AS DECIMAL(18,2))
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY order_id, payment_sequential ORDER BY (SELECT 1)) rn FROM bronze.order_payments) p WHERE rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        -- duplicate (review_id, order_id): keep the latest answer
        SET @step = 'order_reviews';
        TRUNCATE TABLE silver.order_reviews;
        INSERT silver.order_reviews
        SELECT review_id, order_id, CAST(review_score AS TINYINT), NULLIF(TRIM(review_comment_title),''), NULLIF(TRIM(review_comment_message),''),
               TRY_CAST(NULLIF(review_creation_date,'') AS DATETIME2(0)), TRY_CAST(NULLIF(review_answer_timestamp,'') AS DATETIME2(0))
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY review_id, order_id ORDER BY review_answer_timestamp DESC) rn FROM bronze.order_reviews) r WHERE rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'silver',@step,'success',@n);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,message) VALUES (@run_id,'silver',@step,'failed',LEFT(ERROR_MESSAGE(),2000));
        THROW;
    END CATCH
END
GO
