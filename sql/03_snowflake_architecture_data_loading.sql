-- Week 17 Day 3 | Snowflake Architecture, Stage and Data Loading
-- Run sections in order in Snowsight. Day 1/2 tables are not modified.
-- Requires CREATE privileges on the practice database/schema and warehouse USAGE.
CREATE WAREHOUSE IF NOT EXISTS WEEK17_WH WAREHOUSE_SIZE='XSMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
USE WAREHOUSE WEEK17_WH;
CREATE DATABASE IF NOT EXISTS WEEK17_SALES_DW;
USE DATABASE WEEK17_SALES_DW;
CREATE SCHEMA IF NOT EXISTS RAW;
CREATE SCHEMA IF NOT EXISTS STAGING;
CREATE SCHEMA IF NOT EXISTS DW;
CREATE SCHEMA IF NOT EXISTS MART;
CREATE SCHEMA IF NOT EXISTS AUDIT;
USE SCHEMA RAW;
SHOW WAREHOUSES LIKE 'WEEK17_WH';
SELECT CURRENT_ROLE(), CURRENT_WAREHOUSE(), CURRENT_DATABASE(), CURRENT_SCHEMA();
SHOW GRANTS TO ROLE PUBLIC; -- inspect example role; not a grant

-- 1. File formats and named internal stage
CREATE FILE FORMAT IF NOT EXISTS RAW.DAY3_CSV_FORMAT TYPE=CSV SKIP_HEADER=1 FIELD_OPTIONALLY_ENCLOSED_BY='"' EMPTY_FIELD_AS_NULL=TRUE NULL_IF=('NULL') DATE_FORMAT='YYYY-MM-DD' ERROR_ON_COLUMN_COUNT_MISMATCH=TRUE;
CREATE FILE FORMAT IF NOT EXISTS RAW.DAY3_PARQUET_FORMAT TYPE=PARQUET;
CREATE STAGE IF NOT EXISTS RAW.DAY3_SALES_STAGE FILE_FORMAT=RAW.DAY3_CSV_FORMAT;
DESC STAGE RAW.DAY3_SALES_STAGE;
DESC FILE FORMAT RAW.DAY3_CSV_FORMAT;

-- 2. Generate practice CSV files directly in the stage using COPY INTO location.
-- This avoids local PUT restrictions in Snowsight. Values match Day 1 exactly.
-- OVERWRITE only affects these dedicated practice files. Run this section once
-- for the duplicate-load exercise; rerun section 4 alone to test load history.
COPY INTO @RAW.DAY3_SALES_STAGE/customers/customers.csv FROM (
 SELECT column1 AS customer_id,column2 AS customer_name,column3 AS region FROM VALUES (101,'David','Ontario'),(102,'Emma','Quebec')
) FILE_FORMAT=(TYPE=CSV FIELD_OPTIONALLY_ENCLOSED_BY='"' COMPRESSION=NONE) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;
COPY INTO @RAW.DAY3_SALES_STAGE/products/products.csv FROM (
 SELECT column1 AS product_id,column2 AS product_name,column3 AS category FROM VALUES (201,'Laptop','Electronics'),(202,'Mouse','Accessories')
) FILE_FORMAT=(TYPE=CSV FIELD_OPTIONALLY_ENCLOSED_BY='"' COMPRESSION=NONE) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;
COPY INTO @RAW.DAY3_SALES_STAGE/stores/stores.csv FROM (
 SELECT column1 AS store_id,column2 AS store_name,column3 AS city FROM VALUES (301,'East Store','Pickering'),(302,'West Store','Toronto')
) FILE_FORMAT=(TYPE=CSV FIELD_OPTIONALLY_ENCLOSED_BY='"' COMPRESSION=NONE) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;
COPY INTO @RAW.DAY3_SALES_STAGE/orders/orders.csv FROM (
 SELECT column1 AS order_id,column2 AS line_id,column3 AS customer_id,column4 AS product_id,column5 AS store_id,column6 AS order_date,column7 AS quantity,column8 AS unit_price FROM VALUES (1001,1,101,201,301,'2026-12-01',1,1000),(1001,2,101,202,301,'2026-12-01',2,25),(1002,1,102,202,302,'2026-12-02',4,25),(1003,1,101,201,302,'2026-12-02',2,1000)
) FILE_FORMAT=(TYPE=CSV FIELD_OPTIONALLY_ENCLOSED_BY='"' COMPRESSION=NONE) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;
LIST @RAW.DAY3_SALES_STAGE;
SELECT METADATA$FILENAME, METADATA$FILE_ROW_NUMBER, $1,$2,$3,$4,$5,$6,$7,$8 FROM @RAW.DAY3_SALES_STAGE/orders/ (FILE_FORMAT=>'RAW.DAY3_CSV_FORMAT');
-- Alternative: upload local CSV through Snowsight stage UI, or PUT via SnowSQL:
-- PUT file:///C:/data/orders.csv @RAW.DAY3_SALES_STAGE/orders/ AUTO_COMPRESS=FALSE;

