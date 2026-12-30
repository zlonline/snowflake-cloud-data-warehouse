-- Week 17 Day 6 | Integrate staged CDC with SCD2 dimensions, fact and mart.
-- Run after Day 4 task graph has completed successfully and been suspended.
-- Isolated DAY6 tables. Replaying the same fixture is safe; no concurrent writers.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
ALTER SESSION SET ERROR_ON_NONDETERMINISTIC_MERGE=TRUE;
ALTER SESSION SET QUERY_TAG='WEEK17_DAY6';

-- 1. Verify upstream Day 4 baseline before initializing the new pipeline.
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; invalid_baseline EXCEPTION(-20060,'Day 4 baseline not ready: expected 4 lines, 10 units, 4150 revenue and empty stream');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (
 SELECT COUNT(*) n, SUM(quantity) units, SUM(quantity*unit_price) revenue FROM STAGING.DAY4_ORDERS
 ) WHERE n<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>4150;
 IF (bad>0) THEN RAISE invalid_baseline; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY4_ORDERS_STREAM;
 IF (bad>0) THEN RAISE invalid_baseline; END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS RAW.DAY6_ORDERS AS SELECT * FROM STAGING.DAY4_ORDERS;
CREATE TABLE IF NOT EXISTS STAGING.DAY6_ORDERS AS SELECT * FROM RAW.DAY6_ORDERS;
CREATE STREAM IF NOT EXISTS RAW.DAY6_ORDERS_STREAM ON TABLE RAW.DAY6_ORDERS;
CREATE TABLE IF NOT EXISTS DW.DAY6_FACT_SALES LIKE DW.FACT_SALES_SCD2;
CREATE TABLE IF NOT EXISTS AUDIT.DAY6_RUN_LOG (
  run_id VARCHAR, run_at TIMESTAMP_LTZ, status VARCHAR,
  staging_rows NUMBER, fact_rows NUMBER, fact_revenue NUMBER(18,2)
);
CREATE OR REPLACE VIEW MART.DAY6_DAILY_SALES AS
SELECT d.full_date AS sales_date, COUNT(*) AS order_lines, COUNT(DISTINCT f.order_id) AS order_count,
       SUM(f.quantity) AS units, SUM(f.sales_amount) AS revenue
FROM DW.DAY6_FACT_SALES f JOIN DW.DIM_DATE d ON f.date_key=d.date_key GROUP BY 1;
CREATE OR REPLACE VIEW MART.DAY6_CUSTOMER_SALES AS
SELECT c.customer_id,c.customer_name,c.region,SUM(f.sales_amount) AS revenue
FROM DW.DAY6_FACT_SALES f JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key GROUP BY 1,2,3;

-- 2. The stream, staging MERGE, version-aware dimensional lookup, fact sync
-- and success audit commit together. A failure rolls them all back.
-- Failure details are visible in Query History; success audit is transactional.
-- Fact lookup is a full reconciliation for this small training data set.
CREATE OR REPLACE PROCEDURE STAGING.DAY6_REFRESH()
RETURNS VARCHAR LANGUAGE SQL EXECUTE AS OWNER AS
$$
DECLARE
 bad NUMBER;
 invalid_data EXCEPTION (-20061,'Invalid source data, duplicate keys or ambiguous dimension match');
