-- Metadata only. Cost privacy becomes mandatory after migration 18.
BEGIN READ ONLY;
WITH clients AS (SELECT oid,rolname FROM pg_roles WHERE rolname IN ('anon','authenticated')),
tables AS (SELECT oid,relname,relrowsecurity FROM pg_class WHERE relnamespace='public'::regnamespace
 AND relkind IN ('r','p') AND relname IN ('addresses','announcements','audit_logs','banners',
 'boutique_legacy_cart','boutiques','cart_items','categories','category_filters','coupons','order_items',
 'order_shipping_addresses','order_timeline','orders','payment_verifications','payments','product_variants',
 'products','profiles','settings','staff','stock_ledger','subcategories','wishlist_items','youtube_videos')),
routines AS (SELECT oid,proname,proconfig,prosrc FROM pg_proc WHERE pronamespace='public'::regnamespace
 AND proname IN ('adjust_stock_with_ledger','approve_payment_verification','reject_payment_verification',
 'confirm_order','cancel_order','create_order','submit_order_payment','submit_payment_verification',
 'add_boutique_cart_item','pv_quote'))
SELECT '17 RLS and table privileges' AS check_name,
 count(*)>=48 AND bool_and(relrowsecurity AND NOT has_table_privilege(c.oid,t.oid,'TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')) AS passed
 FROM clients c CROSS JOIN tables t
UNION ALL SELECT '17 RPC access and search paths',count(*)=10 AND bool_and(
  NOT has_function_privilege('anon',oid,'EXECUTE')
  AND has_function_privilege('authenticated',oid,'EXECUTE')=(proname<>'create_order')
  AND coalesce('search_path=pg_catalog, public, pg_temp'=ANY(proconfig),false)) FROM routines
UNION ALL SELECT '17 admin guards',count(*)=4 AND bool_and(position('AND status = ''active''' in prosrc)>0)
 FROM routines WHERE proname IN ('approve_payment_verification','confirm_order','reject_payment_verification','adjust_stock_with_ledger')
UNION ALL SELECT '17 profile updates',bool_and(has_column_privilege(c.oid,'public.profiles',a.attnum,'UPDATE')
  = (c.rolname='authenticated' AND a.attname IN ('name','mobile')))
 FROM clients c CROSS JOIN pg_attribute a WHERE attrelid='public.profiles'::regclass AND attnum>0 AND NOT attisdropped
UNION ALL SELECT '18 cost privacy',bool_and(NOT has_column_privilege(oid,'public.products','cost_price','SELECT')
 AND has_column_privilege(oid,'public.products','price','SELECT')) AND has_column_privilege('service_role','public.products','cost_price','SELECT')
 FROM clients ORDER BY 1;
ROLLBACK;
