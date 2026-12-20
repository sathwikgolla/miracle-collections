-- PostgreSQL 17+. Apply before the compatible storefront. See RELEASE.md.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- Patch only reviewed definitions. Reject drift instead of replacing production
-- business logic with an older migration. Lock product rows in one consistent
-- order before reading variant or aggregate stock, including across orders.
DO $patch$
DECLARE
  fn regprocedure;
  expected text;
  body text;
  definition text;
  marker constant text := '-- mc17: active admin and inventory serialization';
  locks constant text := $locks$
  PERFORM p.id FROM public.products AS p
    WHERE p.id IN (SELECT oi.product_id FROM public.order_items AS oi WHERE oi.order_id = p_order_id)
    ORDER BY p.id FOR UPDATE;
  $locks$;
BEGIN
  FOR fn, expected IN SELECT * FROM (VALUES
    ('public.approve_payment_verification(text,text)'::regprocedure, '79e7ac6433cb7ef8085861f36a2bd498'),
    ('public.reject_payment_verification(text,text,text)'::regprocedure, '95039f91bb50421e9145dd74e3f63c3c'),
    ('public.confirm_order(text,text)'::regprocedure, 'ad5a28c932696f75707400c30f07ff25'),
    ('public.cancel_order(text)'::regprocedure, 'd6aee10d0f440d1467079ec6ada51938'),
    ('public.adjust_stock_with_ledger(text,text,integer,text,text,text,text)'::regprocedure, '1ccd9850619a32099b91c233b81a8cbb')
  ) AS reviewed(routine, fingerprint) LOOP
    SELECT replace(prosrc, chr(13), '') INTO STRICT body FROM pg_proc WHERE oid = fn;
    IF strpos(body, marker) > 0 THEN CONTINUE; END IF;
    IF md5(body) <> expected THEN RAISE EXCEPTION 'Unreviewed body for %', fn; END IF;
    definition := replace(pg_get_functiondef(fn), chr(13), '');
    IF fn = 'public.adjust_stock_with_ledger(text,text,integer,text,text,text,text)'::regprocedure THEN
      definition := replace(definition, 'WHERE id = v_user_id;', 'WHERE id = v_user_id AND status = ''active'';');
      definition := replace(definition, 'SELECT name INTO v_product_name',
        'PERFORM id FROM public.products WHERE id = p_product_id FOR UPDATE; SELECT name INTO v_product_name');
    ELSIF fn <> 'public.cancel_order(text)'::regprocedure THEN
      definition := replace(definition, 'SELECT role INTO v_role FROM profiles WHERE id = v_uid;',
        'SELECT role INTO v_role FROM profiles WHERE id = v_uid AND status = ''active'';');
    END IF;
    IF fn IN ('public.confirm_order(text,text)'::regprocedure, 'public.cancel_order(text)'::regprocedure) THEN
      definition := replace(definition, 'FOR v_item IN SELECT * FROM order_items', locks || 'FOR v_item IN SELECT * FROM order_items');
      IF strpos(definition, locks) = 0 THEN RAISE EXCEPTION 'Missing lock for %',fn; END IF;
    END IF;
    IF fn <> 'public.cancel_order(text)'::regprocedure AND strpos(definition, 'AND status = ''active''') = 0 THEN
      RAISE EXCEPTION 'Missing active check for %',fn;
    END IF;
    EXECUTE replace(definition, 'DECLARE', marker || chr(10) || 'DECLARE');
  END LOOP;
END $patch$;

DO $guard$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname IN ('anon','authenticated')
    AND (rolsuper OR rolbypassrls OR has_schema_privilege(oid,'public','CREATE'))) THEN
    RAISE EXCEPTION 'Untrusted schema or RLS bypass, review ownership first';
  END IF;
  IF EXISTS (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace
    AND relname IN ('addresses','announcements','audit_logs','banners','boutiques','cart_items','categories','category_filters','coupons','order_items','order_shipping_addresses','order_timeline','orders','payment_verifications','payments','product_variants','products','profiles','settings','staff','stock_ledger','subcategories','wishlist_items','youtube_videos') AND NOT relrowsecurity) THEN
    RAISE EXCEPTION 'RLS missing on an application table';
  END IF;
END $guard$;

