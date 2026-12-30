-- Week 17 Day 1 | Snowflake dimensional modeling
-- Run in a practice account with object creation privileges.
-- Dedicated sandbox; MERGE statements preserve keys on rerun.
CREATE WAREHOUSE IF NOT EXISTS WEEK17_WH WAREHOUSE_SIZE='XSMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
USE WAREHOUSE WEEK17_WH;
CREATE DATABASE IF NOT EXISTS WEEK17_SALES_DW;
USE DATABASE WEEK17_SALES_DW;
CREATE SCHEMA IF NOT EXISTS RAW;
CREATE SCHEMA IF NOT EXISTS DW;

-- 1. Source tables
CREATE TABLE IF NOT EXISTS RAW.CUSTOMERS(customer_id NUMBER, customer_name VARCHAR, region VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.PRODUCTS(product_id NUMBER, product_name VARCHAR, category VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.STORES(store_id NUMBER, store_name VARCHAR, city VARCHAR);
CREATE TABLE IF NOT EXISTS RAW.ORDERS(order_id NUMBER, line_id NUMBER, customer_id NUMBER, product_id NUMBER, store_id NUMBER, order_date DATE, quantity NUMBER, unit_price NUMBER(12,2));

-- 2. Repeatable sample data
MERGE INTO RAW.CUSTOMERS t USING (SELECT column1 customer_id,column2 customer_name,column3 region FROM VALUES (101,'David','Ontario'),(102,'Emma','Quebec')) s ON t.customer_id=s.customer_id WHEN NOT MATCHED THEN INSERT (customer_id,customer_name,region) VALUES(s.customer_id,s.customer_name,s.region);
MERGE INTO RAW.PRODUCTS t USING (SELECT column1 product_id,column2 product_name,column3 category FROM VALUES (201,'Laptop','Electronics'),(202,'Mouse','Accessories')) s ON t.product_id=s.product_id WHEN NOT MATCHED THEN INSERT (product_id,product_name,category) VALUES(s.product_id,s.product_name,s.category);
MERGE INTO RAW.STORES t USING (SELECT column1 store_id,column2 store_name,column3 city FROM VALUES (301,'East Store','Pickering'),(302,'West Store','Toronto')) s ON t.store_id=s.store_id WHEN NOT MATCHED THEN INSERT (store_id,store_name,city) VALUES(s.store_id,s.store_name,s.city);
MERGE INTO RAW.ORDERS t USING (SELECT column1 order_id,column2 line_id,column3 customer_id,column4 product_id,column5 store_id,TO_DATE(column6) order_date,column7 quantity,column8 unit_price FROM VALUES (1001,1,101,201,301,'2026-12-01',1,1000),(1001,2,101,202,301,'2026-12-01',2,25),(1002,1,102,202,302,'2026-12-02',4,25),(1003,1,101,201,302,'2026-12-02',2,1000)) s ON t.order_id=s.order_id AND t.line_id=s.line_id WHEN NOT MATCHED THEN INSERT (order_id,line_id,customer_id,product_id,store_id,order_date,quantity,unit_price) VALUES(s.order_id,s.line_id,s.customer_id,s.product_id,s.store_id,s.order_date,s.quantity,s.unit_price);

-- 3. Dimensions: surrogate keys and business keys
CREATE TABLE IF NOT EXISTS DW.DIM_CUSTOMER(customer_key NUMBER AUTOINCREMENT PRIMARY KEY, customer_id NUMBER NOT NULL UNIQUE, customer_name VARCHAR, region VARCHAR);
CREATE TABLE IF NOT EXISTS DW.DIM_PRODUCT(product_key NUMBER AUTOINCREMENT PRIMARY KEY, product_id NUMBER NOT NULL UNIQUE, product_name VARCHAR, category VARCHAR);
CREATE TABLE IF NOT EXISTS DW.DIM_STORE(store_key NUMBER AUTOINCREMENT PRIMARY KEY, store_id NUMBER NOT NULL UNIQUE, store_name VARCHAR, city VARCHAR);
CREATE TABLE IF NOT EXISTS DW.DIM_DATE(date_key NUMBER PRIMARY KEY, full_date DATE NOT NULL UNIQUE, year NUMBER, month NUMBER, day NUMBER);
MERGE INTO DW.DIM_CUSTOMER t USING RAW.CUSTOMERS s ON t.customer_id=s.customer_id WHEN NOT MATCHED THEN INSERT(customer_id,customer_name,region) VALUES(s.customer_id,s.customer_name,s.region);
MERGE INTO DW.DIM_PRODUCT t USING RAW.PRODUCTS s ON t.product_id=s.product_id WHEN NOT MATCHED THEN INSERT(product_id,product_name,category) VALUES(s.product_id,s.product_name,s.category);
MERGE INTO DW.DIM_STORE t USING RAW.STORES s ON t.store_id=s.store_id WHEN NOT MATCHED THEN INSERT(store_id,store_name,city) VALUES(s.store_id,s.store_name,s.city);
-- Date dimension uses a deterministic YYYYMMDD key; sample dates only.
MERGE INTO DW.DIM_DATE t USING (SELECT DISTINCT order_date FROM RAW.ORDERS) s ON t.full_date=s.order_date WHEN NOT MATCHED THEN INSERT(date_key,full_date,year,month,day) VALUES(TO_NUMBER(TO_CHAR(s.order_date,'YYYYMMDD')),s.order_date,YEAR(s.order_date),MONTH(s.order_date),DAY(s.order_date));

-- 4. Fact grain: one row per (order_id,line_id)
CREATE TABLE IF NOT EXISTS DW.FACT_SALES(
 sales_key NUMBER AUTOINCREMENT PRIMARY KEY,
 order_id NUMBER NOT NULL, line_id NUMBER NOT NULL,
 customer_key NUMBER NOT NULL REFERENCES DW.DIM_CUSTOMER(customer_key),
 product_key NUMBER NOT NULL REFERENCES DW.DIM_PRODUCT(product_key),
 store_key NUMBER NOT NULL REFERENCES DW.DIM_STORE(store_key),
 date_key NUMBER NOT NULL REFERENCES DW.DIM_DATE(date_key),
 quantity NUMBER, unit_price NUMBER(12,2), sales_amount NUMBER(18,2),
 UNIQUE(order_id,line_id));
-- Standard Snowflake table PK/FK/UNIQUE constraints are informational.
-- Validate source uniqueness and dimension matches before loading.
EXECUTE IMMEDIATE $$
DECLARE
 bad NUMBER;
 invalid_data EXCEPTION (-20001,'Duplicate source keys or missing/ambiguous dimension matches');
BEGIN
 SELECT COUNT(*) INTO :bad FROM (SELECT order_id,line_id FROM RAW.ORDERS GROUP BY order_id,line_id HAVING COUNT(*)>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
 SELECT COUNT(*) INTO :bad FROM (
 SELECT o.order_id,o.line_id FROM RAW.ORDERS o
 LEFT JOIN DW.DIM_CUSTOMER c ON o.customer_id=c.customer_id
 LEFT JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id
 LEFT JOIN DW.DIM_STORE s ON o.store_id=s.store_id
 LEFT JOIN DW.DIM_DATE d ON o.order_date=d.full_date
 GROUP BY o.order_id,o.line_id
 HAVING COUNT(*)<>1 OR COUNT(c.customer_key)<>1 OR COUNT(p.product_key)<>1 OR COUNT(s.store_key)<>1 OR COUNT(d.date_key)<>1);
 IF (bad>0) THEN RAISE invalid_data; END IF;
END;
$$;
MERGE INTO DW.FACT_SALES t USING (
 SELECT o.order_id,o.line_id,c.customer_key,p.product_key,s.store_key,d.date_key,o.quantity,o.unit_price,CAST(o.quantity*o.unit_price AS NUMBER(18,2)) sales_amount
 FROM RAW.ORDERS o JOIN DW.DIM_CUSTOMER c ON o.customer_id=c.customer_id
 JOIN DW.DIM_PRODUCT p ON o.product_id=p.product_id JOIN DW.DIM_STORE s ON o.store_id=s.store_id JOIN DW.DIM_DATE d ON o.order_date=d.full_date
) x ON t.order_id=x.order_id AND t.line_id=x.line_id
WHEN NOT MATCHED THEN INSERT(order_id,line_id,customer_key,product_key,store_key,date_key,quantity,unit_price,sales_amount) VALUES(x.order_id,x.line_id,x.customer_key,x.product_key,x.store_key,x.date_key,x.quantity,x.unit_price,x.sales_amount);

-- 5. Analytical queries
SELECT c.customer_name,SUM(f.sales_amount) revenue FROM DW.FACT_SALES f JOIN DW.DIM_CUSTOMER c ON f.customer_key=c.customer_key GROUP BY 1 ORDER BY 2 DESC;
SELECT p.category,SUM(f.sales_amount) revenue FROM DW.FACT_SALES f JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key GROUP BY 1 ORDER BY 2 DESC;
SELECT d.year,d.month,SUM(f.sales_amount) revenue FROM DW.FACT_SALES f JOIN DW.DIM_DATE d ON f.date_key=d.date_key GROUP BY 1,2 ORDER BY 1,2;
SELECT s.city,SUM(f.sales_amount) revenue FROM DW.FACT_SALES f JOIN DW.DIM_STORE s ON f.store_key=s.store_key GROUP BY 1 ORDER BY 2 DESC;

-- 6. Validation: expected 4 fact rows, 3 orders, 9 units, 3150.00 revenue
SELECT COUNT(*) fact_rows,COUNT(DISTINCT order_id) orders,SUM(quantity) units,SUM(sales_amount) revenue FROM DW.FACT_SALES;
SELECT order_id,line_id,COUNT(*) duplicates FROM DW.FACT_SALES GROUP BY 1,2 HAVING COUNT(*)>1;
SELECT f.* FROM DW.FACT_SALES f LEFT JOIN DW.DIM_CUSTOMER c ON f.customer_key=c.customer_key LEFT JOIN DW.DIM_PRODUCT p ON f.product_key=p.product_key LEFT JOIN DW.DIM_STORE s ON f.store_key=s.store_key LEFT JOIN DW.DIM_DATE d ON f.date_key=d.date_key WHERE c.customer_key IS NULL OR p.product_key IS NULL OR s.store_key IS NULL OR d.date_key IS NULL;
SELECT (SELECT COUNT(*) FROM RAW.ORDERS) source_rows,(SELECT COUNT(*) FROM DW.FACT_SALES) fact_rows,(SELECT SUM(quantity*unit_price) FROM RAW.ORDERS) source_revenue,(SELECT SUM(sales_amount) FROM DW.FACT_SALES) fact_revenue;
-- 7. Cost control: optional manual suspension after practice.
ALTER WAREHOUSE WEEK17_WH SUSPEND;
-- Day 1 intentionally uses insert-only MERGE; SCD updates are Day 2.
