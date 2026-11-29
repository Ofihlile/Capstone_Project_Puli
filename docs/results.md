# Results: re-run proof, data quality tests and business answers

Captured on SQL Server 2025 (17.0.1000.7) by running `scripts/run_pipeline.ps1` twice in a row from this repo, against the 9 Olist CSV files. Queries: `sql/04_data_quality_tests.sql` and `sql/05_business_questions.sql`. All business answers read from the `gold` schema only.

## 1. Re-runnable: two runs, same row counts

Both runs exited 0. The 25 table counts were identical between run 1 and run 2 (0 differences).

| Table | Rows | | Table | Rows |
|---|---:|---|---|---:|
| bronze.customers | 99,441 | | silver.customers | 99,441 |
| bronze.geolocation | 1,000,163 | | silver.geolocation | 19,015 |
| bronze.orders | 99,441 | | silver.orders | 99,441 |
| bronze.order_items | 112,650 | | silver.order_items | 112,650 |
| bronze.order_payments | 103,886 | | silver.order_payments | 103,886 |
| bronze.order_reviews | 99,224 | | silver.order_reviews | 99,224 |
| bronze.products | 32,951 | | silver.products | 32,951 |
| bronze.sellers | 3,095 | | silver.sellers | 3,095 |
| bronze.product_category_translation | 71 | | | |

| Gold table | Rows | Note |
|---|---:|---|
| dim_date | 1,462 | 2016-01-01 to 2019-12-31, plus the `-1` unknown member |
| dim_customer | 96,356 | 96,096 customers, 259 extra SCD2 versions, plus `-1` |
| dim_product | 32,952 | 32,951 products plus `-1` |
| dim_seller | 3,096 | 3,095 sellers plus `-1` |
| fact_orders | 99,441 | one row per order |
| fact_order_items | 112,650 | one row per order item |
| fact_payments | 103,886 | one row per payment |
| fact_reviews | 99,224 | one row per review |

## 2. Data quality tests: 10 of 10 pass

| # | Test | Expected | Actual | Status |
|---:|---|---:|---:|---|
| 1 | bronze orders row count = silver orders | 99,441 | 99,441 | PASS |
| 2 | silver orders: no duplicate order_id | 0 | 0 | PASS |
| 3 | silver reviews: no duplicate (review_id, order_id) | 0 | 0 | PASS |
| 4 | fact_orders: one row per order (grain) | 99,441 | 99,441 | PASS |
| 5 | fact_order_items row count = silver order_items | 112,650 | 112,650 | PASS |
| 6 | fact_order_items: no unknown customer/product/seller keys | 0 | 0 | PASS |
| 7 | items revenue: silver total = gold total (in cents) | 1,359,164,370 | 1,359,164,370 | PASS |
| 8 | review_score between 1 and 5 | 0 | 0 | PASS |
| 9 | dim_customer SCD2: exactly one current row per customer | 0 | 0 | PASS |
| 10 | dim_customer SCD2: no gaps or overlaps between versions | 0 | 0 | PASS |

## 3. Business questions

"Revenue" is the sum of item `price` (freight excluded) for orders that were not canceled. Amounts are in Brazilian reais (BRL).

### Q1. How do monthly revenue and order volume trend?

Volume grew steadily through 2017 and levelled off at roughly 6,000 to 7,200 orders a month in 2018. The peak was **November 2017** (7,421 orders, BRL 1.00M), the Black Friday month. 2016 has only a few test months, and September 2018 has a single order, so both edges are incomplete data, not real dips.

| Month | Orders | Revenue (BRL) |
|---|---:|---:|
| 2017-01 | 787 | 120,098 |
| 2017-06 | 3,205 | 429,917 |
| 2017-11 | 7,421 | 1,003,862 |
| 2017-12 | 5,618 | 742,184 |
| 2018-01 | 7,187 | 945,456 |
| 2018-04 | 6,919 | 993,593 |
| 2018-08 | 6,421 | 848,860 |

Full 24-month series: run Q1 in `sql/05_business_questions.sql`.

### Q2. Which 10 product categories earn the most revenue?

| # | Category | Items sold | Revenue (BRL) |
|---:|---|---:|---:|
| 1 | health_beauty | 9,634 | 1,255,695 |
| 2 | watches_gifts | 5,970 | 1,198,185 |
| 3 | bed_bath_table | 11,097 | 1,035,964 |
| 4 | sports_leisure | 8,590 | 979,741 |
| 5 | computers_accessories | 7,781 | 904,322 |
| 6 | furniture_decor | 8,298 | 727,465 |
| 7 | housewares | 6,915 | 626,826 |
| 8 | cool_stuff | 3,780 | 620,835 |
| 9 | auto | 4,205 | 586,621 |
| 10 | garden_tools | 4,328 | 481,010 |

