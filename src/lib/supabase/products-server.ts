import 'server-only';
import { connection } from 'next/server';
import { redirect } from 'next/navigation';
import { boutiquePath } from '@/lib/boutique';

import { createClient } from './server';
import { transformProduct } from './productMapper';
import type { Product } from '@/lib/types';

/**
 * Server-side product reads used by Server Components (e.g. the product detail
 * page and its metadata). Uses the cookie-aware server client so no
 * browser-only client is evaluated during SSR.
 */
export async function getProductBySlug(slug: string): Promise<Product | null> {
  try {
    const supabase = await createClient();

    const { data, error } = await supabase
      .from('products')
      .select(`
        *,
        product_variants (*)
      `)
      .eq('storefront', 'regular')
      .eq('slug', slug)
      .single();

    if (error) throw error;

    return transformProduct(data);
  } catch (error) {
    console.error('Error fetching product by slug:', error);
    return null;
  }
}

// The public page may read one published saree. Never use a wildcard or
// return the underlying service-role row (especially the Boutique record).
export async function getPublicBoutiqueProduct(slug: string) {
  if (!slug || /[/\\\u0000-\u001f]/.test(slug)) return null;
  await connection();
  const { adminSupabase } = await import('./admin');
  const { data, error } = await adminSupabase.from('products').select(`
    id, slug, storefront, name, brand, description, category_id, sub_category,
    price, mrp, rating, reviews, images, colors, sizes, badges, specifications, stock,
    product_variants(color, size, stock, price_override),
    boutiques(name)
  `).eq('slug', slug).eq('storefront', 'boutique').eq('status', 'live')
    .eq('category_id', 'clothing').eq('sub_category', 'Sarees').maybeSingle();
  if (error) throw error;
  if (!data) return null;
  const boutique = Array.isArray(data.boutiques) ? data.boutiques[0] : data.boutiques;
  const boutiqueName = boutique?.name?.trim() || null;
  if (!boutiqueName) console.warn("Missing Boutique assignment for product", data.id);
  return { product: transformProduct(data), boutiqueName };
}

export async function getBoutiqueProducts(): Promise<Product[]> {
  const client = await createClient();
  const { data: { user } } = await client.auth.getUser();
  if (!user || user.is_anonymous) redirect(`/login?next=${encodeURIComponent(boutiquePath())}`);
  const query = client.from('products').select('*, product_variants(*)')
    .eq('storefront', 'boutique').eq('status', 'live').eq('category_id', 'clothing').eq('sub_category', 'Sarees');
  const { data, error } = await query.order('created_at', { ascending: false })
    .order('id', { ascending: false });
  if (error) throw error;
  return data.map(transformProduct);
}
