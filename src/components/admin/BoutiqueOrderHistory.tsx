import { Modal } from "@/components/ui/Modal";
import type { AdminBoutique } from "@/lib/adminTypes";
import type { BoutiqueOrder } from "@/lib/boutiqueOrders";
import { formatOrderAddress } from "@/lib/orderAddress";
import { formatPrice } from "@/lib/utils";

export function BoutiqueOrderHistory({ boutique, orders, onClose }: {
  boutique: AdminBoutique;
  orders: BoutiqueOrder[];
  onClose: () => void;
}) {
  return (
    <Modal open title={`${boutique.name} · Orders`} onClose={onClose} className="sm:max-w-3xl">
      <div className="max-h-[70vh] space-y-3 overflow-y-auto text-xs text-neutral-700">
        <p className="font-mono">{boutique.code}</p>
        <p>Pending quantities include payment requests and placed orders awaiting confirmation.</p>
        {!orders.length && <p className="py-6 text-center">No orders for this Boutique yet.</p>}
        {orders.map(order => (
          <article key={order.requestId} className="rounded-xl border border-neutral-200 p-4 space-y-2">
            <div className="flex flex-wrap justify-between gap-2">
              <h3 className="font-bold text-black">{order.orderId || `Payment request ${order.requestId}`}</h3>
              <time dateTime={order.date}>{new Date(order.date).toLocaleString("en-IN", {
                dateStyle: "medium", timeStyle: "short", timeZone: "Asia/Kolkata",
              })} IST</time>
            </div>
            <p className="font-semibold">{order.customer}</p>
            {order.items.map((item, index) => (
              <div key={index} className="flex justify-between gap-3">
                <span>{item.product_name || item.product_id} {[item.color, item.size].filter(Boolean).join(" / ")}</span>
                <strong className="shrink-0">Qty {item.quantity}</strong>
              </div>
            ))}
            <div className="flex flex-wrap gap-x-5 gap-y-1">
              <span>Payment · <strong>{order.payment}</strong></span>
              <span>Order · <strong>{order.status}</strong></span>
            </div>
            <details>
              <summary className="cursor-pointer font-semibold text-black">View Details</summary>
              <div className="mt-3 grid gap-4 rounded-lg bg-neutral-50 p-3 sm:grid-cols-2">
                <div className="space-y-1 break-words">
                  <h4 className="font-bold">Customer</h4>
                  <p>{order.customer}</p>
                  <p>{order.phone}</p>
                  <p>{order.email || "Email unavailable"}</p>
                </div>
                <div>
                  <h4 className="font-bold">Customer delivery address</h4>
                  <p className="mt-1 whitespace-pre-line leading-5">{formatOrderAddress(order.shipping) || "Address unavailable"}</p>
                </div>
                {order.items.map((item, index) => (
                  <div key={index} className="border-t border-neutral-200 pt-2 break-words sm:col-span-2">
                    <p className="font-semibold">{item.boutique_name} · {item.boutique_code}</p>
                    <p>{item.product_name} · {item.product_id}</p>
                    <p>{item.color && `Colour ${item.color} · `}{item.size && `Size ${item.size} · `}
                      Qty {item.quantity}{item.expected_price != null && ` × ${formatPrice(item.expected_price)}`}</p>
                  </div>
                ))}
              </div>
            </details>
          </article>
        ))}
      </div>
    </Modal>
  );
}
