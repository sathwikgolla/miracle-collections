-- Only after all customer readers use explicit fields, including cart embeds.
BEGIN;
SET LOCAL lock_timeout = '3s';
REVOKE SELECT ON public.products FROM PUBLIC, anon, authenticated;
REVOKE SELECT (cost_price) ON public.products FROM PUBLIC, anon, authenticated;
GRANT SELECT (
  id, slug, storefront, boutique_id, name, brand, description, category_id,
  sub_category, gender, price, mrp, rating, reviews, images, colors, sizes,
  badges, specifications, stock, status, created_at, updated_at
) ON public.products TO anon, authenticated;
DO $check$
BEGIN
  IF has_column_privilege('anon','public.products','cost_price','SELECT')
    OR has_column_privilege('authenticated','public.products','cost_price','SELECT')
    OR NOT has_column_privilege('service_role','public.products','cost_price','SELECT') THEN
    RAISE EXCEPTION 'Review inherited product grants';
  END IF;
END $check$;
NOTIFY pgrst, 'reload schema';
COMMIT;
