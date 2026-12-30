-- Week 17 Day 2 | Snowflake SCD Type 1, Type 2 and Sales Data Mart
-- Prerequisite: run 01_data_warehouse_dimensional_model.sql successfully.
-- Dedicated learning environment only. Run sections in order in one session.
-- Day 1 tables are preserved. Sample change: David moves from Ontario to Quebec
-- effective 2026-12-02. This script supports rerunning the same sample batch.
USE WAREHOUSE WEEK17_WH;
USE DATABASE WEEK17_SALES_DW;
CREATE SCHEMA IF NOT EXISTS MART;
USE SCHEMA DW;
ALTER SESSION SET ERROR_ON_NONDETERMINISTIC_MERGE = TRUE;

-- 1. Create independent customer dimensions.
CREATE TABLE IF NOT EXISTS DW.DIM_CUSTOMER_SCD1 (
    customer_key NUMBER AUTOINCREMENT PRIMARY KEY,
    customer_id NUMBER NOT NULL UNIQUE,
    customer_name VARCHAR, region VARCHAR
);
CREATE TABLE IF NOT EXISTS DW.DIM_CUSTOMER_SCD2 (
    customer_key NUMBER AUTOINCREMENT PRIMARY KEY,
    customer_id NUMBER NOT NULL,
    customer_name VARCHAR, region VARCHAR,
    start_date DATE NOT NULL, end_date DATE,
    is_current BOOLEAN NOT NULL,
    UNIQUE(customer_id, start_date)
);

-- 2. Seed baseline once per business key; never overwrite history on rerun.
MERGE INTO DW.DIM_CUSTOMER_SCD1 t USING RAW.CUSTOMERS s
ON t.customer_id = s.customer_id
WHEN NOT MATCHED THEN INSERT(customer_id,customer_name,region)
VALUES(s.customer_id,s.customer_name,s.region);

INSERT INTO DW.DIM_CUSTOMER_SCD2
    (customer_id,customer_name,region,start_date,end_date,is_current)
SELECT s.customer_id,s.customer_name,s.region,'2026-12-01'::DATE,NULL,TRUE
FROM RAW.CUSTOMERS s
WHERE NOT EXISTS (SELECT 1 FROM DW.DIM_CUSTOMER_SCD2 t WHERE t.customer_id=s.customer_id);

-- 3. Simulate one incoming batch without changing Day 1 RAW data.
CREATE OR REPLACE TEMP TABLE CUSTOMER_CHANGES AS
SELECT column1::NUMBER AS customer_id, column2::VARCHAR AS customer_name,
       column3::VARCHAR AS region, TO_DATE(column4) AS effective_date
FROM VALUES (101,'David','Quebec','2026-12-02');

-- 4. SCD Type 1: overwrite changed attributes; retain surrogate key.
MERGE INTO DW.DIM_CUSTOMER_SCD1 t USING CUSTOMER_CHANGES s
ON t.customer_id=s.customer_id
WHEN MATCHED AND (t.customer_name IS DISTINCT FROM s.customer_name
                  OR t.region IS DISTINCT FROM s.region)
THEN UPDATE SET customer_name=s.customer_name,region=s.region
WHEN NOT MATCHED THEN INSERT(customer_id,customer_name,region)
VALUES(s.customer_id,s.customer_name,s.region);
SELECT * FROM DW.DIM_CUSTOMER_SCD1 ORDER BY customer_id;

-- 5. SCD Type 2: validate input, expire old version and insert new version.
-- Half-open validity interval: [start_date, end_date).
-- Scope: one event per customer per batch, date grain, forward-only changes.
-- Late-arriving historical corrections require a separate interval-splitting design.
EXECUTE IMMEDIATE $$
DECLARE
    bad NUMBER;
    invalid_batch EXCEPTION (-20002,'Invalid SCD2 batch: duplicate, null or out-of-order event');
BEGIN
    SELECT COUNT(*) INTO :bad FROM CUSTOMER_CHANGES
    WHERE customer_id IS NULL OR effective_date IS NULL;
    IF (bad > 0) THEN RAISE invalid_batch; END IF;
    SELECT COUNT(*) INTO :bad FROM (
        SELECT customer_id FROM CUSTOMER_CHANGES GROUP BY customer_id HAVING COUNT(*) > 1
    );
    IF (bad > 0) THEN RAISE invalid_batch; END IF;
    SELECT COUNT(*) INTO :bad FROM (
        SELECT customer_id FROM DW.DIM_CUSTOMER_SCD2 GROUP BY customer_id
        HAVING COUNT_IF(is_current) <> 1
    );
    IF (bad > 0) THEN RAISE invalid_batch; END IF;
    SELECT COUNT(*) INTO :bad FROM CUSTOMER_CHANGES s
    JOIN DW.DIM_CUSTOMER_SCD2 t ON t.customer_id=s.customer_id AND t.is_current
    WHERE s.effective_date < t.start_date OR
          (s.effective_date = t.start_date AND
           (t.customer_name IS DISTINCT FROM s.customer_name OR t.region IS DISTINCT FROM s.region));
    IF (bad > 0) THEN RAISE invalid_batch; END IF;
