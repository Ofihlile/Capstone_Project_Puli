-- 03_gold.sql : star schema. Dimensions are upserted (stable surrogate keys); facts are rebuilt each run.
-- Grains
--   fact_order_items : one row per order item (order_id, order_item_id)
--   fact_orders      : one row per order
--   fact_payments    : one row per payment (order_id, payment_sequential)
--   fact_reviews     : one row per review (review_id, order_id)
USE olist_dwh;
GO
IF OBJECT_ID('gold.dim_date') IS NULL
CREATE TABLE gold.dim_date (date_key INT NOT NULL PRIMARY KEY, full_date DATE NULL, year_num SMALLINT, quarter_num TINYINT, month_num TINYINT, month_name VARCHAR(10), day_of_month TINYINT, day_of_week TINYINT, day_name VARCHAR(10), is_weekend BIT);

IF OBJECT_ID('gold.dim_customer') IS NULL
CREATE TABLE gold.dim_customer (
    customer_key INT IDENTITY(1,1) PRIMARY KEY, customer_unique_id VARCHAR(50) NOT NULL,
    zip_code_prefix CHAR(5) NULL, city VARCHAR(100) NULL, state CHAR(2) NULL,
    effective_from DATETIME2(0) NOT NULL, effective_to DATETIME2(0) NOT NULL, is_current BIT NOT NULL,
    CONSTRAINT uq_dim_customer_version UNIQUE (customer_unique_id, effective_from));

IF OBJECT_ID('gold.dim_product') IS NULL
CREATE TABLE gold.dim_product (product_key INT IDENTITY(1,1) PRIMARY KEY, product_id VARCHAR(50) NOT NULL UNIQUE, category_name_pt VARCHAR(100), category_name_en VARCHAR(100), name_length INT, description_length INT, photos_qty INT, weight_g INT, length_cm INT, height_cm INT, width_cm INT);

IF OBJECT_ID('gold.dim_seller') IS NULL
CREATE TABLE gold.dim_seller (seller_key INT IDENTITY(1,1) PRIMARY KEY, seller_id VARCHAR(50) NOT NULL UNIQUE, zip_code_prefix CHAR(5), city VARCHAR(100), state CHAR(2), latitude DECIMAL(18,8), longitude DECIMAL(18,8));

IF OBJECT_ID('gold.fact_orders') IS NULL
CREATE TABLE gold.fact_orders (
    order_id VARCHAR(50) NOT NULL PRIMARY KEY, customer_key INT NOT NULL REFERENCES gold.dim_customer(customer_key),
    purchase_date_key INT NOT NULL REFERENCES gold.dim_date(date_key), approved_date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
    delivered_date_key INT NOT NULL REFERENCES gold.dim_date(date_key), estimated_date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
    order_status VARCHAR(20) NOT NULL, delivery_days INT NULL, delivery_delay_days INT NULL, is_late BIT NULL,
    item_count INT NOT NULL, items_value DECIMAL(18,2) NOT NULL, freight_value DECIMAL(18,2) NOT NULL, payment_value DECIMAL(18,2) NOT NULL, review_score TINYINT NULL);

IF OBJECT_ID('gold.fact_order_items') IS NULL
CREATE TABLE gold.fact_order_items (
    order_id VARCHAR(50) NOT NULL, order_item_id INT NOT NULL,
    customer_key INT NOT NULL REFERENCES gold.dim_customer(customer_key), product_key INT NOT NULL REFERENCES gold.dim_product(product_key),
    seller_key INT NOT NULL REFERENCES gold.dim_seller(seller_key), purchase_date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
    order_status VARCHAR(20) NOT NULL, price DECIMAL(18,2) NOT NULL, freight_value DECIMAL(18,2) NOT NULL,
    PRIMARY KEY (order_id, order_item_id));

