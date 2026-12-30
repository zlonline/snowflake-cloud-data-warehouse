-- incremental merge. Run after 01-06 and Day 4 task completion.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
EXECUTE IMMEDIATE $$
DECLARE
 bad NUMBER;
 e1 EXCEPTION(-20151,'Day 4 task not completed or totals differ');
 e2 EXCEPTION(-20152,'Unexpected Day 6 CDC totals');
 e3 EXCEPTION(-20153,'Deleted keys survived');
 e4 EXCEPTION(-20154,'Update missing');
 e5 EXCEPTION(-20155,'Insert missing');
 e6 EXCEPTION(-20156,'Unconsumed stream rows');
 e7 EXCEPTION(-20157,'Duplicate staging keys');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(quantity*unit_price) revenue FROM STAGING.DAY4_ORDERS HAVING n<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>4150);
 IF (bad>0) THEN RAISE e1; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(quantity*unit_price) revenue FROM STAGING.DAY6_ORDERS HAVING n<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>3075);
 IF (bad>0) THEN RAISE e2; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM STAGING.DAY6_ORDERS WHERE order_id IN (1002,1003));
 IF (bad>0) THEN RAISE e3; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n FROM STAGING.DAY6_ORDERS WHERE order_id=1001 AND line_id=2 AND quantity=3 HAVING n<>1);
 IF (bad>0) THEN RAISE e4; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n FROM STAGING.DAY6_ORDERS WHERE order_id=1005 AND line_id=1 AND quantity=1 AND unit_price=900 HAVING n<>1);
 IF (bad>0) THEN RAISE e5; END IF;
 SELECT COUNT(*) INTO :bad FROM RAW.DAY6_ORDERS_STREAM;
 IF (bad>0) THEN RAISE e6; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM STAGING.DAY6_ORDERS GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE e7; END IF;
 RETURN 'PASS: incremental merge';
END;
$$;
