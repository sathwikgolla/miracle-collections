-- Issued numbers are independent of the UUID used by existing foreign keys.
CREATE SEQUENCE public.boutique_code_seq AS bigint NO CYCLE;
REVOKE ALL ON SEQUENCE public.boutique_code_seq FROM PUBLIC, anon, authenticated;
ALTER TABLE public.boutiques ADD COLUMN boutique_code text UNIQUE;
CREATE FUNCTION public.issue_boutique_code() RETURNS trigger LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public AS $$
DECLARE n text := nextval('public.boutique_code_seq')::text;
BEGIN
  NEW.boutique_code := 'MC-BT-' || lpad(n, greatest(4,length(n)), '0');
  RETURN NEW;
END $$;
CREATE TRIGGER issue_boutique_code BEFORE INSERT ON public.boutiques
FOR EACH ROW EXECUTE FUNCTION public.issue_boutique_code();

-- Preserve only the quantities already in customers' carts at rollout.
CREATE TABLE public.boutique_legacy_cart (
  cart_id uuid PRIMARY KEY REFERENCES public.cart_items(id) ON DELETE CASCADE,
  user_id uuid NOT NULL, product_id text NOT NULL, color text, size text, quantity integer NOT NULL
);
ALTER TABLE public.boutique_legacy_cart ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.boutique_legacy_cart FROM PUBLIC, anon, authenticated;
INSERT INTO public.boutique_legacy_cart
SELECT c.id,c.user_id,c.product_id,c.color,c.size,c.quantity
FROM public.cart_items c JOIN public.products p ON p.id=c.product_id
WHERE p.storefront='boutique' AND (p.category_id,p.sub_category) IS DISTINCT FROM ('clothing','Sarees');

-- Direct cart writes follow the same grandfathering rule as checkout.
CREATE FUNCTION public.check_legacy_boutique_cart() RETURNS trigger LANGUAGE plpgsql
SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM products WHERE id=NEW.product_id AND storefront='boutique'
      AND (category_id,sub_category) IS DISTINCT FROM ('clothing','Sarees'))
    AND NOT EXISTS (SELECT 1 FROM boutique_legacy_cart WHERE cart_id=NEW.id
      AND user_id=NEW.user_id AND product_id=NEW.product_id
      AND color IS NOT DISTINCT FROM NEW.color AND size IS NOT DISTINCT FROM NEW.size
      AND quantity >= NEW.quantity) THEN
    RAISE EXCEPTION 'product_unavailable';
  END IF;
  IF EXISTS (SELECT 1 FROM products WHERE id=NEW.product_id AND storefront='boutique') THEN
    PERFORM public.pv_quote(jsonb_build_array(jsonb_build_object(
      'product_id',NEW.product_id,'quantity',NEW.quantity,'color',NEW.color,'size',NEW.size
    )),NULL);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER check_legacy_boutique_cart BEFORE INSERT OR UPDATE ON public.cart_items
FOR EACH ROW EXECUTE FUNCTION public.check_legacy_boutique_cart();

CREATE FUNCTION public.check_boutique_category() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.storefront='boutique' AND (NEW.category_id,NEW.sub_category) IS DISTINCT FROM ('clothing','Sarees') THEN
    IF TG_OP='UPDATE' AND (NEW.storefront,NEW.category_id,NEW.sub_category)
       IS NOT DISTINCT FROM (OLD.storefront,OLD.category_id,OLD.sub_category) THEN RETURN NEW; END IF;
    RAISE EXCEPTION 'Boutique products must be sarees';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER check_boutique_category BEFORE INSERT OR UPDATE OF storefront,category_id,sub_category
ON public.products FOR EACH ROW EXECUTE FUNCTION public.check_boutique_category();

ALTER TABLE public.order_items ADD COLUMN boutique_name text, ADD COLUMN boutique_code text;

