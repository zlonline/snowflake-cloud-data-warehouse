-- SCD Type 2. Run after 01-06 and Day 4 task completion.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
EXECUTE IMMEDIATE $$
DECLARE
 bad NUMBER;
 e1 EXCEPTION(-20111,'Expected three historical dimension rows');
 e2 EXCEPTION(-20112,'Wrong number of current versions');
 e3 EXCEPTION(-20113,'Invalid validity interval');
 e4 EXCEPTION(-20114,'Overlapping validity intervals');
 e5 EXCEPTION(-20115,'Wrong historical customer version');
 e6 EXCEPTION(-20116,'Missing closed Ontario version');
 e7 EXCEPTION(-20117,'Missing active Quebec version');
 e8 EXCEPTION(-20118,'Unexpected historical sales totals');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n FROM DW.DIM_CUSTOMER_SCD2 HAVING n<>3);
 IF (bad>0) THEN RAISE e1; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT customer_id FROM DW.DIM_CUSTOMER_SCD2 GROUP BY 1 HAVING COALESCE(COUNT_IF(is_current),0)<>1);
 IF (bad>0) THEN RAISE e2; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM DW.DIM_CUSTOMER_SCD2 WHERE (is_current AND end_date IS NOT NULL) OR (NOT is_current AND end_date IS NULL) OR end_date<=start_date);
 IF (bad>0) THEN RAISE e3; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT a.customer_key FROM DW.DIM_CUSTOMER_SCD2 a JOIN DW.DIM_CUSTOMER_SCD2 b ON a.customer_id=b.customer_id AND a.customer_key<b.customer_key AND (a.end_date IS NULL OR b.start_date<a.end_date) AND (b.end_date IS NULL OR a.start_date<b.end_date));
 IF (bad>0) THEN RAISE e4; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT f.sales_key FROM DW.FACT_SALES_SCD2 f LEFT JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key LEFT JOIN DW.DIM_DATE d ON f.date_key=d.date_key WHERE c.customer_key IS NULL OR d.date_key IS NULL OR d.full_date<c.start_date OR (c.end_date IS NOT NULL AND d.full_date>=c.end_date));
 IF (bad>0) THEN RAISE e5; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n FROM DW.DIM_CUSTOMER_SCD2 WHERE customer_id=101 AND region='Ontario' AND start_date='2026-12-01' AND end_date='2026-12-02' AND NOT is_current HAVING n<>1);
 IF (bad>0) THEN RAISE e6; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n FROM DW.DIM_CUSTOMER_SCD2 WHERE customer_id=101 AND region='Quebec' AND start_date='2026-12-02' AND end_date IS NULL AND is_current HAVING n<>1);
 IF (bad>0) THEN RAISE e7; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(sales_amount) revenue FROM DW.FACT_SALES_SCD2 HAVING n<>4 OR COALESCE(units,-1)<>9 OR COALESCE(revenue,-1)<>3150);
 IF (bad>0) THEN RAISE e8; END IF;
 RETURN 'PASS: SCD Type 2';
END;
$$;