END;
$$;

-- Stage only genuinely new or changed customers BEFORE closing old versions.
CREATE OR REPLACE TEMP TABLE SCD2_PENDING AS
SELECT s.*, t.customer_key AS old_customer_key
FROM CUSTOMER_CHANGES s
LEFT JOIN DW.DIM_CUSTOMER_SCD2 t ON s.customer_id=t.customer_id AND t.is_current
WHERE t.customer_key IS NULL OR t.customer_name IS DISTINCT FROM s.customer_name
   OR t.region IS DISTINCT FROM s.region;

-- Run both DML statements atomically. No DDL inside the transaction.
EXECUTE IMMEDIATE $$
BEGIN
    BEGIN TRANSACTION;
    UPDATE DW.DIM_CUSTOMER_SCD2 t
    SET end_date=s.effective_date,is_current=FALSE
    FROM SCD2_PENDING s
    WHERE t.customer_key=s.old_customer_key AND t.is_current;
    INSERT INTO DW.DIM_CUSTOMER_SCD2
        (customer_id,customer_name,region,start_date,end_date,is_current)
    SELECT customer_id,customer_name,region,effective_date,NULL,TRUE
    FROM SCD2_PENDING;
    COMMIT;
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        RAISE;
END;
$$;
SELECT * FROM DW.DIM_CUSTOMER_SCD2 ORDER BY customer_id,start_date;
-- Expected: David Ontario [Dec 1, Dec 2), David Quebec [Dec 2, open),
-- Emma Quebec [Dec 1, open). On rerun SCD2_PENDING contains zero rows.

-- 6. Historical fact lookup: one row per order line, as in Day 1.
-- Do not replace Day 1 FACT_SALES or mix keys from different dimensions.
CREATE TABLE IF NOT EXISTS DW.FACT_SALES_SCD2 (
    sales_key NUMBER AUTOINCREMENT PRIMARY KEY,
    order_id NUMBER NOT NULL, line_id NUMBER NOT NULL,
    customer_key NUMBER NOT NULL REFERENCES DW.DIM_CUSTOMER_SCD2(customer_key),
    product_key NUMBER NOT NULL REFERENCES DW.DIM_PRODUCT(product_key),
    store_key NUMBER NOT NULL REFERENCES DW.DIM_STORE(store_key),
    date_key NUMBER NOT NULL REFERENCES DW.DIM_DATE(date_key),
    quantity NUMBER, unit_price NUMBER(12,2), sales_amount NUMBER(18,2),
    UNIQUE(order_id,line_id)
);
CREATE OR REPLACE TEMP TABLE FACT_LOOKUP AS
SELECT o.order_id,o.line_id,c.customer_key,p.product_key,s.store_key,d.date_key,
       o.quantity,o.unit_price,CAST(o.quantity*o.unit_price AS NUMBER(18,2)) AS sales_amount
FROM RAW.ORDERS o
LEFT JOIN DW.DIM_CUSTOMER_SCD2 c ON o.customer_id=c.customer_id
    AND o.order_date >= c.start_date AND (o.order_date < c.end_date OR c.end_date IS NULL)
LEFT JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id
LEFT JOIN DW.DIM_STORE s ON o.store_id=s.store_id
LEFT JOIN DW.DIM_DATE d ON o.order_date=d.full_date;

EXECUTE IMMEDIATE $$
DECLARE
    bad NUMBER;
    invalid_fact EXCEPTION (-20003,'Missing or ambiguous fact dimension lookup');
BEGIN
    SELECT COUNT(*) INTO :bad FROM (
        SELECT order_id,line_id FROM FACT_LOOKUP GROUP BY order_id,line_id
        HAVING COUNT(*)<>1 OR COUNT(customer_key)<>1 OR COUNT(product_key)<>1
            OR COUNT(store_key)<>1 OR COUNT(date_key)<>1
    );
    IF (bad>0) THEN RAISE invalid_fact; END IF;
END;
$$;
MERGE INTO DW.FACT_SALES_SCD2 t USING FACT_LOOKUP s
ON t.order_id=s.order_id AND t.line_id=s.line_id
WHEN MATCHED AND (t.customer_key IS DISTINCT FROM s.customer_key OR
    t.product_key IS DISTINCT FROM s.product_key OR t.store_key IS DISTINCT FROM s.store_key OR
    t.date_key IS DISTINCT FROM s.date_key OR t.quantity IS DISTINCT FROM s.quantity OR
    t.unit_price IS DISTINCT FROM s.unit_price OR t.sales_amount IS DISTINCT FROM s.sales_amount)
THEN UPDATE SET customer_key=s.customer_key,product_key=s.product_key,store_key=s.store_key,
    date_key=s.date_key,quantity=s.quantity,unit_price=s.unit_price,sales_amount=s.sales_amount
WHEN NOT MATCHED THEN INSERT(order_id,line_id,customer_key,product_key,store_key,date_key,quantity,unit_price,sales_amount)
VALUES(s.order_id,s.line_id,s.customer_key,s.product_key,s.store_key,s.date_key,s.quantity,s.unit_price,s.sales_amount);