-- Decorate trusted order lines at submission. Approval keeps the same association
-- even if the product is reassigned or its Boutique renamed in the meantime.
CREATE FUNCTION public.snapshot_boutique_submission() RETURNS trigger LANGUAGE plpgsql
SECURITY DEFINER SET search_path=public AS $$
DECLARE line jsonb; lines jsonb := '[]'; piece record; allowance bigint;
BEGIN
  FOR line IN SELECT value FROM jsonb_array_elements(NEW.items) LOOP
    line := line - 'boutique_name' - 'boutique_code' - 'product_name';
    SELECT p.name,p.category_id,p.sub_category,b.name AS boutique_name,coalesce(b.boutique_code,b.id::text) AS code
      INTO piece FROM products p LEFT JOIN boutiques b ON b.id=p.boutique_id
      WHERE p.id=line->>'product_id' AND p.storefront='boutique';
    IF FOUND THEN
      IF (piece.category_id,piece.sub_category) IS DISTINCT FROM ('clothing','Sarees') THEN
        SELECT coalesce(sum(least(g.quantity,c.quantity)),0) INTO allowance
        FROM boutique_legacy_cart g JOIN cart_items c ON c.id=g.cart_id AND c.user_id=g.user_id
          AND c.product_id=g.product_id AND c.color IS NOT DISTINCT FROM g.color AND c.size IS NOT DISTINCT FROM g.size
        WHERE g.user_id=NEW.user_id AND g.product_id=line->>'product_id'
          AND g.color IS NOT DISTINCT FROM (line->>'color') AND g.size IS NOT DISTINCT FROM (line->>'size');
        IF allowance < (SELECT sum((x->>'quantity')::bigint) FROM jsonb_array_elements(NEW.items) x
          WHERE x->>'product_id'=line->>'product_id' AND x->>'color' IS NOT DISTINCT FROM (line->>'color')
          AND x->>'size' IS NOT DISTINCT FROM (line->>'size')) THEN RAISE EXCEPTION 'product_unavailable'; END IF;
      END IF;
      line := line || jsonb_build_object('boutique_name',piece.boutique_name,'boutique_code',piece.code,'product_name',piece.name,
        'expected_price',(public.pv_quote(jsonb_build_array(line),NULL)->'lines'->0->>'price')::numeric);
    END IF;
    lines := lines || jsonb_build_array(line);
  END LOOP;
  NEW.items := lines;
  RETURN NEW;
END $$;
CREATE TRIGGER snapshot_boutique_submission BEFORE INSERT ON public.payment_verifications
FOR EACH ROW EXECUTE FUNCTION public.snapshot_boutique_submission();

CREATE FUNCTION public.snapshot_order_boutique() RETURNS trigger LANGUAGE plpgsql
SECURITY DEFINER SET search_path=public AS $$
BEGIN
  SELECT i->>'boutique_name',i->>'boutique_code' INTO NEW.boutique_name,NEW.boutique_code
    FROM payment_verifications v CROSS JOIN LATERAL jsonb_array_elements(v.items) i
    WHERE v.order_id=NEW.order_id AND i->>'product_id'=NEW.product_id LIMIT 1;
  RETURN NEW;
END $$;
CREATE TRIGGER snapshot_order_boutique BEFORE INSERT ON public.order_items
FOR EACH ROW EXECUTE FUNCTION public.snapshot_order_boutique();

