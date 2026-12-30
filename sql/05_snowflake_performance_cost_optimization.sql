-- Week 17 Day 5 | Snowflake Performance + Query Profile + Cost Optimization
-- Run section by section in Snowsight. Allow 70-80 minutes.
-- Reuses Week 17 database and warehouse; only DAY5 tables are replaced.
-- Requires object creation, warehouse USAGE and (for ALTER) OPERATE/MODIFY as applicable.
-- Optional account-level exercises are commented out. No automatic clustering enabled.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_SETUP';
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

-- 1. Inspect warehouse and previous lab schema.
SHOW WAREHOUSES LIKE 'WEEK17_WH';
DESC TABLE RAW.DAY4_ORDERS;
SELECT COUNT(*) AS source_rows FROM RAW.DAY4_ORDERS;

-- 2. Generate 1 million synthetic order lines (not real customer data).
-- Deterministic values, sorted by date to encourage natural pruning.
-- SEQ4 may have gaps; ROW_NUMBER creates contiguous keys.
CREATE OR REPLACE TRANSIENT TABLE RAW.DAY5_ORDERS AS
WITH ids AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS order_id
  FROM TABLE(GENERATOR(ROWCOUNT => 1000000))
)
SELECT order_id, 1 AS line_id,
       101 + MOD(order_id,2) AS customer_id,
       201 + MOD(FLOOR(order_id/2),2) AS product_id,
       301 + MOD(FLOOR(order_id/4),2) AS store_id,
       DATEADD(day,MOD(order_id,730),DATE '2025-01-01')::DATE AS order_date,
       1 + MOD(order_id,5) AS quantity,
       (10 + MOD(order_id,100))::NUMBER(12,2) AS unit_price
FROM ids ORDER BY order_date,order_id;

-- Same data, deliberately mixed date order; physical layout is not guaranteed.
CREATE OR REPLACE TRANSIENT TABLE RAW.DAY5_ORDERS_MIXED AS
SELECT * FROM RAW.DAY5_ORDERS ORDER BY HASH(order_id);
SELECT COUNT(*) AS row_count, COUNT(DISTINCT order_id) AS unique_orders,
       SUM(quantity) AS units, SUM(quantity*unit_price) AS revenue
FROM RAW.DAY5_ORDERS;
-- Expected: 1,000,000 rows/keys; 3,000,000 units; 180,500,000 revenue.
SELECT COUNT(*) AS differences FROM (
 SELECT * FROM RAW.DAY5_ORDERS MINUS SELECT * FROM RAW.DAY5_ORDERS_MIXED
);
-- Expected 0. Both tables have identical row counts as well.

-- 3. JOIN and aggregation; use existing Day 1 dimensions.
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_JOIN';
SELECT c.region, p.category, DATE_TRUNC('month',o.order_date) AS sales_month,
       COUNT(*) AS order_lines,SUM(o.quantity) AS units,
       SUM(o.quantity*o.unit_price) AS revenue
FROM RAW.DAY5_ORDERS o
JOIN DW.DIM_CUSTOMER c ON o.customer_id=c.customer_id
JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id
GROUP BY 1,2,3 ORDER BY revenue DESC;
SET join_qid = LAST_QUERY_ID();
-- Snowsight > Monitoring > Query History > select query > Query Profile.
-- Inspect TableScan, Join, Aggregate, Sort, rows, bytes and spill.
SELECT operator_id,operator_type,operator_statistics,execution_time_breakdown
FROM TABLE(GET_QUERY_OPERATOR_STATS($join_qid));

-- 4. Micro-partition pruning. Same aggregation, different date selectivity.
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_FULL';
SELECT SUM(quantity*unit_price) AS revenue FROM RAW.DAY5_ORDERS;
SET full_qid = LAST_QUERY_ID();
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_PRUNED';
SELECT SUM(quantity*unit_price) AS revenue FROM RAW.DAY5_ORDERS
WHERE order_date >= DATE '2026-12-01' AND order_date < DATE '2027-01-01';
SET pruned_qid = LAST_QUERY_ID();
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_MIXED';
SELECT SUM(quantity*unit_price) AS revenue FROM RAW.DAY5_ORDERS_MIXED
WHERE order_date >= DATE '2026-12-01' AND order_date < DATE '2027-01-01';
SET mixed_qid = LAST_QUERY_ID();
-- Pruned and mixed queries must return the same revenue.
-- Compare partitions_scanned / partitions_total, bytes_scanned and elapsed time.
SELECT SYSTEM$CLUSTERING_INFORMATION('RAW.DAY5_ORDERS','(ORDER_DATE)');
SELECT SYSTEM$CLUSTERING_INFORMATION('RAW.DAY5_ORDERS_MIXED','(ORDER_DATE)');
-- Clustering key is not a traditional index. Automatic clustering can cost credits.
-- Optional ONLY after reviewing cost and privileges:
-- ALTER TABLE RAW.DAY5_ORDERS_MIXED CLUSTER BY (ORDER_DATE);
-- ALTER TABLE RAW.DAY5_ORDERS_MIXED SUSPEND RECLUSTER;

-- 5. Persisted result cache: execute exactly the same SELECT twice.
ALTER SESSION SET USE_CACHED_RESULT = TRUE;
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_RESULT_CACHE';
SELECT order_date,SUM(quantity*unit_price) AS revenue FROM RAW.DAY5_ORDERS GROUP BY 1 ORDER BY 1;
SET cache_first_qid = LAST_QUERY_ID();
SELECT order_date,SUM(quantity*unit_price) AS revenue FROM RAW.DAY5_ORDERS GROUP BY 1 ORDER BY 1;
SET cache_second_qid = LAST_QUERY_ID();
-- Reuse is conditional; compare profile and bytes scanned, not only elapsed time.

