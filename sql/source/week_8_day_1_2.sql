CALL staging.run_etl();

-- dw schema
CREATE SCHEMA IF NOT EXISTS dw;

TRUNCATE dw.fact_order_items, dw.dim_product,dw.dim_customer, dw.dim_date, dw.dim_seller;

-- dim_customer
CREATE table IF NOT EXISTS  dw.dim_customer (
  customer_key  INT GENERATED ALWAYS
                AS IDENTITY PRIMARY KEY,
  customer_id        VARCHAR(32) NOT NULL UNIQUE,
  customer_unique_id VARCHAR(32),
  zip_code_prefix    VARCHAR(5),
  city               VARCHAR(100),
  state              CHAR(2)
);

-- dim_seller
CREATE TABLE IF NOT EXISTS dw.dim_seller (
  seller_key  INT GENERATED ALWAYS
              AS IDENTITY PRIMARY KEY,
  seller_id        VARCHAR(32) NOT NULL UNIQUE,
  zip_code_prefix  VARCHAR(5),
  city             VARCHAR(100),
  state            CHAR(2)
);


-- dim_product
CREATE TABLE IF NOT EXISTS dw.dim_product (
  product_key  INT GENERATED ALWAYS
               AS IDENTITY PRIMARY KEY,
  product_id   VARCHAR(32) NOT NULL UNIQUE,
  category_pt  VARCHAR(100),
  category_en  VARCHAR(100),  -- from translation
  weight_g     INT
);


-- dim_date
CREATE TABLE IF NOT EXISTS dw.dim_date (
  date_key    INT PRIMARY KEY,      -- e.g. 20180315
  full_date   DATE NOT NULL UNIQUE,
  year        SMALLINT,
  quarter     SMALLINT,
  month       SMALLINT,
  month_name  VARCHAR(10),
  day_name    VARCHAR(10),
  is_weekend  BOOLEAN
);
 
INSERT INTO dw.dim_date
SELECT TO_CHAR(d, 'YYYYMMDD')::INT, d,
       EXTRACT(YEAR FROM d), EXTRACT(QUARTER FROM d),
       EXTRACT(MONTH FROM d),
       TO_CHAR(d, 'FMMonth'), TO_CHAR(d, 'FMDay'),
       EXTRACT(ISODOW FROM d) IN (6, 7)
FROM (SELECT generate_series('2016-01-01'::date, '2018-12-31'::date,
                             INTERVAL '1 day')::date AS d) s;


-- unknown number
INSERT INTO dw.dim_customer
       (customer_key, customer_id, city, state)
OVERRIDING SYSTEM VALUE
VALUES (-1, 'UNKNOWN', 'Unknown', '??');
 
INSERT INTO dw.dim_product
       (product_key, product_id, category_en)
OVERRIDING SYSTEM VALUE
VALUES (-1, 'UNKNOWN', 'Unknown');
 
INSERT INTO dw.dim_seller
       (seller_key, seller_id, city, state)
OVERRIDING SYSTEM VALUE
VALUES (-1, 'UNKNOWN', 'Unknown', '??');
 
INSERT INTO dw.dim_date (date_key, full_date, month_name, day_name)
VALUES (-1, '1900-01-01', 'Unknown', 'Unknown');


-- Fact table
CREATE TABLE if not exists dw.fact_order_items (
  order_id            VARCHAR(32) NOT NULL, -- degenerate
  order_item_id       SMALLINT    NOT NULL,
  customer_key        INT NOT NULL REFERENCES dw.dim_customer,
  product_key         INT NOT NULL REFERENCES dw.dim_product,
  seller_key          INT NOT NULL REFERENCES dw.dim_seller,
  purchase_date_key   INT NOT NULL REFERENCES dw.dim_date,
  delivered_date_key  INT NOT NULL REFERENCES dw.dim_date,
  estimated_date_key  INT NOT NULL REFERENCES dw.dim_date,
  order_status        VARCHAR(20),
  price               NUMERIC(10,2),
  freight_value       NUMERIC(10,2),
  PRIMARY KEY (order_id, order_item_id)     -- = the grain
);


-- Load from staging
-- dim_customer
INSERT INTO dw.dim_customer
       (customer_id, customer_unique_id, zip_code_prefix, city, state)
SELECT customer_id, customer_unique_id,zip_code_prefix,
city, state
FROM staging.customers
ON CONFLICT (customer_id) DO NOTHING;

-- dim_product
INSERT INTO dw.dim_product
       (product_id, category_pt, category_en, weight_g)
SELECT p.product_id, p.category_pt ,
       COALESCE(t.product_category_name_english, 'unknown'),
       p.weight_g
FROM staging.products p
LEFT join staging.category_translation t
       ON t.product_category_name = p.category_pt
ON CONFLICT (product_id) DO NOTHING;


-- dim_seller
insert into dw.dim_seller 
		(seller_id,zip_code_prefix,city,state)
select seller_id,zip_code_prefix,city,state
from staging.sellers s
on conflict(seller_id) do nothing;
	

-- fact_order_items
INSERT INTO dw.fact_order_items
SELECT oi.order_id, oi.order_item_id,
COALESCE(dc.customer_key, -1),
COALESCE(dp.product_key, -1),
COALESCE(ds.seller_key, -1),
COALESCE(TO_CHAR(o.purchase_ts, 'YYYYMMDD')::INT, -1),
COALESCE(TO_CHAR(o.delivered_carrier_ts, 'YYYYMMDD')::INT, -1),
COALESCE(TO_CHAR(o.estimated_delivery_ts, 'YYYYMMDD')::INT, -1),
o.order_status, oi.price, oi.freight_value
FROM staging.order_items oi
JOIN staging.orders o ON o.order_id = oi.order_id
LEFT JOIN dw.dim_customer dc ON dc.customer_id = o.customer_id
LEFT JOIN dw.dim_product dp ON dp.product_id = oi.product_id
LEFT JOIN dw.dim_seller ds ON ds.seller_id = oi.seller_id;



select * from dw.fact_order_items 
select * from staging.sellers



SELECT d.year, d.month, d.month_name,
       p.category_en,
       SUM(f.price) AS revenue
FROM dw.fact_order_items f
JOIN dw.dim_date    d
  ON d.date_key = f.purchase_date_key
JOIN dw.dim_product p
  ON p.product_key = f.product_key
WHERE f.order_status <> 'canceled'
GROUP BY d.year, d.month, d.month_name,
         p.category_en
ORDER BY d.year, d.month, revenue DESC;


SELECT c.state,
       COUNT(DISTINCT f.order_id) AS orders,
       ROUND(100.0 * COUNT(DISTINCT f.order_id)
             FILTER (WHERE f.delivered_date_key
                         > f.estimated_date_key)
             / COUNT(DISTINCT f.order_id), 1)
         AS late_pct
FROM dw.fact_order_items f
JOIN dw.dim_customer c
  ON c.customer_key = f.customer_key
WHERE f.order_status = 'delivered'
  AND f.delivered_date_key <> -1
GROUP BY c.state
ORDER BY late_pct DESC;

select * from staging.products p 

CALL staging.run_etl()

CALL dw.load_dw()
CALL dw.run_dw_load(NULL)
select * from staging.etl_log
SELECT * FROM dw.check_dw();
SELECT * FROM staging.etl_log ORDER BY log_id DESC LIMIT 5;
