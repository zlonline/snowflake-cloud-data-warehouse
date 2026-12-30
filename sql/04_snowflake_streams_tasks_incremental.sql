-- Week 17 Day 4 | Snowflake Streams + Tasks + Incremental Processing
-- Run sections in order in Snowsight. Day 3 must be completed.
-- Dedicated DAY4 objects only. Section 1 resets this lab and its history.
-- Requires warehouse USAGE, object creation privileges and EXECUTE TASK
-- granted to the task owner role. Run task exercises manually to limit cost.
USE WAREHOUSE WEEK17_WH;
USE DATABASE WEEK17_SALES_DW;
USE SCHEMA RAW;

-- 1. Initialize isolated lab. Drop child task before root task on rerun.
DROP TASK IF EXISTS STAGING.DAY4_REPORT_TASK;
DROP TASK IF EXISTS STAGING.DAY4_MERGE_TASK;
DROP STREAM IF EXISTS RAW.DAY4_ORDERS_STREAM;
DROP STREAM IF EXISTS RAW.DAY4_APPEND_STREAM;
CREATE OR REPLACE TABLE RAW.DAY4_ORDERS AS SELECT * FROM RAW.DAY3_ORDERS;
CREATE OR REPLACE TABLE STAGING.DAY4_ORDERS AS SELECT * FROM RAW.DAY4_ORDERS;
CREATE OR REPLACE STREAM RAW.DAY4_ORDERS_STREAM ON TABLE RAW.DAY4_ORDERS;
CREATE OR REPLACE STREAM RAW.DAY4_APPEND_STREAM ON TABLE RAW.DAY4_ORDERS APPEND_ONLY=TRUE;
CREATE OR REPLACE VIEW MART.DAY4_DAILY_SALES AS
SELECT order_date, COUNT(*) AS order_lines, SUM(quantity) AS units,
       SUM(quantity*unit_price) AS revenue
FROM STAGING.DAY4_ORDERS GROUP BY order_date;
CREATE OR REPLACE TABLE AUDIT.DAY4_REPORT_LOG(run_at TIMESTAMP_LTZ, row_count NUMBER, revenue NUMBER(18,2));
SELECT COUNT(*) AS rows_loaded,SUM(quantity*unit_price) AS revenue FROM STAGING.DAY4_ORDERS;
-- Expected: 4 rows, 3150.00.

-- 2. Simulate INSERT / UPDATE / DELETE. Business key is (order_id,line_id).
INSERT INTO RAW.DAY4_ORDERS VALUES (1004,1,102,202,302,'2026-12-03',3,25);
UPDATE RAW.DAY4_ORDERS SET quantity=2 WHERE order_id=1001 AND line_id=1;
DELETE FROM RAW.DAY4_ORDERS WHERE order_id=1002 AND line_id=1;

-- 3. Inspect stream without consuming it. UPDATE is a DELETE/INSERT pair.
SELECT *,METADATA$ACTION,METADATA$ISUPDATE,METADATA$ROW_ID
FROM RAW.DAY4_ORDERS_STREAM ORDER BY order_id,line_id,METADATA$ACTION;
SELECT *,METADATA$ACTION,METADATA$ISUPDATE FROM RAW.DAY4_APPEND_STREAM;
-- Standard stream: 4 change rows; append-only stream: newly inserted row.
-- Streams track net changes between offsets, not every intermediate event.
SELECT SYSTEM$STREAM_HAS_DATA('RAW.DAY4_ORDERS_STREAM') AS has_data;

-- 4. Atomic incremental MERGE. Assumes immutable business keys and one
-- source row per key. Ignore UPDATE before-images; retain actual deletes.
-- Procedure validates source/target keys before consuming the stream.
CREATE OR REPLACE PROCEDURE STAGING.DAY4_APPLY_CHANGES()
RETURNS VARCHAR LANGUAGE SQL EXECUTE AS OWNER AS
$$
DECLARE
  bad NUMBER;
  invalid_data EXCEPTION (-20004,'Invalid or duplicate order data');
BEGIN
  BEGIN TRANSACTION;
  SELECT COUNT(*) INTO :bad FROM RAW.DAY4_ORDERS
  WHERE order_id IS NULL OR line_id IS NULL OR customer_id IS NULL OR product_id IS NULL OR store_id IS NULL OR order_date IS NULL OR quantity IS NULL OR quantity<=0 OR unit_price IS NULL OR unit_price<0;
  IF (bad>0) THEN RAISE invalid_data; END IF;
  SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM RAW.DAY4_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
  IF (bad>0) THEN RAISE invalid_data; END IF;
  SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM STAGING.DAY4_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
  IF (bad>0) THEN RAISE invalid_data; END IF;
  -- Resolve net changes by affected key against the current source snapshot.
  -- This also handles delete/reinsert of the same business key in a batch.
  MERGE INTO STAGING.DAY4_ORDERS t USING (
    SELECT k.order_id,k.line_id,r.customer_id,r.product_id,r.store_id,
           r.order_date,r.quantity,r.unit_price,
           IFF(r.order_id IS NULL,'DELETE','UPSERT') AS op
    FROM (SELECT DISTINCT order_id,line_id FROM RAW.DAY4_ORDERS_STREAM) k
    LEFT JOIN RAW.DAY4_ORDERS r ON k.order_id=r.order_id AND k.line_id=r.line_id
  ) s ON t.order_id=s.order_id AND t.line_id=s.line_id
  WHEN MATCHED AND s.op='DELETE' THEN DELETE
  WHEN MATCHED AND s.op='UPSERT' THEN UPDATE SET
    customer_id=s.customer_id,product_id=s.product_id,store_id=s.store_id,
    order_date=s.order_date,quantity=s.quantity,unit_price=s.unit_price
  WHEN NOT MATCHED AND s.op='UPSERT' THEN INSERT
    (order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price)
    VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);
  COMMIT;
  RETURN 'SUCCESS';
