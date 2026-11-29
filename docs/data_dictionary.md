# Data dictionary

Database `olist_dwh`. Source: 9 Olist CSV extracts. Column lists come from `sql/01_bronze.sql`, `sql/02_silver.sql` and `sql/03_gold.sql`.

## Bronze (`bronze.*`)

Exact copy of each CSV. Every column is text (`NVARCHAR`), nothing is cleaned or typed. Column names match the CSV header, including the source typos `product_name_lenght` and `product_description_lenght`. Each table is truncated and reloaded on every run.

| Table | Source file | Columns | Source rows |
|---|---|---|---|
| bronze.customers | olist_customers_dataset.csv | customer_id, customer_unique_id, customer_zip_code_prefix, customer_city, customer_state | 99,441 |
| bronze.geolocation | olist_geolocation_dataset.csv | geolocation_zip_code_prefix, geolocation_lat, geolocation_lng, geolocation_city, geolocation_state | 1,000,163 |
| bronze.orders | olist_orders_dataset.csv | order_id, customer_id, order_status, order_purchase_timestamp, order_approved_at, order_delivered_carrier_date, order_delivered_customer_date, order_estimated_delivery_date | 99,441 |
| bronze.order_items | olist_order_items_dataset.csv | order_id, order_item_id, product_id, seller_id, shipping_limit_date, price, freight_value | 112,650 |
| bronze.order_payments | olist_order_payments_dataset.csv | order_id, payment_sequential, payment_type, payment_installments, payment_value | 103,886 |
| bronze.order_reviews | olist_order_reviews_dataset.csv | review_id, order_id, review_score, review_comment_title, review_comment_message, review_creation_date, review_answer_timestamp | 99,224 |
| bronze.products | olist_products_dataset.csv | product_id, product_category_name, product_name_lenght, product_description_lenght, product_photos_qty, product_weight_g, product_length_cm, product_height_cm, product_width_cm | 32,951 |
| bronze.sellers | olist_sellers_dataset.csv | seller_id, seller_zip_code_prefix, seller_city, seller_state | 3,095 |
| bronze.product_category_translation | product_category_name_translation.csv | product_category_name, product_category_name_english | 71 |

## Silver (`silver.*`)

Typed, trimmed and de-duplicated. Truncated and reloaded each run.

### silver.customers (PK customer_id)
| Column | Type | Rule |
|---|---|---|
| customer_id | VARCHAR(50) | one per order in the source |
| customer_unique_id | VARCHAR(50) | the real person; repeat customers share it |
| zip_code_prefix | CHAR(5) | trimmed, left-padded with zeros |
| city | VARCHAR(100) | trimmed, lower case |
| state | CHAR(2) | trimmed, upper case |

### silver.geolocation (PK zip_code_prefix)
| Column | Type | Rule |
|---|---|---|
| zip_code_prefix | CHAR(5) | one row per zip (1,000,163 source rows become 19,015) |
| latitude, longitude | DECIMAL(18,8) | average over the source rows of that zip |
| city, state | VARCHAR(100), CHAR(2) | most frequent value for that zip |

### silver.sellers (PK seller_id)
| Column | Type | Rule |
|---|---|---|
| seller_id | VARCHAR(50) | |
| zip_code_prefix | CHAR(5) | padded as for customers |
| city | VARCHAR(100) | lower case |
| state | CHAR(2) | upper case |

### silver.products (PK product_id)
| Column | Type | Rule |
|---|---|---|
| product_id | VARCHAR(50) | |
| category_name_pt | VARCHAR(100) | original Portuguese name; `unknown` if missing (610 products) |
| category_name_en | VARCHAR(100) | from the translation file; 2 categories mapped by hand; falls back to the Portuguese name, then `unknown` |
| name_length | INT | source column `product_name_lenght` renamed |
| description_length | INT | source column `product_description_lenght` renamed |
| photos_qty, weight_g, length_cm, height_cm, width_cm | INT | `TRY_CAST`; null if not numeric |

### silver.orders (PK order_id)
| Column | Type | Rule |
|---|---|---|
| order_id, customer_id | VARCHAR(50) | |
| order_status | VARCHAR(20) | lower case |
| purchase_ts, approved_ts, delivered_carrier_ts, delivered_customer_ts, estimated_delivery_ts | DATETIME2(0) | blank text becomes null |
| is_delivery_date_missing | BIT | 1 when status is `delivered` but there is no delivery date (8 orders) |