-- 7. Data marts: views keep reporting logic reusable without duplicating storage.
CREATE OR REPLACE VIEW MART.MART_DAILY_SALES AS
SELECT d.full_date AS sales_date,COUNT(DISTINCT f.order_id) AS order_count,
       SUM(f.quantity) AS units,SUM(f.sales_amount) AS revenue
FROM DW.FACT_SALES_SCD2 f JOIN DW.DIM_DATE d ON f.date_key=d.date_key GROUP BY 1;
CREATE OR REPLACE VIEW MART.MART_MONTHLY_REVENUE AS
SELECT d.year,d.month,COUNT(DISTINCT f.order_id) AS order_count,SUM(f.sales_amount) AS revenue
FROM DW.FACT_SALES_SCD2 f JOIN DW.DIM_DATE d ON f.date_key=d.date_key GROUP BY 1,2;
CREATE OR REPLACE VIEW MART.MART_CUSTOMER_SALES AS
SELECT c.customer_id,c.customer_name,c.region,SUM(f.sales_amount) AS revenue
FROM DW.FACT_SALES_SCD2 f JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key GROUP BY 1,2,3;
CREATE OR REPLACE VIEW MART.MART_PRODUCT_PERFORMANCE AS
SELECT p.product_id,p.product_name,p.category,SUM(f.quantity) AS units,SUM(f.sales_amount) AS revenue
FROM DW.FACT_SALES_SCD2 f JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key GROUP BY 1,2,3;
SELECT * FROM MART.MART_DAILY_SALES ORDER BY sales_date;
SELECT * FROM MART.MART_MONTHLY_REVENUE ORDER BY year,month;
SELECT * FROM MART.MART_CUSTOMER_SALES ORDER BY customer_id,region;
SELECT * FROM MART.MART_PRODUCT_PERFORMANCE ORDER BY revenue DESC;

-- 8. Validation: each violation query should return zero rows.
SELECT customer_id FROM DW.DIM_CUSTOMER_SCD2 GROUP BY 1 HAVING COUNT_IF(is_current)<>1;
SELECT * FROM DW.DIM_CUSTOMER_SCD2 WHERE (is_current AND end_date IS NOT NULL)
 OR (NOT is_current AND end_date IS NULL) OR end_date<=start_date;
SELECT a.customer_id,a.customer_key,b.customer_key AS overlapping_key
FROM DW.DIM_CUSTOMER_SCD2 a JOIN DW.DIM_CUSTOMER_SCD2 b
ON a.customer_id=b.customer_id AND a.customer_key<b.customer_key
AND (a.end_date IS NULL OR b.start_date<a.end_date)
AND (b.end_date IS NULL OR a.start_date<b.end_date);
SELECT order_id,line_id FROM DW.FACT_SALES_SCD2 GROUP BY 1,2 HAVING COUNT(*)<>1;
SELECT f.order_id,f.line_id FROM DW.FACT_SALES_SCD2 f
LEFT JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key
LEFT JOIN DW.DIM_DATE d ON f.date_key=d.date_key
WHERE c.customer_key IS NULL OR d.date_key IS NULL OR d.full_date<c.start_date
 OR (c.end_date IS NOT NULL AND d.full_date>=c.end_date);

-- Compare current-region reporting (Type 1) with historical-region reporting (Type 2).
-- Expected Type 1: Quebec 3150; Type 2: Ontario 1050, Quebec 2100.
SELECT c.region,SUM(o.quantity*o.unit_price) AS revenue
FROM RAW.ORDERS o JOIN DW.DIM_CUSTOMER_SCD1 c ON o.customer_id=c.customer_id GROUP BY 1;
SELECT c.region,SUM(f.sales_amount) AS revenue
FROM DW.FACT_SALES_SCD2 f JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key GROUP BY 1;
SELECT (SELECT COUNT(*) FROM RAW.ORDERS) AS source_rows,
       (SELECT COUNT(*) FROM DW.FACT_SALES_SCD2) AS fact_rows,
       (SELECT SUM(quantity*unit_price) FROM RAW.ORDERS) AS source_revenue,
       (SELECT SUM(sales_amount) FROM DW.FACT_SALES_SCD2) AS fact_revenue,
       (SELECT SUM(revenue) FROM MART.MART_DAILY_SALES) AS mart_revenue;
-- Expected: 4 source rows, 4 fact rows, all revenue totals 3150.00.
-- Rerun entire script: 2 SCD1 rows, 3 SCD2 rows, 4 fact rows, no new versions.
SELECT (SELECT COUNT(*) FROM DW.DIM_CUSTOMER_SCD1) AS scd1_rows,
       (SELECT COUNT(*) FROM DW.DIM_CUSTOMER_SCD2) AS scd2_rows,
       (SELECT COUNT(*) FROM SCD2_PENDING) AS pending_changes;
-- Optional: suspend dedicated learning warehouse after finishing.
-- ALTER WAREHOUSE WEEK17_WH SUSPEND;
