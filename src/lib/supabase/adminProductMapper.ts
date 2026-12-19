import 'server-only';
import { transformProduct } from './productMapper';

// Only guarded administrator reads can attach a cost to a product.
export function transformAdminProduct(row: Parameters<typeof transformProduct>[0]) {
  return {
    ...transformProduct(row),
    costPrice: row.cost_price == null ? undefined : Number(row.cost_price),
  };
}