CREATE OR REPLACE FUNCTION public.pv_quote(p_items jsonb, p_coupon text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_item            jsonb;
  v_lines           jsonb := '[]'::jsonb;
  v_product_id      text;
  v_qty             bigint;
  v_color           text;
  v_size            text;
  v_price           numeric(12,2);
  v_mrp             numeric(12,2);
  v_stock           integer;
  v_status          text;
  v_storefront      text;
  v_colors          text[];
  v_sizes           text[];
  v_seen            jsonb := '{}'::jsonb;
  v_stock_key       text;
  v_name            text;
  v_image           text;
  v_sku             text;
  v_variant_label   text;
  v_variant         record;
  v_subtotal        numeric(12,2) := 0;
  v_mrp_total       numeric(12,2) := 0;
  v_discount        numeric(12,2) := 0;
  v_shipping_fee    numeric(12,2) := 0;
  v_coupon_discount numeric(12,2) := 0;
  v_total           numeric(12,2) := 0;
  v_coupon          record;

  -- Same storefront rule as create_order (FREE_DELIVERY_THRESHOLD / DELIVERY_CHARGE).
  c_free_shipping_threshold constant numeric(12,2) := 499;
  c_standard_shipping_fee  constant numeric(12,2) := 50;
BEGIN
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'empty_cart';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_product_id := v_item->>'product_id';
    v_qty := COALESCE((v_item->>'quantity')::bigint, 0);
    v_color := NULLIF(trim(COALESCE(v_item->>'color', '')), '');
    v_size := NULLIF(trim(COALESCE(v_item->>'size', '')), '');

    IF v_product_id IS NULL OR v_qty <= 0 THEN
      RAISE EXCEPTION 'invalid_item';
    END IF;

    SELECT name, price, mrp, stock, status, images[1], storefront,
           COALESCE(colors, '{}'::text[]), COALESCE(sizes, '{}'::text[])
      INTO v_name, v_price, v_mrp, v_stock, v_status, v_image, v_storefront,
           v_colors, v_sizes
    FROM products
    WHERE id = v_product_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'product_not_found';
    END IF;

    -- A Boutique item is invisible to a guest, just as RLS hides it.
    IF v_storefront <> 'boutique' AND v_qty > 1000 THEN RAISE EXCEPTION 'invalid_item'; END IF;
    IF v_storefront = 'boutique' AND NOT public.is_boutique_member() THEN
      RAISE EXCEPTION 'product_not_found';
    END IF;

    IF v_status IS DISTINCT FROM 'live' THEN
      RAISE EXCEPTION 'product_unavailable';
    END IF;

    v_sku := NULL;
    v_variant_label := COALESCE(v_color, '') || ' / ' || COALESCE(v_size, '');

    IF EXISTS (SELECT 1 FROM product_variants WHERE product_id = v_product_id) THEN
      SELECT sku, price_override, stock
        INTO v_variant
      FROM product_variants
      WHERE product_id = v_product_id
        AND CASE WHEN v_storefront = 'boutique' THEN
          (NULLIF(trim(size), '') IS NOT DISTINCT FROM v_size) AND
          (NULLIF(trim(color), '') IS NOT DISTINCT FROM v_color)
        ELSE
          (v_size IS NULL OR size = v_size) AND
          (v_color IS NULL OR color = v_color)
        END
      LIMIT 1;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'invalid_variant';
      END IF;

      v_sku := v_variant.sku;
      IF v_variant.stock IS NOT NULL THEN
        v_stock := v_variant.stock;
      END IF;
      IF v_variant.price_override IS NOT NULL THEN
        v_price := v_variant.price_override;
      END IF;
    ELSIF v_storefront = 'boutique' THEN
      -- Variant-less Boutique pieces still validate the options they expose.
      IF NOT (
        (v_color IS NULL AND cardinality(array_remove(v_colors, '')) = 0)
        OR (v_color IS NOT NULL AND v_color = ANY(v_colors))
      ) OR NOT (
        (v_size IS NULL AND cardinality(array_remove(v_sizes, '')) = 0)
        OR (v_size IS NOT NULL AND v_size = ANY(v_sizes))
      ) THEN
        RAISE EXCEPTION 'invalid_variant';
      END IF;
    END IF;

    IF v_storefront = 'boutique' THEN
      -- Do not silently charge a different price than the one acknowledged in
      -- the cart. Omitting expected_price is allowed; the live price is still
      -- authoritative and the customer never supplies a total.
      IF v_item ? 'expected_price'
         AND (v_item->>'expected_price') IS NOT NULL
         AND (v_item->>'expected_price')::numeric IS DISTINCT FROM v_price THEN
        RAISE EXCEPTION 'boutique_price_changed';
      END IF;

      -- Repeated lines of the same SKU (or the same product-level stock) must
      -- not each pass the per-line stock check independently.
      v_stock_key := jsonb_build_array(v_product_id, v_sku)::text;
      v_seen := jsonb_set(
        v_seen,
        ARRAY[v_stock_key],
        to_jsonb(COALESCE((v_seen->>v_stock_key)::bigint, 0) + v_qty)
      );
      IF (v_seen->>v_stock_key)::bigint > v_stock THEN
        RAISE EXCEPTION 'insufficient_stock:%', v_name;
      END IF;
    END IF;

    -- Stock is validated but NOT decremented here — matching create_order's
    -- existing semantics (stock is deducted later by confirm_order).
    IF v_stock IS NULL OR v_stock < v_qty THEN
      RAISE EXCEPTION 'insufficient_stock:%', v_name;
    END IF;

    v_subtotal := v_subtotal + (v_price * v_qty);
    v_mrp_total := v_mrp_total + (v_mrp * v_qty);

    v_lines := v_lines || jsonb_build_object(
      'product_id', v_product_id,
      'name', v_name,
      'sku', COALESCE(v_sku, v_product_id),
      'variant', v_variant_label,
      'price', v_price,
      'quantity', v_qty,
      'image', v_image
    );
  END LOOP;

  v_discount := GREATEST(v_mrp_total - v_subtotal, 0);
  v_shipping_fee := CASE
    WHEN v_subtotal >= c_free_shipping_threshold THEN 0
    ELSE c_standard_shipping_fee
  END;

  IF p_coupon IS NOT NULL AND length(trim(p_coupon)) > 0 THEN
    SELECT *
      INTO v_coupon
    FROM coupons
    WHERE upper(code) = upper(trim(p_coupon))
      AND active = true
      AND (start_date IS NULL OR start_date <= CURRENT_DATE)
      AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
      AND (usage_limit IS NULL OR used_count < usage_limit)
    LIMIT 1;

    IF FOUND AND v_subtotal >= COALESCE(v_coupon.min_order, 0) THEN
      IF v_coupon.discount_type = 'percentage' THEN
        v_coupon_discount := round(v_subtotal * COALESCE(v_coupon.discount_value, 0) / 100.0, 2);
        IF v_coupon.max_discount_cap IS NOT NULL THEN
          v_coupon_discount := LEAST(v_coupon_discount, v_coupon.max_discount_cap);
        END IF;
      ELSE
        v_coupon_discount := COALESCE(v_coupon.discount_value, 0);
      END IF;
    END IF;
  END IF;

  v_coupon_discount := LEAST(GREATEST(v_coupon_discount, 0), v_subtotal);
  v_total := GREATEST(v_subtotal + v_shipping_fee - v_coupon_discount, 0);

  RETURN jsonb_build_object(
    'lines', v_lines,
    'subtotal', v_subtotal,
    'discount', v_discount,
    'shipping_fee', v_shipping_fee,
    'coupon_discount', v_coupon_discount,
    'total', v_total
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. add_boutique_cart_item — atomic add to the existing shared cart
-- ----------------------------------------------------------------------------
-- The ordinary cart UNIQUE constraint uses nullable colour/size columns, where
-- NULLs compare as distinct. Boutique pieces commonly have no size and may have
-- no colour, so an advisory transaction lock plus an IS NOT DISTINCT FROM
-- lookup keeps one row per exact selection. Price, variant and stock are
-- revalidated through pv_quote before the row is written.
CREATE OR REPLACE FUNCTION public.add_boutique_cart_item(
  p_product_id text,
  p_color text,
  p_size text,
  p_quantity integer,
  p_expected_price numeric
)
RETURNS public.cart_items
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_color    text := NULLIF(trim(COALESCE(p_color, '')), '');
  v_size     text := NULLIF(trim(COALESCE(p_size, '')), '');
  v_item     cart_items;
  v_quantity integer;
  v_found    boolean;
BEGIN
  IF NOT public.is_boutique_member() THEN
    RAISE EXCEPTION 'unauthenticated';
  END IF;

  IF p_quantity IS NULL OR p_quantity < 1 THEN
    RAISE EXCEPTION 'invalid_item';
  END IF;

  IF p_product_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM products
    WHERE id = p_product_id AND storefront = 'boutique' AND category_id='clothing' AND sub_category='Sarees'
  ) THEN
    RAISE EXCEPTION 'product_unavailable';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(
      jsonb_build_array(v_uid, p_product_id, v_color, v_size)::text,
      0
    )
  );

  SELECT *
    INTO v_item
  FROM cart_items
  WHERE user_id = v_uid
    AND product_id = p_product_id
    AND color IS NOT DISTINCT FROM v_color
    AND size IS NOT DISTINCT FROM v_size
  FOR UPDATE;
  v_found := FOUND;

  IF v_found THEN
    v_quantity := v_item.quantity + p_quantity;
  ELSE
    v_quantity := p_quantity;
  END IF;


  -- Revalidate membership, live status, exact variant, price and stock.
  PERFORM public.pv_quote(
    jsonb_build_array(jsonb_build_object(
      'product_id', p_product_id,
      'quantity', v_quantity,
      'color', v_color,
      'size', v_size,
      'expected_price', p_expected_price
    )),
    NULL
  );

  IF NOT v_found THEN
    INSERT INTO cart_items (user_id, product_id, quantity, color, size)
    VALUES (v_uid, p_product_id, v_quantity, v_color, v_size)
    RETURNING * INTO v_item;
  ELSE
    UPDATE cart_items
       SET quantity = v_quantity
     WHERE id = v_item.id
     RETURNING * INTO v_item;
  END IF;

  RETURN v_item;
END;
$$;

REVOKE ALL ON FUNCTION public.add_boutique_cart_item(text, text, text, integer, numeric)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.add_boutique_cart_item(text, text, text, integer, numeric)
  TO authenticated;
