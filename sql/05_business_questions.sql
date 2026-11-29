-- 05_business_questions.sql : 8 business questions answered from the gold schema only.
USE olist_dwh;
GO
-- Q1. How does monthly revenue and order volume trend?
SELECT d.year_num, d.month_num, COUNT(DISTINCT f.order_id) AS orders, SUM(f.price) AS revenue
FROM gold.fact_order_items f JOIN gold.dim_date d ON d.date_key = f.purchase_date_key
WHERE f.order_status <> 'canceled'
GROUP BY d.year_num, d.month_num ORDER BY d.year_num, d.month_num;

-- Q2. Which 10 product categories earn the most revenue?
SELECT TOP 10 p.category_name_en, COUNT(*) AS items_sold, SUM(f.price) AS revenue
FROM gold.fact_order_items f JOIN gold.dim_product p ON p.product_key = f.product_key
WHERE f.order_status <> 'canceled'
GROUP BY p.category_name_en ORDER BY revenue DESC;

-- Q3. Which states have the slowest delivery and the highest late rate?
SELECT c.state, COUNT(*) AS delivered_orders, AVG(CAST(o.delivery_days AS DECIMAL(9,2))) AS avg_delivery_days,
       CAST(100.0 * SUM(CAST(o.is_late AS INT)) / COUNT(*) AS DECIMAL(5,2)) AS late_pct
FROM gold.fact_orders o JOIN gold.dim_customer c ON c.customer_key = o.customer_key
WHERE o.order_status = 'delivered' AND o.delivery_days IS NOT NULL
GROUP BY c.state ORDER BY avg_delivery_days DESC;

-- Q4. How much do late deliveries hurt review scores?
SELECT CASE o.is_late WHEN 1 THEN 'late' ELSE 'on_time' END AS delivery_outcome, COUNT(*) AS orders,
       CAST(AVG(CAST(o.review_score AS DECIMAL(9,2))) AS DECIMAL(4,2)) AS avg_review_score
FROM gold.fact_orders o
WHERE o.order_status = 'delivered' AND o.is_late IS NOT NULL AND o.review_score IS NOT NULL
GROUP BY o.is_late;

-- Q5. Who are the top 10 sellers by revenue, and how are they rated?
SELECT TOP 10 s.seller_id, s.state, COUNT(DISTINCT f.order_id) AS orders, SUM(f.price) AS revenue,
       CAST(AVG(CAST(o.review_score AS DECIMAL(9,2))) AS DECIMAL(4,2)) AS avg_review_score
FROM gold.fact_order_items f
JOIN gold.dim_seller s ON s.seller_key = f.seller_key
JOIN gold.fact_orders o ON o.order_id = f.order_id
WHERE f.order_status <> 'canceled'
GROUP BY s.seller_id, s.state ORDER BY revenue DESC;

-- Q6. How do customers pay (type mix and installments)?
SELECT payment_type, COUNT(*) AS payments, SUM(payment_value) AS total_value,
       CAST(100.0 * SUM(payment_value) / SUM(SUM(payment_value)) OVER () AS DECIMAL(5,2)) AS value_pct,
       CAST(AVG(CAST(payment_installments AS DECIMAL(9,2))) AS DECIMAL(5,2)) AS avg_installments
FROM gold.fact_payments GROUP BY payment_type ORDER BY total_value DESC;

-- Q7. What share of customers order more than once?
WITH per_customer AS (
    SELECT c.customer_unique_id, COUNT(DISTINCT o.order_id) AS orders
    FROM gold.fact_orders o JOIN gold.dim_customer c ON c.customer_key = o.customer_key
    WHERE o.order_status <> 'canceled' GROUP BY c.customer_unique_id)
SELECT COUNT(*) AS customers, SUM(CASE WHEN orders > 1 THEN 1 ELSE 0 END) AS repeat_customers,
       CAST(100.0 * SUM(CASE WHEN orders > 1 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,2)) AS repeat_pct
FROM per_customer;

-- Q8. Where is freight the heaviest relative to item price?
SELECT c.state, SUM(o.items_value) AS items_value, SUM(o.freight_value) AS freight_value,
       CAST(100.0 * SUM(o.freight_value) / NULLIF(SUM(o.items_value),0) AS DECIMAL(5,2)) AS freight_pct_of_items
FROM gold.fact_orders o JOIN gold.dim_customer c ON c.customer_key = o.customer_key
WHERE o.order_status <> 'canceled' AND o.item_count > 0
GROUP BY c.state ORDER BY freight_pct_of_items DESC;
GO
