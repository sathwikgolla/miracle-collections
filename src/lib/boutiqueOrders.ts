import type { AdminPaymentVerification } from "./adminTypes";
import type { OrderAddress } from "./orderAddress";
import { orderLifecycleIndex } from "./orderStatus";

export interface BoutiqueOrder {
  requestId: string;
  orderId: string | null;
  date: string;
  payment: string;
  status: string;
  customer: string;
  email: string | null;
  phone: string;
  shipping: OrderAddress;
  items: AdminPaymentVerification["items"];
}

// One checkout can contribute several lines to each of several Boutiques.
// Group by the permanent code captured at checkout, never by today's catalog.
export function groupBoutiqueOrders(records: BoutiqueOrder[]) {
  const groups = new Map<string, { orders: BoutiqueOrder[]; placed: number; confirmed: number; pending: number }>();
  for (const record of records) {
    const lines = new Map<string, BoutiqueOrder["items"]>();
    for (const item of record.items) {
      if (!item.boutique_code) continue;
      const items = lines.get(item.boutique_code) ?? [];
      items.push(item);
      lines.set(item.boutique_code, items);
    }
    for (const [code, items] of lines) {
      const group = groups.get(code) ?? { orders: [] as BoutiqueOrder[], placed: 0, confirmed: 0, pending: 0 };
      group.orders.push({ ...record, items });
      if (record.orderId) group.placed++;
      const qty = items.reduce((sum, item) => sum + Number(item.quantity), 0);
      const stage = orderLifecycleIndex(record.status);
      if (record.status !== "Payment Rejected" && !["Failed", "Rejected", "Refunded"].includes(record.payment)) {
        if (stage > 0) group.confirmed += qty;
        else if (stage === 0 || record.payment === "Pending verification") group.pending += qty;
      }
      groups.set(code, group);
    }
  }
  return groups;
}