-- 6. Warehouse local cache: disable persisted result reuse, run twice.
ALTER SESSION SET USE_CACHED_RESULT = FALSE;
ALTER SESSION SET QUERY_TAG = 'WEEK17_DAY5_WAREHOUSE_CACHE';
SELECT SUM(quantity*unit_price) FROM RAW.DAY5_ORDERS;
SET local_first_qid = LAST_QUERY_ID();
SELECT SUM(quantity*unit_price) FROM RAW.DAY5_ORDERS;
SET local_second_qid = LAST_QUERY_ID();
-- Compare PERCENTAGE_SCANNED_FROM_CACHE. A suspended warehouse loses local cache.
-- Do not assume the first query is cold; previous sections may warm the cache.

-- 7. Query History: near-real-time session history, no ACCOUNT_USAGE required.
SELECT query_id,query_tag,warehouse_size,total_elapsed_time,execution_time,
       bytes_scanned,partitions_scanned,partitions_total,
       ROUND(100*partitions_scanned/NULLIF(partitions_total,0),2) AS pct_partitions_scanned,
       percentage_scanned_from_cache,bytes_spilled_to_local_storage,
       bytes_spilled_to_remote_storage
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION(RESULT_LIMIT=>200))
WHERE query_id IN ($join_qid,$full_qid,$pruned_qid,$mixed_qid,
 $cache_first_qid,$cache_second_qid,$local_first_qid,$local_second_qid)
ORDER BY start_time;
-- Record actual measurements; no guaranteed speedup or pruning ratio.

-- 8. Scale up vs scale out (optional, disabled by default).
-- Scale up: larger warehouse for resource-intensive queries.
-- Scale out: multi-cluster warehouse for concurrency; edition restrictions apply.
-- Optional isolated test, only with permission and budget:
-- CREATE WAREHOUSE DAY5_BENCH_WH WAREHOUSE_SIZE='SMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
-- USE WAREHOUSE DAY5_BENCH_WH;
-- SELECT SUM(quantity*unit_price) FROM RAW.DAY5_ORDERS;
-- ALTER WAREHOUSE DAY5_BENCH_WH SUSPEND;
-- USE WAREHOUSE WEEK17_WH;
-- DROP WAREHOUSE DAY5_BENCH_WH;
-- Compare same query with cache disabled; size alone does not guarantee lower cost.

-- 9. Credits and cost monitoring (optional: requires monitoring privileges).
-- Warehouse metering is hourly, not exact per-query billing; history can lag.
-- SELECT start_time,end_time,warehouse_name,credits_used,credits_used_compute,
--        credits_used_cloud_services
-- FROM TABLE(INFORMATION_SCHEMA.WAREHOUSE_METERING_HISTORY(
--   DATE_RANGE_START=>DATEADD(day,-1,CURRENT_TIMESTAMP()),WAREHOUSE_NAME=>'WEEK17_WH'))
-- ORDER BY start_time DESC;
-- SELECT * FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_ATTRIBUTION_HISTORY
-- WHERE query_id IN ($full_qid,$pruned_qid,$mixed_qid);
-- Attribution history can lag and excludes idle warehouse time and other charges.
-- Resource Monitor example: account admin/authorized role only; not a hard dollar cap.
-- CREATE RESOURCE MONITOR DAY5_LAB_MONITOR WITH CREDIT_QUOTA=5 FREQUENCY=MONTHLY START_TIMESTAMP=IMMEDIATELY
-- TRIGGERS ON 80 PERCENT DO NOTIFY ON 100 PERCENT DO SUSPEND_IMMEDIATE;
-- Do not attach to shared WEEK17_WH without approval. Resource monitors do not cover all serverless costs.
-- X-Small standard warehouse nominally 1 credit/hour; actual price depends on contract.
-- Compute billed per second with a 60-second minimum each time warehouse starts.

-- 10. Final validation and cleanup.
SELECT IFF(COUNT(*)=1000000 AND COUNT(DISTINCT order_id)=1000000
 AND SUM(quantity)=3000000 AND SUM(quantity*unit_price)=180500000,'PASS','FAIL') AS validation
FROM RAW.DAY5_ORDERS;
-- Check that prior lab tables remain unchanged by Day 5.
SELECT COUNT(*) AS day4_rows,SUM(quantity*unit_price) AS day4_revenue FROM RAW.DAY4_ORDERS;
ALTER SESSION UNSET USE_CACHED_RESULT;
ALTER SESSION UNSET QUERY_TAG;
-- Optional cleanup after recording results (removes only Day 5 test tables):
-- DROP TABLE RAW.DAY5_ORDERS_MIXED;
-- DROP TABLE RAW.DAY5_ORDERS;
-- Run only if you own/manage this warehouse and no other work is using it:
-- ALTER WAREHOUSE WEEK17_WH SET AUTO_SUSPEND=60 AUTO_RESUME=TRUE;
-- ALTER WAREHOUSE WEEK17_WH SUSPEND;
-- Portfolio: record query IDs, actual elapsed time, partitions scanned/total,
-- bytes scanned, cache behavior, warehouse size, and cost observations.
