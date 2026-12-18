import { notFound } from "next/navigation";
import { ProductDetailClient } from "@/components/product/ProductDetailClient";
import { getPublicBoutiqueProduct } from "@/lib/supabase/products-server";

export default async function BoutiqueProductPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const detail = await getPublicBoutiqueProduct(slug);
  if (!detail) notFound();
  return <ProductDetailClient key={detail.product.id} {...detail} />;
}