### silver.order_items (PK order_id, order_item_id)
| Column | Type | Rule |
|---|---|---|
| order_id, product_id, seller_id | VARCHAR(50) | |
| order_item_id | INT | position of the item within the order |
| shipping_limit_ts | DATETIME2(0) | |
| price, freight_value | DECIMAL(18,2) | |

### silver.order_payments (PK order_id, payment_sequential)
| Column | Type | Rule |
|---|---|---|
| order_id | VARCHAR(50) | |
| payment_sequential | INT | |
| payment_type | VARCHAR(30) | lower case; includes `not_defined` (3 rows, kept) |
| payment_installments | INT | |
| payment_value | DECIMAL(18,2) | |

### silver.order_reviews (PK review_id, order_id)
| Column | Type | Rule |
|---|---|---|
| review_id, order_id | VARCHAR(50) | the same review_id appears on more than one order in the source (814 repeats) |
| review_score | TINYINT | 1 to 5 |
| comment_title, comment_message | NVARCHAR | trimmed; empty text becomes null |
| creation_ts, answer_ts | DATETIME2(0) | |

## Gold (`gold.*`)

Surrogate key `-1` is the unknown member in every dimension. Dimensions are upserted and keep their keys between runs. Facts are rebuilt each run.

### gold.dim_date (PK date_key), 2016-01-01 to 2019-12-31
| Column | Meaning |
|---|---|
| date_key | `yyyymmdd` as an integer; `-1` = unknown (used for missing dates) |
| full_date | calendar date |
| year_num, quarter_num, month_num, day_of_month | calendar parts |
| month_name, day_name | English names |
| day_of_week | `DATEPART(WEEKDAY)` value |
| is_weekend | 1 for Saturday and Sunday |

### gold.dim_customer (PK customer_key; unique on customer_unique_id + effective_from), SCD Type 2
| Column | Meaning |
|---|---|
| customer_key | surrogate key of one version of a customer |
| customer_unique_id | business key |
| zip_code_prefix, city, state | tracked attributes; a change in any of them starts a new version |
| effective_from | purchase time of the first order seen with these attributes |
| effective_to | start of the next version, or `9999-12-31` for the open one |
| is_current | 1 for the latest version |

### gold.dim_product (PK product_key; unique on product_id)
product_id, category_name_pt, category_name_en, name_length, description_length, photos_qty, weight_g, length_cm, height_cm, width_cm (as in silver).

### gold.dim_seller (PK seller_key; unique on seller_id)
seller_id, zip_code_prefix, city, state, latitude, longitude (coordinates come from the seller's zip in silver.geolocation; null for the 7 sellers whose zip is not in the geolocation file).

### gold.fact_orders. Grain: one row per order (PK order_id)
| Column | Meaning |
|---|---|
| customer_key | customer version valid at purchase time |
| purchase_date_key, approved_date_key, delivered_date_key, estimated_date_key | `-1` when the date is missing |
| order_status | as in silver |
| delivery_days | days from purchase to delivery; null if not delivered |
| delivery_delay_days | delivery date minus estimated date (days); positive = late |
| is_late | 1 if delivered on a later calendar day than estimated; null if not delivered |
| item_count, items_value, freight_value | sums over the order's items (0 if the order has none) |
| payment_value | sum over the order's payments |
| review_score | latest review for the order; null if none |

### gold.fact_order_items. Grain: one row per order item (PK order_id, order_item_id)
customer_key, product_key, seller_key, purchase_date_key, order_status, price, freight_value.

### gold.fact_payments. Grain: one row per payment (PK order_id, payment_sequential)
customer_key, purchase_date_key, payment_type, payment_installments, payment_value.

### gold.fact_reviews. Grain: one row per review (PK review_id, order_id)
customer_key, review_date_key, answer_date_key, review_score, has_comment (1 if the review has a comment message).

## Audit (`audit.*`)

| Table | Purpose |
|---|---|
| audit.etl_run_log | one row per step per run: run_id, layer_name, step_name, status (`started`, `success`, `failed`), rows_affected, message, logged_at |
| audit.dq_test_result | results of the 10 data quality tests from the latest run: test_id, test_name, expected, actual, status (`PASS`/`FAIL`) |
