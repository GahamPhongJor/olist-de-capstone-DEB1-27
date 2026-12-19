select * from staging.etl_control ec 

select * from staging.etl_log el 

select * from dw.fact_order_items foi 

truncate dw.fact_order_items  
