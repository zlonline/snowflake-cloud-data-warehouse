-- Snapshot facts and staging, replay the exact delta and rerun the refresh.
-- Dedicated lab only; run after Day 6 in one worksheet session.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
CREATE OR REPLACE TEMP TABLE TEST_BEFORE_STAGE AS SELECT * FROM STAGING.DAY6_ORDERS;
CREATE OR REPLACE TEMP TABLE TEST_BEFORE_FACT AS SELECT * FROM DW.DAY6_FACT_SALES;
-- Repeat the same U/I/D operations without touching unchanged rows.
UPDATE RAW.DAY6_ORDERS SET quantity=3 WHERE order_id=1001 AND line_id=2 AND quantity<>3;
MERGE INTO RAW.DAY6_ORDERS t USING (
 SELECT 1005 order_id,1 line_id,101 customer_id,201 product_id,301 store_id,
 '2026-12-04'::DATE order_date,1 quantity,900::NUMBER(12,2) unit_price
) s ON t.order_id=s.order_id AND t.line_id=s.line_id
WHEN NOT MATCHED THEN INSERT(order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price)
 VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);
DELETE FROM RAW.DAY6_ORDERS WHERE order_id=1003 AND line_id=1;
CALL STAGING.DAY6_REFRESH();
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; mismatch EXCEPTION(-20171,'Replay changed target data or left pending CDC');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM TEST_BEFORE_STAGE MINUS SELECT * FROM STAGING.DAY6_ORDERS);
 IF (bad>0) THEN RAISE mismatch; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM STAGING.DAY6_ORDERS MINUS SELECT * FROM TEST_BEFORE_STAGE);
 IF (bad>0) THEN RAISE mismatch; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM TEST_BEFORE_FACT MINUS SELECT * FROM DW.DAY6_FACT_SALES);
 IF (bad>0) THEN RAISE mismatch; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM DW.DAY6_FACT_SALES MINUS SELECT * FROM TEST_BEFORE_FACT);
 IF (bad>0) THEN RAISE mismatch; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS_STREAM;
 IF (bad>0) THEN RAISE mismatch; END IF;
 RETURN 'PASS: idempotency (including surrogate keys)';
END;
$$;
-- Success audit gains a run entry intentionally; business data stays unchanged.
