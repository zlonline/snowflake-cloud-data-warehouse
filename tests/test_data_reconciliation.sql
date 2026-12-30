-- source to mart reconciliation. Run after 01-06 and Day 4 task completion.
USE DATABASE WEEK17_SALES_DW;
USE WAREHOUSE WEEK17_WH;
USE SCHEMA RAW;
EXECUTE IMMEDIATE $$
DECLARE
 bad NUMBER;
 e1 EXCEPTION(-20191,'Unexpected source totals');
 e2 EXCEPTION(-20192,'Unexpected fact totals');
 e3 EXCEPTION(-20193,'Unexpected mart totals');
 e4 EXCEPTION(-20194,'Source lines absent in staging');
 e5 EXCEPTION(-20195,'Extra staging lines');
 e6 EXCEPTION(-20196,'Duplicate fact keys');
 e7 EXCEPTION(-20197,'Fact dimension resolution failed');
 e8 EXCEPTION(-20198,'Source/fact business attributes differ');
 e9 EXCEPTION(-20199,'Incorrect fact measure');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(quantity*unit_price) revenue FROM RAW.DAY6_ORDERS HAVING n<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>3075);
 IF (bad>0) THEN RAISE e1; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT COUNT(*) n, SUM(quantity) units, SUM(sales_amount) revenue FROM DW.DAY6_FACT_SALES HAVING n<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>3075);
 IF (bad>0) THEN RAISE e2; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT SUM(order_lines) n,SUM(units) units,SUM(revenue) revenue FROM MART.DAY6_DAILY_SALES HAVING COALESCE(n,-1)<>4 OR COALESCE(units,-1)<>10 OR COALESCE(revenue,-1)<>3075);
 IF (bad>0) THEN RAISE e3; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM RAW.DAY6_ORDERS MINUS SELECT * FROM STAGING.DAY6_ORDERS);
 IF (bad>0) THEN RAISE e4; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM STAGING.DAY6_ORDERS MINUS SELECT * FROM RAW.DAY6_ORDERS);
 IF (bad>0) THEN RAISE e5; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM DW.DAY6_FACT_SALES GROUP BY 1,2 HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE e6; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT f.sales_key FROM DW.DAY6_FACT_SALES f LEFT JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key LEFT JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key LEFT JOIN DW.DIM_STORE s ON f.store_key=s.store_key LEFT JOIN DW.DIM_DATE d ON f.date_key=d.date_key WHERE c.customer_key IS NULL OR p.product_key IS NULL OR s.store_key IS NULL OR d.date_key IS NULL OR d.full_date<c.start_date OR (c.end_date IS NOT NULL AND d.full_date>=c.end_date));
 IF (bad>0) THEN RAISE e7; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price FROM RAW.DAY6_ORDERS MINUS SELECT f.order_id,f.line_id,c.customer_id,p.product_id,s.store_id,d.full_date,f.quantity,f.unit_price FROM DW.DAY6_FACT_SALES f JOIN DW.DIM_CUSTOMER_SCD2 c ON f.customer_key=c.customer_key JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key JOIN DW.DIM_STORE s ON f.store_key=s.store_key JOIN DW.DIM_DATE d ON f.date_key=d.date_key);
 IF (bad>0) THEN RAISE e8; END IF;
 SELECT COUNT(*) INTO :bad FROM (SELECT * FROM DW.DAY6_FACT_SALES WHERE sales_amount IS DISTINCT FROM quantity*unit_price);
 IF (bad>0) THEN RAISE e9; END IF;
 RETURN 'PASS: source to mart reconciliation';
END;
$$;