-- Keep caller JWTs. Three admin functions still require the admin profile internally.
REVOKE EXECUTE ON FUNCTION public.add_boutique_cart_item(text,text,text,integer,numeric) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.approve_payment_verification(text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cancel_order(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_order(text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_order(jsonb,jsonb,text,text) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.reject_payment_verification(text,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.submit_order_payment(text,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.submit_payment_verification(jsonb,jsonb,text,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.adjust_stock_with_ledger(text,text,integer,text,text,text,text), public.pv_quote(jsonb,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.adjust_stock_with_ledger(text,text,integer,text,text,text,text), public.pv_quote(jsonb,text) TO authenticated;
-- Trigger functions are invoked by the database. Keep browser roles off their ACLs.
REVOKE EXECUTE ON FUNCTION public.check_boutique_category() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.check_legacy_boutique_cart() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.issue_boutique_code() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_order_payment() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.snapshot_order_boutique() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.snapshot_boutique_submission() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.block_unverified_online_order() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.enforce_upi_only_order() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.enforce_upi_only_submission() FROM PUBLIC, anon, authenticated;
-- Direct order creation is dormant under UPI-only checkout. Keep existing service grants.
-- Other authenticated privileges must already be present (tested below).
-- Resolve built-ins first and temporary objects last, including nested quote and trigger calls.
ALTER FUNCTION public.add_boutique_cart_item(text,text,text,integer,numeric) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.approve_payment_verification(text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.cancel_order(text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.confirm_order(text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.create_order(jsonb,jsonb,text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.reject_payment_verification(text,text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.submit_order_payment(text,text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.submit_payment_verification(jsonb,jsonb,text,text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.pv_quote(jsonb,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.snapshot_boutique_submission() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.snapshot_order_boutique() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_legacy_boutique_cart() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.handle_new_order_payment() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.block_unverified_online_order() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.enforce_upi_only_submission() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.enforce_upi_only_order() SET search_path = pg_catalog, public, pg_temp;

ALTER FUNCTION public.adjust_stock_with_ledger(text,text,integer,text,text,text,text) SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.handle_new_user() SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.issue_boutique_code() SET search_path = pg_catalog, public, pg_temp;

-- No application caller needs structural table privileges. Leave service_role intact.
REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE
  public.addresses,
  public.announcements,
  public.audit_logs,
  public.banners,
  public.boutiques,
  public.cart_items,
  public.categories,
  public.category_filters,
  public.coupons,
  public.order_items,
  public.order_shipping_addresses,
  public.order_timeline,
  public.orders,
  public.payment_verifications,
  public.payments,
  public.product_variants,
  public.products,
  public.profiles,
  public.settings,
  public.staff,
  public.stock_ledger,
  public.wishlist_items,
  public.youtube_videos
FROM PUBLIC, anon, authenticated;

-- Production also has this RLS-protected catalog table. Older test schemas lack it.
DO $extra$
BEGIN
  IF to_regclass('public.subcategories') IS NOT NULL THEN
    REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE public.subcategories
      FROM PUBLIC, anon, authenticated;
  END IF;
END $extra$;

-- Reduce ordinary privileges to those used by customer operations.
REVOKE INSERT, UPDATE, DELETE ON public.products, public.product_variants, public.categories,
  public.orders, public.order_items, public.order_shipping_addresses, public.order_timeline,
  public.payment_verifications FROM PUBLIC, anon, authenticated;
REVOKE SELECT ON public.orders, public.order_items, public.order_shipping_addresses,
  public.order_timeline, public.payment_verifications FROM PUBLIC, anon;
REVOKE SELECT, INSERT, UPDATE, DELETE ON public.addresses, public.cart_items,
  public.wishlist_items, public.profiles FROM PUBLIC, anon;
REVOKE UPDATE ON public.wishlist_items FROM authenticated;
REVOKE INSERT, DELETE ON public.profiles FROM authenticated;
REVOKE SELECT, INSERT, UPDATE, DELETE ON public.announcements, public.audit_logs,
  public.banners, public.boutiques, public.category_filters, public.coupons, public.payments,
  public.settings, public.staff, public.stock_ledger, public.youtube_videos FROM PUBLIC, anon, authenticated;

-- RLS limits the row but currently does not protect status and block_reason.
REVOKE UPDATE ON public.profiles FROM PUBLIC, anon, authenticated;
REVOKE UPDATE (id,email,role,status,block_reason,created_at,updated_at) ON public.profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name,mobile) ON public.profiles TO authenticated;

DO $verify$
DECLARE fn regprocedure;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.add_boutique_cart_item(text,text,text,integer,numeric)'::regprocedure,
    'public.adjust_stock_with_ledger(text,text,integer,text,text,text,text)'::regprocedure,
    'public.pv_quote(jsonb,text)'::regprocedure,
    'public.approve_payment_verification(text,text)'::regprocedure,
    'public.cancel_order(text)'::regprocedure,
    'public.confirm_order(text,text)'::regprocedure,
    'public.create_order(jsonb,jsonb,text,text)'::regprocedure,
    'public.reject_payment_verification(text,text,text)'::regprocedure,
    'public.submit_order_payment(text,text,text)'::regprocedure,
    'public.submit_payment_verification(jsonb,jsonb,text,text,text)'::regprocedure
  ] LOOP
    IF has_function_privilege('anon',fn,'EXECUTE')
       OR has_function_privilege('authenticated',fn,'EXECUTE') IS DISTINCT FROM
         (fn <> 'public.create_order(jsonb,jsonb,text,text)'::regprocedure) THEN
      RAISE EXCEPTION 'Check direct and inherited grants for %',fn;
    END IF;
  END LOOP;
  IF EXISTS (SELECT FROM pg_roles r CROSS JOIN pg_class c
    WHERE r.rolname IN ('anon','authenticated') AND c.relnamespace='public'::regnamespace
    AND c.relname IN ('addresses','announcements','audit_logs','banners','boutiques','cart_items','categories','category_filters','coupons','order_items','order_shipping_addresses','order_timeline','orders','payment_verifications','payments','product_variants','products','profiles','settings','staff','stock_ledger','subcategories','wishlist_items','youtube_videos')
    AND has_table_privilege(r.oid,c.oid,'TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')) OR
    EXISTS (SELECT FROM pg_roles r CROSS JOIN pg_attribute a
      WHERE r.rolname IN ('anon','authenticated') AND a.attrelid='public.profiles'::regclass
      AND a.attnum>0 AND NOT a.attisdropped AND (r.rolname='anon' OR a.attname NOT IN ('name','mobile'))
      AND has_column_privilege(r.oid,a.attrelid,a.attnum,'UPDATE')) THEN
    RAISE EXCEPTION 'Inherited table privileges remain';
  END IF;
END $verify$;
NOTIFY pgrst, 'reload schema';
COMMIT;
