-- 04_data_quality_tests.sql : 10 data quality tests. Results land in audit.dq_test_result.
USE olist_dwh;
GO
IF OBJECT_ID('audit.dq_test_result') IS NULL
CREATE TABLE audit.dq_test_result (test_id INT NOT NULL, test_name VARCHAR(100) NOT NULL, expected BIGINT NOT NULL, actual BIGINT NOT NULL, status VARCHAR(10) NOT NULL, tested_at DATETIME2(0) NOT NULL DEFAULT SYSDATETIME());
GO
CREATE OR ALTER PROCEDURE audit.run_data_quality_tests
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t TABLE (test_id INT, test_name VARCHAR(100), expected BIGINT, actual BIGINT);

    INSERT @t SELECT 1, 'bronze orders row count = silver orders', (SELECT COUNT(*) FROM bronze.orders), (SELECT COUNT(*) FROM silver.orders);
    INSERT @t SELECT 2, 'silver orders: no duplicate order_id', 0, (SELECT COUNT(*) - COUNT(DISTINCT order_id) FROM silver.orders);
    INSERT @t SELECT 3, 'silver reviews: no duplicate (review_id, order_id)', 0, (SELECT COUNT(*) - COUNT(DISTINCT CONCAT(review_id, order_id)) FROM silver.order_reviews);
    INSERT @t SELECT 4, 'fact_orders: one row per order (grain)', (SELECT COUNT(*) FROM silver.orders), (SELECT COUNT(DISTINCT order_id) FROM gold.fact_orders);
    INSERT @t SELECT 5, 'fact_order_items row count = silver order_items', (SELECT COUNT(*) FROM silver.order_items), (SELECT COUNT(*) FROM gold.fact_order_items);
    INSERT @t SELECT 6, 'fact_order_items: no unknown customer/product/seller keys', 0, (SELECT COUNT(*) FROM gold.fact_order_items WHERE customer_key = -1 OR product_key = -1 OR seller_key = -1);
    INSERT @t SELECT 7, 'items revenue: silver total = gold total (cents)', (SELECT CAST(SUM(price)*100 AS BIGINT) FROM silver.order_items), (SELECT CAST(SUM(price)*100 AS BIGINT) FROM gold.fact_order_items);
    INSERT @t SELECT 8, 'review_score between 1 and 5', 0, (SELECT COUNT(*) FROM gold.fact_reviews WHERE review_score NOT BETWEEN 1 AND 5);
    INSERT @t SELECT 9, 'dim_customer SCD2: exactly one current row per customer', 0,
        (SELECT COUNT(*) FROM (SELECT customer_unique_id FROM gold.dim_customer WHERE customer_key <> -1 GROUP BY customer_unique_id HAVING SUM(CAST(is_current AS INT)) <> 1) x);
    INSERT @t SELECT 10, 'dim_customer SCD2: no gaps or overlaps between versions', 0,
        (SELECT COUNT(*) FROM (SELECT effective_to, LEAD(effective_from) OVER (PARTITION BY customer_unique_id ORDER BY effective_from) next_from
                               FROM gold.dim_customer WHERE customer_key <> -1) x WHERE next_from IS NOT NULL AND next_from <> effective_to);

    DELETE FROM audit.dq_test_result;   -- keep only the latest run
    INSERT audit.dq_test_result (test_id, test_name, expected, actual, status)
    SELECT test_id, test_name, expected, actual, CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END FROM @t;

    SELECT test_id, test_name, expected, actual, status FROM audit.dq_test_result ORDER BY test_id;
    IF EXISTS (SELECT 1 FROM audit.dq_test_result WHERE status = 'FAIL') THROW 50001, 'One or more data quality tests failed', 1;
END
GO