`bed_bath_table` sells the most items, but `watches_gifts` earns almost as much from about half the volume, because its items cost more.

### Q3. Which states have the slowest delivery and the highest late rate?

Delivered orders only. Delivery time is purchase to delivery, in days.

| State | Delivered orders | Avg delivery days | Late % |
|---|---:|---:|---:|
| RR (slowest) | 41 | 29.3 | 12.2 |
| AP | 67 | 27.2 | 3.0 |
| AM | 145 | 26.4 | 2.8 |
| AL | 397 | 24.5 | **21.4** |
| MA | 717 | 21.5 | 17.4 |
| RJ | 12,350 | 15.2 | 12.1 |
| SP (fastest) | 40,494 | 8.7 | 4.5 |

The northern states take longest, but their estimates allow for it, so few are late. The late-rate problem is in the northeast: AL is 21.4% late, MA 17.4%, SE 15.2%. RJ is worth a look too, with 12,350 orders and 12.1% late.

### Q4. How much do late deliveries hurt review scores?

| Outcome | Orders | Avg review score |
|---|---:|---:|
| On time | 89,443 | **4.29** |
| Late | 6,381 | **2.27** |

A late delivery costs about **2 stars** on average. This is the clearest link between operations and customer satisfaction in the data.

### Q5. Who are the top 10 sellers by revenue, and how are they rated?

| # | Seller (first 8 characters) | State | Orders | Revenue (BRL) | Avg review |
|---:|---|---|---:|---:|---:|
| 1 | 4869f7a5 | SP | 1,131 | 229,238 | 4.13 |
| 2 | 53243585 | BA | 358 | 222,776 | 4.08 |
| 3 | 4a3ca931 | SP | 1,804 | 200,326 | 3.80 |
| 4 | fa1c13f2 | SP | 584 | 192,842 | 4.34 |
| 5 | 7c67e144 | SP | 982 | 187,924 | **3.35** |
| 6 | 7e93a43e | SP | 332 | 172,584 | 4.24 |
| 7 | da8622b1 | SP | 1,314 | 160,237 | 4.07 |
| 8 | 7a67c85e | SP | 1,159 | 141,716 | 4.24 |
| 9 | 1025f0e2 | SP | 915 | 138,969 | 3.85 |
| 10 | 955fee92 | SP | 1,286 | 135,160 | 4.05 |

Nine of the top 10 sellers are in SP. Seller 5 (`7c67e144...`) earns a lot but has the lowest rating in the group (3.35), so it's a candidate for a service review.

### Q6. How do customers pay?

| Payment type | Payments | Value (BRL) | Share of value | Avg installments |
|---|---:|---:|---:|---:|
| credit_card | 76,795 | 12,542,084 | 78.34% | 3.51 |
| boleto | 19,784 | 2,869,361 | 17.92% | 1.00 |
| voucher | 5,775 | 379,437 | 2.37% | 1.00 |
| debit_card | 1,529 | 217,990 | 1.36% | 1.00 |
| not_defined | 3 | 0 | 0.00% | 1.00 |

Credit card carries 78% of the value, usually split over 3 to 4 installments. Boleto (bank slip) is the only other method that matters.

### Q7. What share of customers order more than once?

| Customers | Repeat customers | Repeat % |
|---:|---:|---:|
| 95,560 | 2,924 | **3.06%** |

Almost all customers buy once. Retention is the biggest untapped lever.

### Q8. Where is freight the heaviest relative to item price?

| State | Items value (BRL) | Freight (BRL) | Freight as % of items |
|---|---:|---:|---:|
| RR (highest) | 7,739 | 2,210 | **28.6** |
| MA | 119,292 | 31,396 | 26.3 |
| RO | 46,032 | 11,392 | 24.8 |
| AM | 22,357 | 5,479 | 24.5 |
| PI | 86,660 | 21,105 | 24.4 |
| RJ | 1,811,923 | 304,058 | 16.8 |
| SP (lowest) | 5,165,166 | 714,330 | **13.8** |

Customers in the north and northeast pay roughly twice the freight share that SP customers pay. Together with Q3, this points to logistics outside the southeast as a cost and experience problem.

## Summary for the business

1. **Late delivery is the main driver of bad reviews.** A late order scores 2.27 against 4.29 on time.
2. **The northeast is where lateness concentrates.** AL, MA and SE have late rates of 15 to 21%.
3. **Freight is heavy outside the southeast.** It runs at up to 28.6% of item value, against 13.8% in SP.
4. **Retention is very low.** Only 3.06% of customers buy a second time.
5. **Revenue is concentrated.** Health, beauty and watches lead the categories, SP dominates the sellers, and credit card carries 78% of payment value.
