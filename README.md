# Capstone_Project_Puli

Olist data warehouse (bronze / silver / gold) on SQL Server, built from nine Olist CSV extracts (~100k orders, 2016-2018).

## Repo layout

| Path | What it is |
|---|---|
| `sql/00_create_database.sql` | Database `olist_dwh`, schemas `bronze`, `silver`, `gold`, `audit`, and the run log |
| `sql/01_bronze.sql` | All-text landing tables and `bronze.load_all` |
| `sql/02_silver.sql` | Typed, de-duplicated tables and `silver.load_all` |
| `sql/03_gold.sql` | Star schema, SCD Type 2 customers, and `gold.load_all` |
| `sql/04_data_quality_tests.sql` | 10 data quality tests (`audit.run_data_quality_tests`) |
| `sql/05_business_questions.sql` | 8 business questions, answered from gold only |
| `ssis/olist_dwh_ssis.dtproj` | SSIS project. Open this in Visual Studio |
| `ssis/master_load_all.dtsx` | Master SSIS package that runs the whole pipeline |
| `scripts/run_pipeline.ps1` | Same pipeline from PowerShell |
| `docs/data_dictionary.md` | Column-level dictionary for every layer |
| `docs/results.md` | Re-run proof, data quality test results, and the answers to the 8 business questions |
| `docs/lineage.md` | Table-level and column-level lineage from each CSV to gold |
| `docs/diagrams/*.drawio` | Architecture, star schema, and pipeline control flow |
| `data/raw/` | Put the 9 CSV files here. Git-ignored, only `.gitkeep` is tracked |
| `creating_db.sql` | Earlier script that creates `OList_Stg` and `OList_dwh`, kept for reference. Not used by the pipeline: `sql/00_create_database.sql` replaces it |

The bronze SSIS load packages (`Load_*.dtsx`, `Master_Load_Bronze.dtsx`) live in the separate repo [Pulane_Capstone_Project_DE](https://github.com/Ofihlile/Pulane_Capstone_Project_DE). This repo does not depend on them.

## Run it

```powershell
.\scripts\run_pipeline.ps1 -ServerName <server> -RawDataPath <folder with the 9 csv files>
```

- The CSVs are **not** in git. Keep them in `data/raw/` or point `-RawDataPath` anywhere.
- Server and path are parameters. Nothing is hard-coded.
- Everything lives in database `olist_dwh` (schemas `bronze`, `silver`, `gold`, `audit`).
- Re-runnable: every load truncates and reloads (bronze, silver, facts) or upserts (dimensions). Two consecutive runs give identical row counts.

Or run it from SSIS: open `ssis/olist_dwh_ssis.dtproj` in Visual Studio (SQL Server Integration Services Projects extension), set the package parameters, and run `master_load_all.dtsx`. Run `sql/00` to `sql/04` once first, so the stored procedures exist.

| Package parameter | Default | Notes |
|---|---|---|
| `raw_data_path` | (empty) | Required. The folder holding the 9 CSV files. An empty value fails with a clear message |
| `server_name` | `(local)` | The SQL Server instance |
| `database_name` | `olist_dwh` | |

The CSV path is read by the SQL Server service (`BULK INSERT`), so the service account needs read access to that folder.

## Layers

| Layer | What it does | Script |
|---|---|---|
| Bronze | All-text copy of each CSV, exactly as it arrived (`BULK INSERT`, truncate and reload) | `sql/01_bronze.sql` |
| Silver | Typed, trimmed, de-duplicated, quirks handled | `sql/02_silver.sql` |
| Gold | Star schema, surrogate keys, SCD Type 2 on customers | `sql/03_gold.sql` |
| Proof | 10 data quality tests, 8 business questions | `sql/04_...`, `sql/05_...` |

## Data quirks and how Silver handles them

| Quirk found in the data | Handling |
|---|---|
| `geolocation` has 1,000,163 rows for 19,015 zip prefixes | One row per zip: average lat/lng, most frequent city/state |
| 814 repeated `review_id`; 551 orders with more than one review | Silver keys on `(review_id, order_id)`; `fact_orders.review_score` uses the latest review |
| 610 products with no category; 13 categories missing from the translation file | `unknown`; two mapped by hand, the rest fall back to the Portuguese name |
| Source typos `product_name_lenght`, `product_description_lenght` | Renamed to `name_length`, `description_length` |
| 8 orders marked `delivered` with no delivery date | Kept, flagged with `is_delivery_date_missing` |
| 775 orders with no items; 3 payments of type `not_defined` | Kept as they are (facts reflect the source) |

## Gold model

```mermaid
erDiagram
    dim_customer ||--o{ fact_orders : customer_key
    dim_customer ||--o{ fact_order_items : customer_key
    dim_customer ||--o{ fact_payments : customer_key
    dim_customer ||--o{ fact_reviews : customer_key
    dim_product  ||--o{ fact_order_items : product_key
    dim_seller   ||--o{ fact_order_items : seller_key
    dim_date     ||--o{ fact_orders : "purchase/approved/delivered/estimated"
    dim_date     ||--o{ fact_order_items : purchase_date_key
    dim_date     ||--o{ fact_payments : purchase_date_key
    dim_date     ||--o{ fact_reviews : "review/answer"
```

| Fact table | Grain |
|---|---|
| `fact_order_items` | one order item (`order_id`, `order_item_id`) |
| `fact_orders` | one order |
| `fact_payments` | one payment (`order_id`, `payment_sequential`) |
| `fact_reviews` | one review (`review_id`, `order_id`) |

`-1` is the unknown member in each dimension (used for missing dates).

**SCD Type 2 (`dim_customer`)**: one version per change of zip, city or state for a `customer_unique_id`, ordered by purchase time. Columns `effective_from`, `effective_to` (`9999-12-31` when open) and `is_current`. Facts link to the version valid at purchase time. Result: 96,096 customers, 96,356 rows including the unknown member.

## Lineage

```mermaid
flowchart LR
    CSV[9 CSV files] --> B[bronze.* all text]
    B --> S[silver.* typed and deduplicated]
    S --> G[gold dims and facts]
    G --> T[audit.dq_test_result]
    G --> Q[8 business questions]
    B -. logs .-> L[audit.etl_run_log]
    S -. logs .-> L
    G -. logs .-> L
```

Full column-level definitions are in `docs/data_dictionary.md`, and column-by-column lineage is in `docs/lineage.md`.

Run the pipeline one run at a time. Two runs started together will collide on the bronze truncate, and one of them fails.

## Orchestration

`ssis/master_load_all.dtsx` runs `bronze_load`, `silver_load`, `gold_load`, `data_quality_tests` and `log_success`, in that order. Each step calls the matching stored procedure. An OnError handler writes the failing task and error text to `audit.etl_run_log`. The package fails if any data quality test fails.

## Status

- Verified on SQL Server 2025: bronze, silver, gold, 10 of 10 tests passing, 8 business queries, identical row counts across two runs.
- SSIS project builds with Visual Studio 2026 (`devenv /Rebuild`: 1 succeeded, 0 failed). The built `.ispac` runs under `dtexec`. With the CSV path set it exits 0 and logs `master_load_all success`. With the path empty it exits 1 and the OnError handler logs the failure. Bronze is left intact either way.
- Not yet checked: the `.drawio` files have not been opened in draw.io, and the package has not been opened in the Visual Studio designer. It builds and runs, but the designer will lay the tasks out itself on first open.