-- 3. Dedicated landing tables: preserve Day 1/2 RAW tables and SCD history.
CREATE TABLE IF NOT EXISTS RAW.DAY3_CUSTOMERS(customer_id NUMBER,customer_name VARCHAR,region VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.DAY3_PRODUCTS(product_id NUMBER,product_name VARCHAR,category VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.DAY3_STORES(store_id NUMBER,store_name VARCHAR,city VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.DAY3_ORDERS(order_id NUMBER,line_id NUMBER,customer_id NUMBER,product_id NUMBER,store_id NUMBER,order_date DATE,quantity NUMBER,unit_price NUMBER(12,2));
-- 4. Validate and load. Validation mode does not insert rows.
COPY INTO RAW.DAY3_ORDERS FROM @RAW.DAY3_SALES_STAGE/orders/ FILES=('orders.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') VALIDATION_MODE='RETURN_ALL_ERRORS';
COPY INTO RAW.DAY3_CUSTOMERS FROM @RAW.DAY3_SALES_STAGE/customers/ FILES=('customers.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT' FORCE=FALSE;
COPY INTO RAW.DAY3_PRODUCTS FROM @RAW.DAY3_SALES_STAGE/products/ FILES=('products.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT' FORCE=FALSE;
COPY INTO RAW.DAY3_STORES FROM @RAW.DAY3_SALES_STAGE/stores/ FILES=('stores.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT' FORCE=FALSE;
COPY INTO RAW.DAY3_ORDERS FROM @RAW.DAY3_SALES_STAGE/orders/ FILES=('orders.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT' FORCE=FALSE;
-- Repeat without overwriting staged file: expected no additional rows.
COPY INTO RAW.DAY3_ORDERS FROM @RAW.DAY3_SALES_STAGE/orders/ FILES=('orders.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT' FORCE=FALSE;
SELECT * FROM TABLE(INFORMATION_SCHEMA.COPY_HISTORY(TABLE_NAME=>'RAW.DAY3_ORDERS',START_TIME=>DATEADD('hour',-24,CURRENT_TIMESTAMP()))) ORDER BY LAST_LOAD_TIME DESC;
-- COPY load metadata has finite retention; FORCE=TRUE can create duplicates.
-- File-level deduplication is not business-key idempotency.

-- 5. Bad-file exercise: validation returns errors without loading bad records.
COPY INTO @RAW.DAY3_SALES_STAGE/rejected/bad_orders.csv FROM (
 SELECT 'BAD_ID' AS order_id,1 AS line_id,101 AS customer_id,201 AS product_id,301 AS store_id,'2026-12-01' AS order_date,1 AS quantity,1000 AS unit_price
) FILE_FORMAT=(TYPE=CSV COMPRESSION=NONE) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;
COPY INTO RAW.DAY3_ORDERS FROM @RAW.DAY3_SALES_STAGE/rejected/ FILES=('bad_orders.csv') FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') VALIDATION_MODE='RETURN_ALL_ERRORS';

-- 6. Parquet exercise: unload CSV landing data as Parquet and load separately.
COPY INTO @RAW.DAY3_SALES_STAGE/parquet/orders FROM (
 SELECT order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price FROM RAW.DAY3_ORDERS
) FILE_FORMAT=(TYPE=PARQUET COMPRESSION=SNAPPY) HEADER=TRUE OVERWRITE=TRUE;
LIST @RAW.DAY3_SALES_STAGE/parquet/;
CREATE OR REPLACE TEMP TABLE DAY3_PARQUET_CHECK LIKE RAW.DAY3_ORDERS;
COPY INTO DAY3_PARQUET_CHECK FROM @RAW.DAY3_SALES_STAGE/parquet/ FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_PARQUET_FORMAT') MATCH_BY_COLUMN_NAME=CASE_INSENSITIVE ON_ERROR='ABORT_STATEMENT';
SELECT COUNT(*) rows_loaded,SUM(quantity*unit_price) revenue FROM DAY3_PARQUET_CHECK;

-- 7. Staging validation and business-key MERGE (insert/update, not delete).
CREATE TABLE IF NOT EXISTS STAGING.DAY3_ORDERS LIKE RAW.DAY3_ORDERS;
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; invalid_data EXCEPTION (-20003,'Day 3 invalid or duplicate source data');
BEGIN
 SELECT COUNT(*) INTO :bad FROM RAW.DAY3_ORDERS WHERE order_id IS NULL OR line_id IS NULL OR customer_id IS NULL OR product_id IS NULL OR store_id IS NULL OR order_date IS NULL OR quantity IS NULL OR quantity<=0 OR unit_price IS NULL OR unit_price<0;
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM RAW.DAY3_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT o.order_id,o.line_id FROM RAW.DAY3_ORDERS o LEFT JOIN RAW.DAY3_CUSTOMERS c ON o.customer_id=c.customer_id LEFT JOIN RAW.DAY3_PRODUCTS p ON o.product_id=p.product_id LEFT JOIN RAW.DAY3_STORES s ON o.store_id=s.store_id GROUP BY 1,2 HAVING COUNT(*)<>1 OR COUNT(c.customer_id)<>1 OR COUNT(p.product_id)<>1 OR COUNT(s.store_id)<>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
END;
$$;
MERGE INTO STAGING.DAY3_ORDERS t USING RAW.DAY3_ORDERS s ON t.order_id=s.order_id AND t.line_id=s.line_id
WHEN MATCHED AND (t.customer_id IS DISTINCT FROM s.customer_id OR t.product_id IS DISTINCT FROM s.product_id OR t.store_id IS DISTINCT FROM s.store_id OR t.order_date IS DISTINCT FROM s.order_date OR t.quantity IS DISTINCT FROM s.quantity OR t.unit_price IS DISTINCT FROM s.unit_price) THEN UPDATE SET customer_id=s.customer_id,product_id=s.product_id,store_id=s.store_id,order_date=s.order_date,quantity=s.quantity,unit_price=s.unit_price
WHEN NOT MATCHED THEN INSERT(order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price) VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);
SELECT 'RAW' layer,COUNT(*) rows_loaded,COUNT(DISTINCT order_id) orders,SUM(quantity) units,SUM(quantity*unit_price) revenue FROM RAW.DAY3_ORDERS
UNION ALL SELECT 'STAGING',COUNT(*),COUNT(DISTINCT order_id),SUM(quantity),SUM(quantity*unit_price) FROM STAGING.DAY3_ORDERS;
-- Expected each: 4 rows, 3 orders, 9 units, 3150.00 revenue.
SELECT 'CUSTOMERS' entity,COUNT(*) rows_loaded FROM RAW.DAY3_CUSTOMERS UNION ALL SELECT 'PRODUCTS',COUNT(*) FROM RAW.DAY3_PRODUCTS UNION ALL SELECT 'STORES',COUNT(*) FROM RAW.DAY3_STORES;

-- 8. Optional ADLS External Stage / Snowpipe templates (NOT executed).
-- Requires administrator-created Azure storage integration, consent, RBAC,
-- allowed storage locations, and Azure Event Grid / notification integration.
-- CREATE STAGE RAW.DAY3_ADLS_STAGE URL='azure://<account>.blob.core.windows.net/<container>/<path>/' STORAGE_INTEGRATION=<storage_integration> FILE_FORMAT=RAW.DAY3_CSV_FORMAT;
-- LIST @RAW.DAY3_ADLS_STAGE;
-- CREATE PIPE RAW.DAY3_ORDERS_PIPE AUTO_INGEST=TRUE INTEGRATION='<notification_integration>' AS COPY INTO RAW.DAY3_ORDERS FROM @RAW.DAY3_ADLS_STAGE FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT');
-- SELECT SYSTEM$PIPE_STATUS('WEEK17_SALES_DW.RAW.DAY3_ORDERS_PIPE');
-- Use a separate landing table for actual pipe testing to avoid mixing batches.
-- Snowpipe uses serverless compute; warehouse suspension does not stop pipe charges.

-- 9. Cost control. No automatic DROP/TRUNCATE of persistent tables.
ALTER WAREHOUSE WEEK17_WH SUSPEND;
-- For a fresh exercise only, manually truncate dedicated DAY3 landing/staging
-- tables and clear dedicated stage files if needed. Never truncate Day 1/2 tables.
