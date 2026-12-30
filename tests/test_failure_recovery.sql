-- Negative test: missing dimension fails AFTER staging MERGE, then repair.
-- Run as a single worksheet session with no concurrent tasks/writers.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; dirty EXCEPTION(-20180,'Expected clean stream and reserved test key');
BEGIN
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS_STREAM;
 IF (bad>0) THEN RAISE dirty; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS WHERE order_id=99999;
 IF (bad>0) THEN RAISE dirty; END IF;
END;
$$;
CREATE OR REPLACE TEMP TABLE TEST_RECOVERY_STAGE AS SELECT * FROM STAGING.DAY6_ORDERS;
CREATE OR REPLACE TEMP TABLE TEST_RECOVERY_FACT AS SELECT * FROM DW.DAY6_FACT_SALES;
INSERT INTO RAW.DAY6_ORDERS VALUES(99999,1,99999,201,301,'2026-12-04',1,10);
EXECUTE IMMEDIATE $$
DECLARE expected_failure BOOLEAN DEFAULT FALSE; bad NUMBER;
 no_failure EXCEPTION(-20181,'Expected dimension validation failure did not occur');
 rollback_failed EXCEPTION(-20182,'Rollback did not preserve target or stream');
BEGIN
 BEGIN
  CALL STAGING.DAY6_REFRESH();
 EXCEPTION WHEN OTHER THEN
  IF (SQLCODE=-20061) THEN expected_failure := TRUE; ELSE RAISE; END IF;
 END;
 IF (NOT expected_failure) THEN RAISE no_failure; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM STAGING.DAY6_ORDERS MINUS SELECT * FROM TEST_RECOVERY_STAGE);
 IF (bad>0) THEN RAISE rollback_failed; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM TEST_RECOVERY_STAGE MINUS SELECT * FROM STAGING.DAY6_ORDERS);
 IF (bad>0) THEN RAISE rollback_failed; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM DW.DAY6_FACT_SALES MINUS SELECT * FROM TEST_RECOVERY_FACT);
 IF (bad>0) THEN RAISE rollback_failed; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM TEST_RECOVERY_FACT MINUS SELECT * FROM DW.DAY6_FACT_SALES);
 IF (bad>0) THEN RAISE rollback_failed; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS_STREAM WHERE order_id=99999;
 IF (bad<>1) THEN RAISE rollback_failed; END IF;
 RETURN 'PASS: expected failure and rollback';
END;
$$;
-- Repair the business key, retry, verify and remove the test row.
UPDATE RAW.DAY6_ORDERS SET customer_id=101 WHERE order_id=99999 AND line_id=1;
CALL STAGING.DAY6_REFRESH();
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; retry_failed EXCEPTION(-20183,'Corrected row missing from fact');
BEGIN
 SELECT COUNT(*) INTO :bad FROM DW.DAY6_FACT_SALES WHERE order_id=99999 AND line_id=1 AND sales_amount=10;
 IF (bad<>1) THEN RAISE retry_failed; END IF;
 RETURN 'PASS: repaired row processed';
END;
$$;
DELETE FROM RAW.DAY6_ORDERS WHERE order_id=99999 AND line_id=1;
CALL STAGING.DAY6_REFRESH();
EXECUTE IMMEDIATE $$
DECLARE bad NUMBER; cleanup_failed EXCEPTION(-20184,'Test cleanup not reconciled');
BEGIN
 SELECT COUNT(*) INTO :bad FROM DW.DAY6_FACT_SALES WHERE order_id=99999;
 IF (bad>0) THEN RAISE cleanup_failed; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS_STREAM;
 IF (bad>0) THEN RAISE cleanup_failed; END IF;
 RETURN 'PASS: recovery and cleanup';
END;
$$;
-- If a test stops partway: DELETE reserved test order from RAW.DAY6_ORDERS,
-- CALL STAGING.DAY6_REFRESH(), then run reconciliation.
