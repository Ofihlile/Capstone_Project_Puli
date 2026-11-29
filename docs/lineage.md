# Lineage

How every gold table and measure traces back to the source CSV. The rules come from `sql/02_silver.sql` (silver) and `sql/03_gold.sql` (gold).

## Table-level lineage

```mermaid
flowchart LR
    subgraph csv[data/raw CSV files]
        c1[olist_customers_dataset.csv]
        c2[olist_geolocation_dataset.csv]
        c3[olist_orders_dataset.csv]
        c4[olist_order_items_dataset.csv]
        c5[olist_order_payments_dataset.csv]
        c6[olist_order_reviews_dataset.csv]
        c7[olist_products_dataset.csv]
        c8[olist_sellers_dataset.csv]
        c9[product_category_name_translation.csv]
    end
    subgraph bronze
        b1[customers]; b2[geolocation]; b3[orders]; b4[order_items]; b5[order_payments]
        b6[order_reviews]; b7[products]; b8[sellers]; b9[product_category_translation]
    end
    subgraph silver
        s1[customers]; s2[geolocation]; s3[orders]; s4[order_items]; s5[order_payments]
        s6[order_reviews]; s7[products]; s8[sellers]
    end
    subgraph gold
        d1[dim_customer]; d2[dim_product]; d3[dim_seller]; d4[dim_date]
        f1[fact_orders]; f2[fact_order_items]; f3[fact_payments]; f4[fact_reviews]
    end
    c1-->b1-->s1; c2-->b2-->s2; c3-->b3-->s3; c4-->b4-->s4; c5-->b5-->s5
    c6-->b6-->s6; c7-->b7-->s7; c8-->b8-->s8; c9-->b9-->s7
    s1-->d1; s3-->d1
    s7-->d2
    s8-->d3; s2-->d3
    s3-->f1; s4-->f1; s5-->f1; s6-->f1; d1-->f1; d4-->f1
    s4-->f2; s3-->f2; d1-->f2; d2-->f2; d3-->f2; d4-->f2
    s5-->f3; d1-->f3; d4-->f3
    s6-->f4; d1-->f4; d4-->f4
```

| Gold table | Built from | Load style |
|---|---|---|
| dim_date | generated (2016-01-01 to 2019-12-31) | created once |
| dim_customer | silver.customers + silver.orders (purchase time orders the versions) | SCD Type 2 upsert |
| dim_product | silver.products (which already joins the translation file) | MERGE upsert |
| dim_seller | silver.sellers + silver.geolocation (coordinates by zip) | MERGE upsert |
| fact_orders | silver.orders + order_items + order_payments + order_reviews | delete and rebuild |
| fact_order_items | silver.order_items + silver.orders | delete and rebuild |
| fact_payments | silver.order_payments | delete and rebuild |
| fact_reviews | silver.order_reviews | delete and rebuild |

Every fact finds its `customer_key` the same way. It goes from `order.customer_id` to `silver.customers.customer_unique_id`, then to the `dim_customer` version where `effective_from <= purchase_ts < effective_to`.

## Column-level lineage (gold)

### dim_customer
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| customer_key | (generated) | IDENTITY surrogate key; `-1` = unknown |
| customer_unique_id | customers.customer_unique_id | as is |
| zip_code_prefix | customers.customer_zip_code_prefix | trimmed, left-padded to 5 digits |
| city | customers.customer_city | trimmed, lower case |
| state | customers.customer_state | trimmed, upper case |
| effective_from | orders.order_purchase_timestamp | earliest purchase with this zip/city/state |
| effective_to | orders.order_purchase_timestamp | start of the next version, else `9999-12-31` |
| is_current | (derived) | 1 for the latest version |

