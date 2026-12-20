-- Before 17, run in psql with -X -qAt -v ON_ERROR_STOP=1 -f this-file > private-rollback.sql
-- Read-only generator. Review output privately. Restore only the required section.
-- Assumes the audited single owner, no mixed grantors or delegated grants.
BEGIN READ ONLY;
SET LOCAL search_path=pg_catalog,public;
WITH f AS (
  SELECT oid,oid::regprocedure AS sig,proacl,proowner FROM pg_proc
  WHERE pronamespace='public'::regnamespace AND proname IN
    ('add_boutique_cart_item','approve_payment_verification','cancel_order','confirm_order','create_order',
     'reject_payment_verification','submit_order_payment','submit_payment_verification','pv_quote',
     'adjust_stock_with_ledger','check_boutique_category','check_legacy_boutique_cart','issue_boutique_code',
     'handle_new_order_payment','handle_new_user','snapshot_order_boutique','snapshot_boutique_submission',
     'block_unverified_online_order','enforce_upi_only_order','enforce_upi_only_submission')
), roles AS (
  SELECT 0::oid rid,'PUBLIC' nm UNION ALL SELECT oid,rolname FROM pg_roles WHERE rolname IN ('anon','authenticated')
), t AS (
  SELECT oid,relname,relacl,relowner FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='r'
  AND relname IN ('addresses','announcements','audit_logs','banners','boutiques','cart_items','categories',
  'category_filters','coupons','order_items','order_shipping_addresses','order_timeline','orders',
  'payment_verifications','payments','product_variants','products','profiles','settings','staff','stock_ledger',
  'subcategories','wishlist_items','youtube_videos')
), commands AS (
 SELECT 0 n,'-- Emergency cost-access rollback only. Restores historical access. Review before use.
BEGIN;
SET LOCAL search_path=pg_catalog,public;
REVOKE SELECT (id,slug,storefront,boutique_id,name,brand,description,category_id,sub_category,gender,price,mrp,rating,reviews,images,colors,sizes,badges,specifications,stock,status,created_at,updated_at) ON public.products FROM anon, authenticated;' cmd
 UNION ALL SELECT CASE WHEN relname='products' AND privilege_type='SELECT' THEN 1 ELSE 10 END,
   format('GRANT %s ON public.%I TO %s%s;',privilege_type,relname,nm,CASE WHEN is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
 FROM t CROSS JOIN LATERAL aclexplode(coalesce(relacl,acldefault('r',relowner))) a JOIN roles ON a.grantee=rid
 UNION ALL SELECT CASE WHEN relname='products' THEN 2 ELSE 11 END,
   format('GRANT %s (%I) ON public.%I TO %s%s;',privilege_type,attname,relname,nm,CASE WHEN is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
 FROM t JOIN pg_attribute c ON c.attrelid=t.oid CROSS JOIN LATERAL aclexplode(attacl) a JOIN roles ON a.grantee=rid
 WHERE (relname='products' AND privilege_type='SELECT') OR (relname='profiles' AND privilege_type='UPDATE')
 UNION ALL SELECT 3,'NOTIFY pgrst, ''reload schema'';
COMMIT;
-- Emergency authorization rollback only. Restores prior exposure.
BEGIN;
SET LOCAL search_path=pg_catalog,public;
REVOKE UPDATE (name,mobile) ON public.profiles FROM authenticated;'
 UNION ALL SELECT 4,pg_get_functiondef(oid)||';' FROM f
 UNION ALL SELECT 5,format('REVOKE EXECUTE ON FUNCTION public.%s FROM PUBLIC, anon, authenticated;',sig) FROM f
 UNION ALL SELECT 6,format('GRANT EXECUTE ON FUNCTION public.%s TO %s%s;',sig,nm,CASE WHEN is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
 FROM f CROSS JOIN LATERAL aclexplode(coalesce(proacl,acldefault('f',proowner))) a JOIN roles ON a.grantee=rid
 UNION ALL SELECT 12,'NOTIFY pgrst, ''reload schema'';
COMMIT;'
)
SELECT cmd FROM commands ORDER BY n,cmd;
ROLLBACK;
