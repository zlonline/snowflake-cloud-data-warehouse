-- dimensional model. Run after 01-06 and Day 4 task completion.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
EXECUTE IMMEDIATE $$
DECLARE
 bad NUMBER;
 e1 EXCEPTION(-20101,'Unexpected Day 1 fact totals');
 e2 EXCEPTION(-20102,'Duplicate order line');
 e3 EXCEPTION(-20103,'Orphan fact references');
 e4 EXCEPTION(-20104,'Incorrect fact amounts');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(sales_amount) revenue FROM DW.FACT_SALES HAVING n<>4 OR COALESCE(units,-1)<>9 OR COALESCE(revenue,-1)<>3150);
 IF (bad>0) THEN RAISE e1; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM DW.FACT_SALES GROUP BY 1,2 HAVING COUNT(*)<>1);
 IF (bad>0) THEN RAISE e2; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT f.sales_key FROM DW.FACT_SALES f LEFT JOIN DW.DIM_CUSTOMER c ON f.customer_key=c.customer_key LEFT JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key LEFT JOIN DW.DIM_STORE s ON f.store_key=s.store_key LEFT JOIN DW.DIM_DATE d ON f.date_key=d.date_key WHERE c.customer_key IS NULL OR p.product_key IS NULL OR s.store_key IS NULL OR d.date_key IS NULL);
 IF (bad>0) THEN RAISE e3; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM DW.FACT_SALES WHERE sales_amount IS DISTINCT FROM quantity*unit_price);
 IF (bad>0) THEN RAISE e4; END IF;
 RETURN 'PASS: dimensional model';
END;
$$;