EXCEPTION
  WHEN OTHER THEN
    ROLLBACK;
    RAISE;
END;
$$;
CALL STAGING.DAY4_APPLY_CHANGES();
SELECT COUNT(*) AS remaining_changes FROM RAW.DAY4_ORDERS_STREAM;
-- Expected: 0. Offset advances only on successful consuming DML commit.
SELECT COUNT(*) AS rows_loaded,SUM(quantity) AS units,SUM(quantity*unit_price) AS revenue FROM STAGING.DAY4_ORDERS;
-- Expected: 4 rows, 9 units, 4125.00 revenue.
CALL STAGING.DAY4_APPLY_CHANGES(); -- Empty batch: no changes to target.

-- 5. Failure and recovery: invalid source row must not consume stream.
INSERT INTO RAW.DAY4_ORDERS VALUES (9999,1,101,201,301,'2026-12-03',-1,1000);
-- Run next CALL separately: expected exception -20004, intentionally commented.
-- CALL STAGING.DAY4_APPLY_CHANGES();
SELECT * FROM RAW.DAY4_ORDERS_STREAM;
UPDATE RAW.DAY4_ORDERS SET quantity=1 WHERE order_id=9999 AND line_id=1;
CALL STAGING.DAY4_APPLY_CHANGES();
DELETE FROM RAW.DAY4_ORDERS WHERE order_id=9999 AND line_id=1;
CALL STAGING.DAY4_APPLY_CHANGES();

-- 6. Tasks: root scheduled every 5 minutes; child records report totals.
-- New tasks are suspended by default. Do not resume root for this manual lab.
CREATE OR REPLACE TASK STAGING.DAY4_MERGE_TASK
 WAREHOUSE=WEEK17_WH SCHEDULE='5 MINUTE'
 WHEN SYSTEM$STREAM_HAS_DATA('RAW.DAY4_ORDERS_STREAM')
 AS CALL STAGING.DAY4_APPLY_CHANGES();
CREATE OR REPLACE TASK STAGING.DAY4_REPORT_TASK
 WAREHOUSE=WEEK17_WH AFTER STAGING.DAY4_MERGE_TASK
 AS INSERT INTO AUDIT.DAY4_REPORT_LOG
 SELECT CURRENT_TIMESTAMP(),COUNT(*),COALESCE(SUM(quantity*unit_price),0) FROM STAGING.DAY4_ORDERS;
ALTER TASK STAGING.DAY4_REPORT_TASK RESUME;
UPDATE RAW.DAY4_ORDERS SET quantity=4 WHERE order_id=1004 AND line_id=1;
EXECUTE TASK STAGING.DAY4_MERGE_TASK;
-- STOP HERE until task graph finishes. EXECUTE TASK is asynchronous.
-- If permission error, ask admin to grant EXECUTE TASK to owner role.
-- Optional scheduled exercise: ALTER TASK STAGING.DAY4_MERGE_TASK RESUME;

-- 7. Run after task graph completes; inspect history and reconcile.
SELECT NAME,STATE,ERROR_MESSAGE,SCHEDULED_TIME,COMPLETED_TIME
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY(SCHEDULED_TIME_RANGE_START=>DATEADD('hour',-1,CURRENT_TIMESTAMP()),RESULT_LIMIT=>100))
WHERE NAME IN ('DAY4_MERGE_TASK','DAY4_REPORT_TASK') ORDER BY SCHEDULED_TIME DESC;
SELECT * FROM AUDIT.DAY4_REPORT_LOG ORDER BY run_at DESC;
SELECT * FROM MART.DAY4_DAILY_SALES ORDER BY order_date;
SELECT 'RAW' AS layer,COUNT(*) AS row_count,SUM(quantity) AS units,SUM(quantity*unit_price) AS revenue FROM RAW.DAY4_ORDERS
UNION ALL SELECT 'STAGING',COUNT(*),SUM(quantity),SUM(quantity*unit_price) FROM STAGING.DAY4_ORDERS;
-- Expected both: 4 rows, 10 units, 4150.00 revenue.
SELECT * FROM RAW.DAY4_ORDERS MINUS SELECT * FROM STAGING.DAY4_ORDERS;
SELECT * FROM STAGING.DAY4_ORDERS MINUS SELECT * FROM RAW.DAY4_ORDERS;
SELECT order_id,line_id,COUNT(*) FROM STAGING.DAY4_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1;
SELECT COUNT(*) AS remaining_changes FROM RAW.DAY4_ORDERS_STREAM;
-- All four checks above should return no differences/duplicates or zero.

-- 8. Cost control. Run only after tasks finish.
ALTER TASK STAGING.DAY4_MERGE_TASK SUSPEND;
ALTER TASK STAGING.DAY4_REPORT_TASK SUSPEND;
ALTER WAREHOUSE WEEK17_WH SUSPEND;
-- Production notes: serialize consumers, avoid concurrent source writes in
-- this teaching lab, monitor stream STALE_AFTER and retention, use separate
-- streams for independent consumers. Append-only stream is inspection only.
-- SCD2 and historical fact processing are separate from this current-state lab.