IF OBJECT_ID('gold.fact_payments') IS NULL
CREATE TABLE gold.fact_payments (
    order_id VARCHAR(50) NOT NULL, payment_sequential INT NOT NULL, customer_key INT NOT NULL REFERENCES gold.dim_customer(customer_key),
    purchase_date_key INT NOT NULL REFERENCES gold.dim_date(date_key), payment_type VARCHAR(30) NOT NULL, payment_installments INT NOT NULL, payment_value DECIMAL(18,2) NOT NULL,
    PRIMARY KEY (order_id, payment_sequential));

IF OBJECT_ID('gold.fact_reviews') IS NULL
CREATE TABLE gold.fact_reviews (
    review_id VARCHAR(50) NOT NULL, order_id VARCHAR(50) NOT NULL, customer_key INT NOT NULL REFERENCES gold.dim_customer(customer_key),
    review_date_key INT NOT NULL REFERENCES gold.dim_date(date_key), answer_date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
    review_score TINYINT NOT NULL, has_comment BIT NOT NULL, PRIMARY KEY (review_id, order_id));
GO

CREATE OR ALTER PROCEDURE gold.load_all @run_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @run_id = ISNULL(@run_id, NEWID());
    DECLARE @step VARCHAR(100), @n BIGINT, @open DATETIME2(0) = '9999-12-31';

    BEGIN TRY
        BEGIN TRAN;

        SET @step = 'dim_date';
        IF NOT EXISTS (SELECT 1 FROM gold.dim_date)
        BEGIN
            INSERT gold.dim_date (date_key, full_date) VALUES (-1, NULL);   -- unknown member
            ;WITH d AS (SELECT CAST('2016-01-01' AS DATE) dt UNION ALL SELECT DATEADD(DAY,1,dt) FROM d WHERE dt < '2019-12-31')
            INSERT gold.dim_date
            SELECT YEAR(dt)*10000+MONTH(dt)*100+DAY(dt), dt, YEAR(dt), DATEPART(QUARTER,dt), MONTH(dt), DATENAME(MONTH,dt), DAY(dt),
                   DATEPART(WEEKDAY,dt), DATENAME(WEEKDAY,dt), CASE WHEN DATENAME(WEEKDAY,dt) IN ('Saturday','Sunday') THEN 1 ELSE 0 END
            FROM d OPTION (MAXRECURSION 0);
        END
        SET @n = (SELECT COUNT(*) FROM gold.dim_date);
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        -- SCD Type 2: a new version starts when zip/city/state differs from the customer's previous order
        SET @step = 'dim_customer';
        IF NOT EXISTS (SELECT 1 FROM gold.dim_customer WHERE customer_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_customer ON;
            INSERT gold.dim_customer (customer_key, customer_unique_id, zip_code_prefix, city, state, effective_from, effective_to, is_current)
            VALUES (-1, 'unknown', NULL, 'unknown', NULL, '1900-01-01', @open, 1);
            SET IDENTITY_INSERT gold.dim_customer OFF;
        END
        IF OBJECT_ID('tempdb..#ver') IS NOT NULL DROP TABLE #ver;
        ;WITH o AS (
            SELECT c.customer_unique_id uid, c.zip_code_prefix zip, c.city, c.state, ord.purchase_ts ts, c.customer_id cid,
                   CONCAT(c.zip_code_prefix,'|',c.city,'|',c.state) attr
            FROM silver.customers c JOIN silver.orders ord ON ord.customer_id = c.customer_id WHERE ord.purchase_ts IS NOT NULL),
        chg AS (SELECT *, CASE WHEN LAG(attr) OVER (PARTITION BY uid ORDER BY ts, cid) = attr THEN 0 ELSE 1 END is_new FROM o),
        grp AS (SELECT *, SUM(is_new) OVER (PARTITION BY uid ORDER BY ts, cid ROWS UNBOUNDED PRECEDING) g FROM chg),
        v AS (SELECT uid, g, zip, city, state, MIN(ts) eff_from FROM grp GROUP BY uid, g, zip, city, state)
        SELECT uid, zip, city, state, eff_from, ISNULL(LEAD(eff_from) OVER (PARTITION BY uid ORDER BY g), @open) eff_to,
               CASE WHEN LEAD(eff_from) OVER (PARTITION BY uid ORDER BY g) IS NULL THEN 1 ELSE 0 END is_cur
        INTO #ver FROM v;

        UPDATE d SET d.effective_to = s.eff_to, d.is_current = s.is_cur   -- close superseded versions
        FROM gold.dim_customer d JOIN #ver s ON s.uid = d.customer_unique_id AND s.eff_from = d.effective_from
        WHERE d.effective_to <> s.eff_to OR d.is_current <> s.is_cur;

        INSERT gold.dim_customer (customer_unique_id, zip_code_prefix, city, state, effective_from, effective_to, is_current)
        SELECT s.uid, s.zip, s.city, s.state, s.eff_from, s.eff_to, s.is_cur
        FROM #ver s WHERE NOT EXISTS (SELECT 1 FROM gold.dim_customer d WHERE d.customer_unique_id = s.uid AND d.effective_from = s.eff_from);
        SET @n = (SELECT COUNT(*) FROM gold.dim_customer);
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        SET @step = 'dim_product';
        IF NOT EXISTS (SELECT 1 FROM gold.dim_product WHERE product_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_product ON;
            INSERT gold.dim_product (product_key, product_id, category_name_pt, category_name_en) VALUES (-1,'unknown','unknown','unknown');
            SET IDENTITY_INSERT gold.dim_product OFF;
        END
        MERGE gold.dim_product t USING silver.products s ON t.product_id = s.product_id
        WHEN MATCHED THEN UPDATE SET category_name_pt=s.category_name_pt, category_name_en=s.category_name_en, name_length=s.name_length, description_length=s.description_length, photos_qty=s.photos_qty, weight_g=s.weight_g, length_cm=s.length_cm, height_cm=s.height_cm, width_cm=s.width_cm
        WHEN NOT MATCHED THEN INSERT (product_id,category_name_pt,category_name_en,name_length,description_length,photos_qty,weight_g,length_cm,height_cm,width_cm)
             VALUES (s.product_id,s.category_name_pt,s.category_name_en,s.name_length,s.description_length,s.photos_qty,s.weight_g,s.length_cm,s.height_cm,s.width_cm);
        SET @n = (SELECT COUNT(*) FROM gold.dim_product);
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        SET @step = 'dim_seller';
        IF NOT EXISTS (SELECT 1 FROM gold.dim_seller WHERE seller_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_seller ON;
            INSERT gold.dim_seller (seller_key, seller_id, city) VALUES (-1,'unknown','unknown');
            SET IDENTITY_INSERT gold.dim_seller OFF;
        END
        MERGE gold.dim_seller t
        USING (SELECT s.seller_id, s.zip_code_prefix, s.city, s.state, g.latitude, g.longitude FROM silver.sellers s LEFT JOIN silver.geolocation g ON g.zip_code_prefix = s.zip_code_prefix) s
        ON t.seller_id = s.seller_id
        WHEN MATCHED THEN UPDATE SET zip_code_prefix=s.zip_code_prefix, city=s.city, state=s.state, latitude=s.latitude, longitude=s.longitude
        WHEN NOT MATCHED THEN INSERT (seller_id,zip_code_prefix,city,state,latitude,longitude) VALUES (s.seller_id,s.zip_code_prefix,s.city,s.state,s.latitude,s.longitude);
        SET @n = (SELECT COUNT(*) FROM gold.dim_seller);
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        -- order -> customer version valid at purchase time
        IF OBJECT_ID('tempdb..#oc') IS NOT NULL DROP TABLE #oc;
        SELECT o.order_id, ISNULL(d.customer_key, -1) customer_key,
               ISNULL(YEAR(o.purchase_ts)*10000+MONTH(o.purchase_ts)*100+DAY(o.purchase_ts), -1) purchase_dk
        INTO #oc
        FROM silver.orders o
        JOIN silver.customers c ON c.customer_id = o.customer_id
        LEFT JOIN gold.dim_customer d ON d.customer_unique_id = c.customer_unique_id AND o.purchase_ts >= d.effective_from AND o.purchase_ts < d.effective_to;

        DELETE FROM gold.fact_reviews; DELETE FROM gold.fact_payments; DELETE FROM gold.fact_order_items; DELETE FROM gold.fact_orders;

        SET @step = 'fact_order_items';
        INSERT gold.fact_order_items
        SELECT i.order_id, i.order_item_id, oc.customer_key, ISNULL(p.product_key,-1), ISNULL(s.seller_key,-1), oc.purchase_dk, o.order_status, i.price, i.freight_value
        FROM silver.order_items i JOIN silver.orders o ON o.order_id = i.order_id JOIN #oc oc ON oc.order_id = i.order_id
        LEFT JOIN gold.dim_product p ON p.product_id = i.product_id LEFT JOIN gold.dim_seller s ON s.seller_id = i.seller_id;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        SET @step = 'fact_payments';
        INSERT gold.fact_payments
        SELECT p.order_id, p.payment_sequential, oc.customer_key, oc.purchase_dk, p.payment_type, p.payment_installments, p.payment_value
        FROM silver.order_payments p JOIN #oc oc ON oc.order_id = p.order_id;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        SET @step = 'fact_reviews';
        INSERT gold.fact_reviews
        SELECT r.review_id, r.order_id, oc.customer_key,
               ISNULL(YEAR(r.creation_ts)*10000+MONTH(r.creation_ts)*100+DAY(r.creation_ts), -1),
               ISNULL(YEAR(r.answer_ts)*10000+MONTH(r.answer_ts)*100+DAY(r.answer_ts), -1),
               r.review_score, CASE WHEN r.comment_message IS NULL THEN 0 ELSE 1 END
        FROM silver.order_reviews r JOIN #oc oc ON oc.order_id = r.order_id;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        SET @step = 'fact_orders';
        ;WITH it AS (SELECT order_id, COUNT(*) n, SUM(price) v, SUM(freight_value) f FROM silver.order_items GROUP BY order_id),
              pay AS (SELECT order_id, SUM(payment_value) v FROM silver.order_payments GROUP BY order_id),
              rv AS (SELECT order_id, review_score, ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY answer_ts DESC, review_id) rn FROM silver.order_reviews)
        INSERT gold.fact_orders
        SELECT o.order_id, oc.customer_key, oc.purchase_dk,
               ISNULL(YEAR(o.approved_ts)*10000+MONTH(o.approved_ts)*100+DAY(o.approved_ts), -1),
               ISNULL(YEAR(o.delivered_customer_ts)*10000+MONTH(o.delivered_customer_ts)*100+DAY(o.delivered_customer_ts), -1),
               ISNULL(YEAR(o.estimated_delivery_ts)*10000+MONTH(o.estimated_delivery_ts)*100+DAY(o.estimated_delivery_ts), -1),
               o.order_status,
               DATEDIFF(DAY, o.purchase_ts, o.delivered_customer_ts),
               DATEDIFF(DAY, o.estimated_delivery_ts, o.delivered_customer_ts),
               CASE WHEN o.delivered_customer_ts IS NULL OR o.estimated_delivery_ts IS NULL THEN NULL
                    WHEN CAST(o.delivered_customer_ts AS DATE) > CAST(o.estimated_delivery_ts AS DATE) THEN 1 ELSE 0 END,
               ISNULL(it.n,0), ISNULL(it.v,0), ISNULL(it.f,0), ISNULL(pay.v,0), rv.review_score
        FROM silver.orders o JOIN #oc oc ON oc.order_id = o.order_id
        LEFT JOIN it ON it.order_id = o.order_id LEFT JOIN pay ON pay.order_id = o.order_id LEFT JOIN rv ON rv.order_id = o.order_id AND rv.rn = 1;
        SET @n = @@ROWCOUNT;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,rows_affected) VALUES (@run_id,'gold',@step,'success',@n);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT audit.etl_run_log(run_id,layer_name,step_name,status,message) VALUES (@run_id,'gold',@step,'failed',LEFT(ERROR_MESSAGE(),2000));
        THROW;
    END CATCH
END
GO