### dim_product
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| product_key | (generated) | IDENTITY surrogate key; `-1` = unknown |
| product_id | products.product_id | as is |
| category_name_pt | products.product_category_name | blank becomes `unknown` |
| category_name_en | product_category_name_translation.product_category_name_english | joined on the Portuguese name; 2 categories mapped by hand; otherwise the Portuguese name, then `unknown` |
| name_length | products.product_name_lenght | renamed (source typo); cast to INT |
| description_length | products.product_description_lenght | renamed (source typo); cast to INT |
| photos_qty, weight_g, length_cm, height_cm, width_cm | products.product_* | cast to INT (null if not numeric) |

### dim_seller
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| seller_key | (generated) | IDENTITY surrogate key; `-1` = unknown |
| seller_id | sellers.seller_id | as is |
| zip_code_prefix, city, state | sellers.seller_* | padded / lower / upper case |
| latitude, longitude | geolocation.geolocation_lat / _lng | average over all rows for the seller's zip |

### dim_date
Generated calendar. `date_key = yyyymmdd`. Facts turn each timestamp into this key, and use `-1` when the timestamp is missing.

### fact_orders (one row per order)
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| order_id | orders.order_id | as is |
| customer_key | orders.customer_id → customers.customer_unique_id | SCD2 version valid at purchase time |
| purchase_date_key | orders.order_purchase_timestamp | to `yyyymmdd` |
| approved_date_key | orders.order_approved_at | to `yyyymmdd`, `-1` if missing |
| delivered_date_key | orders.order_delivered_customer_date | to `yyyymmdd`, `-1` if missing |
| estimated_date_key | orders.order_estimated_delivery_date | to `yyyymmdd` |
| order_status | orders.order_status | lower case |
| delivery_days | purchase and delivered timestamps | `DATEDIFF(day, purchase, delivered)` |
| delivery_delay_days | estimated and delivered timestamps | `DATEDIFF(day, estimated, delivered)`; positive = late |
| is_late | estimated and delivered dates | 1 if delivered on a later date than estimated; null if not delivered |
| item_count | order_items rows | count per order |
| items_value | order_items.price | sum per order |
| freight_value | order_items.freight_value | sum per order |
| payment_value | order_payments.payment_value | sum per order |
| review_score | order_reviews.review_score | latest review for the order (by answer time) |

### fact_order_items (one row per order item)
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| order_id, order_item_id | order_items.order_id, order_item_id | as is |
| customer_key | via orders.customer_id | SCD2 version valid at purchase time |
| product_key | order_items.product_id | lookup in dim_product |
| seller_key | order_items.seller_id | lookup in dim_seller |
| purchase_date_key | orders.order_purchase_timestamp | to `yyyymmdd` |
| order_status | orders.order_status | lower case |
| price, freight_value | order_items.price, freight_value | cast to DECIMAL(18,2) |

### fact_payments (one row per payment)
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| order_id, payment_sequential | order_payments.* | as is |
| customer_key | via orders.customer_id | SCD2 version valid at purchase time |
| purchase_date_key | orders.order_purchase_timestamp | to `yyyymmdd` |
| payment_type | order_payments.payment_type | lower case |
| payment_installments, payment_value | order_payments.* | cast to INT / DECIMAL(18,2) |

### fact_reviews (one row per review)
| Gold column | Source (CSV column) | Transformation |
|---|---|---|
| review_id, order_id | order_reviews.* | as is; duplicate (review_id, order_id) rows keep the latest answer |
| customer_key | via orders.customer_id | SCD2 version valid at purchase time |
| review_date_key | order_reviews.review_creation_date | to `yyyymmdd` |
| answer_date_key | order_reviews.review_answer_timestamp | to `yyyymmdd` |
| review_score | order_reviews.review_score | cast to TINYINT |
| has_comment | order_reviews.review_comment_message | 1 if not blank |

## Run-level lineage

Every run writes one row per step to `audit.etl_run_log`, all sharing the same `run_id`. From the log you can see, for any run, which layer and table loaded, how many rows were written, and any error text.
