import { BoutiqueManager } from "@/components/admin/BoutiqueManager";
import { adminListBoutiques } from "@/app/actions/admin/boutiques";

/**
 * Admin → Boutique management.
 *
 * The /admin layout already verifies that the visitor is a signed-in admin
 * before this page renders, and every write runs through the admin-only
 * `adminCreateBoutique` server action.
 */
export default async function AdminBoutiquesPage() {
  const result = await adminListBoutiques();
  if (!result.success) return null;
  return <BoutiqueManager initialBoutiques={result.data} />;
}