BEGIN
 BEGIN TRANSACTION;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS
 WHERE order_id IS NULL OR line_id IS NULL OR customer_id IS NULL OR product_id IS NULL
 OR store_id IS NULL OR order_date IS NULL OR quantity IS NULL OR quantity<=0 OR unit_price IS NULL OR unit_price<0;
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM RAW.DAY6_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM STAGING.DAY6_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM DW.DAY6_FACT_SALES GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;

 MERGE INTO STAGING.DAY6_ORDERS t USING (
   SELECT k.order_id,k.line_id,r.customer_id,r.product_id,r.store_id,r.order_date,r.quantity,r.unit_price,
          IFF(r.order_id IS NULL,'DELETE','UPSERT') op
   FROM (SELECT DISTINCT order_id,line_id FROM RAW.DAY6_ORDERS_STREAM) k
   LEFT JOIN RAW.DAY6_ORDERS r ON k.order_id=r.order_id AND k.line_id=r.line_id
 ) s ON t.order_id=s.order_id AND t.line_id=s.line_id
 WHEN MATCHED AND s.op='DELETE' THEN DELETE
 WHEN MATCHED AND s.op='UPSERT' THEN UPDATE SET customer_id=s.customer_id,product_id=s.product_id,store_id=s.store_id,order_date=s.order_date,quantity=s.quantity,unit_price=s.unit_price
 WHEN NOT MATCHED AND s.op='UPSERT' THEN INSERT(order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price)
 VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);

 MERGE INTO DW.DIM_DATE t USING (SELECT DISTINCT order_date FROM STAGING.DAY6_ORDERS) s
 ON t.full_date=s.order_date WHEN NOT MATCHED THEN INSERT(date_key,full_date,year,month,day)
 VALUES(TO_NUMBER(TO_CHAR(s.order_date,'YYYYMMDD')),s.order_date,YEAR(s.order_date),MONTH(s.order_date),DAY(s.order_date));

 SELECT COUNT(*) INTO :bad FROM (
 SELECT o.order_id,o.line_id FROM STAGING.DAY6_ORDERS o
 LEFT JOIN DW.DIM_CUSTOMER_SCD2 c ON o.customer_id=c.customer_id AND o.order_date>=c.start_date
 AND (c.end_date IS NULL OR o.order_date<c.end_date)
 LEFT JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id
 LEFT JOIN DW.DIM_STORE s ON o.store_id=s.store_id
 LEFT JOIN DW.DIM_DATE d ON o.order_date=d.full_date
 GROUP BY 1,2 HAVING COUNT(*)<>1 OR COUNT(c.customer_key)<>1 OR COUNT(p.product_key)<>1
 OR COUNT(s.store_key)<>1 OR COUNT(d.date_key)<>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;

 MERGE INTO DW.DAY6_FACT_SALES t USING (
 SELECT o.order_id,o.line_id,c.customer_key,p.product_key,s.store_key,d.date_key,o.quantity,o.unit_price,
 CAST(o.quantity*o.unit_price AS NUMBER(18,2)) sales_amount
 FROM STAGING.DAY6_ORDERS o JOIN DW.DIM_CUSTOMER_SCD2 c ON o.customer_id=c.customer_id
 AND o.order_date>=c.start_date AND (c.end_date IS NULL OR o.order_date<c.end_date)
 JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id JOIN DW.DIM_STORE s ON o.store_id=s.store_id
 JOIN DW.DIM_DATE d ON o.order_date=d.full_date
 ) x ON t.order_id=x.order_id AND t.line_id=x.line_id
 WHEN MATCHED AND (t.customer_key IS DISTINCT FROM x.customer_key OR t.product_key IS DISTINCT FROM x.product_key
 OR t.store_key IS DISTINCT FROM x.store_key OR t.date_key IS DISTINCT FROM x.date_key
 OR t.quantity IS DISTINCT FROM x.quantity OR t.unit_price IS DISTINCT FROM x.unit_price OR t.sales_amount IS DISTINCT FROM x.sales_amount)
 THEN UPDATE SET customer_key=x.customer_key,product_key=x.product_key,store_key=x.store_key,date_key=x.date_key,quantity=x.quantity,unit_price=x.unit_price,sales_amount=x.sales_amount
 WHEN NOT MATCHED THEN INSERT(order_id,line_id,customer_key,product_key,store_key,date_key,quantity,unit_price,sales_amount)
 VALUES(x.order_id,x.line_id,x.customer_key,x.product_key,x.store_key,x.date_key,x.quantity,x.unit_price,x.sales_amount);

 DELETE FROM DW.DAY6_FACT_SALES f WHERE NOT EXISTS (
 SELECT 1 FROM STAGING.DAY6_ORDERS s WHERE f.order_id=s.order_id AND f.line_id=s.line_id);
 INSERT INTO AUDIT.DAY6_RUN_LOG
 SELECT UUID_STRING(),CURRENT_TIMESTAMP(),'SUCCESS',(SELECT COUNT(*) FROM STAGING.DAY6_ORDERS),
 COUNT(*),COALESCE(SUM(sales_amount),0) FROM DW.DAY6_FACT_SALES;
 COMMIT;
 RETURN 'SUCCESS';
EXCEPTION
 WHEN OTHER THEN ROLLBACK; RAISE;
END;
$$;

-- 3. Load a deterministic delta file. Self-contained Snowsight path:
-- unload fixture data to the existing stage, then COPY to a fresh temp table.
-- Alternative: upload sample_data/orders_day6_delta.csv to the day6/ prefix
-- and skip the unload statement. Do not load both.
COPY INTO @RAW.DAY3_SALES_STAGE/day6/orders_day6_delta.csv FROM (
 SELECT column1::VARCHAR AS operation,column2::NUMBER AS order_id,column3::NUMBER AS line_id,
 column4::NUMBER AS customer_id,column5::NUMBER AS product_id,column6::NUMBER AS store_id,
 column7::VARCHAR AS order_date,column8::NUMBER AS quantity,column9::NUMBER(12,2) AS unit_price
 FROM VALUES ('U',1001,2,101,202,301,'2026-12-01',3,25),
 ('I',1005,1,101,201,301,'2026-12-04',1,900),
 ('D',1003,1,NULL,NULL,NULL,NULL,NULL,NULL)
) FILE_FORMAT=(TYPE=CSV COMPRESSION=NONE FIELD_OPTIONALLY_ENCLOSED_BY='"' NULL_IF=('NULL')) HEADER=TRUE SINGLE=TRUE OVERWRITE=TRUE;

CREATE OR REPLACE TEMP TABLE DAY6_DELTA (
 operation VARCHAR,order_id NUMBER,line_id NUMBER,customer_id NUMBER,product_id NUMBER,store_id NUMBER,
 order_date DATE,quantity NUMBER,unit_price NUMBER(12,2));
COPY INTO DAY6_DELTA FROM @RAW.DAY3_SALES_STAGE/day6/ FILES=('orders_day6_delta.csv')
 FILE_FORMAT=(FORMAT_NAME='RAW.DAY3_CSV_FORMAT') ON_ERROR='ABORT_STATEMENT';

EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; invalid_delta EXCEPTION(-20062,'Invalid Day 6 delta input');
BEGIN
 SELECT COUNT(*) INTO :bad FROM DAY6_DELTA WHERE order_id IS NULL OR line_id IS NULL
 OR operation IS NULL OR operation NOT IN ('I','U','D') OR (operation IN ('I','U') AND
 (customer_id IS NULL OR product_id IS NULL OR store_id IS NULL OR order_date IS NULL OR
 quantity IS NULL OR quantity<=0 OR unit_price IS NULL OR unit_price<0));
 IF (bad>0) THEN RAISE invalid_delta; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM DAY6_DELTA GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_delta; END IF;
END;
$$;
MERGE INTO RAW.DAY6_ORDERS t USING DAY6_DELTA s ON t.order_id=s.order_id AND t.line_id=s.line_id
WHEN MATCHED AND s.operation='D' THEN DELETE
WHEN MATCHED AND s.operation IN ('I','U') AND (
 t.customer_id IS DISTINCT FROM s.customer_id OR t.product_id IS DISTINCT FROM s.product_id
 OR t.store_id IS DISTINCT FROM s.store_id OR t.order_date IS DISTINCT FROM s.order_date
 OR t.quantity IS DISTINCT FROM s.quantity OR t.unit_price IS DISTINCT FROM s.unit_price)
 THEN UPDATE SET customer_id=s.customer_id,product_id=s.product_id,store_id=s.store_id,order_date=s.order_date,quantity=s.quantity,unit_price=s.unit_price
WHEN NOT MATCHED AND s.operation IN ('I','U') THEN INSERT(order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price)
 VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);

-- 4. Inspect pending CDC, then run the integrated pipeline.
SELECT *,METADATA$ACTION,METADATA$ISUPDATE FROM RAW.DAY6_ORDERS_STREAM;
CALL STAGING.DAY6_REFRESH();

-- 5. Final totals and row reconciliation. Expected 4 lines, 10 units, 3075.00.
SELECT 'RAW' layer,COUNT(*) n,SUM(quantity) units,SUM(quantity*unit_price) revenue FROM RAW.DAY6_ORDERS
UNION ALL SELECT 'STAGING',COUNT(*),SUM(quantity),SUM(quantity*unit_price) FROM STAGING.DAY6_ORDERS
UNION ALL SELECT 'FACT',COUNT(*),SUM(quantity),SUM(sales_amount) FROM DW.DAY6_FACT_SALES
UNION ALL SELECT 'MART',SUM(order_lines),SUM(units),SUM(revenue) FROM MART.DAY6_DAILY_SALES;
SELECT * FROM MART.DAY6_DAILY_SALES ORDER BY sales_date;
SELECT * FROM MART.DAY6_CUSTOMER_SALES ORDER BY customer_id,region;
SELECT * FROM AUDIT.DAY6_RUN_LOG ORDER BY run_at DESC;
SELECT COUNT(*) AS pending_changes FROM RAW.DAY6_ORDERS_STREAM;
ALTER SESSION UNSET QUERY_TAG;

-- Run tests/ in order to assert expected totals, rollback and replay.
-- Schedule DAY6_REFRESH only after designing a separate ingestion trigger and
-- reviewing concurrent writes; this lab deliberately runs synchronously.
