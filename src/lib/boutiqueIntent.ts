import { boutiquePath, boutiqueSelection } from "./boutique";
import type { Product } from "./types";

const key = "miracle.boutique.purchase";
const lifetime = 15 * 60 * 1000;

export interface BoutiqueChoice {
  buyNow: boolean;
  qty: number;
  color?: string;
  size?: string;
}

export function boutiqueLoginPath(product: Product, choice: BoutiqueChoice) {
  const path = boutiquePath(product.slug);
  const nonce = crypto.randomUUID();
  const { price } = boutiqueSelection(product, choice.color, choice.size);
  sessionStorage.setItem(key, JSON.stringify({
    ...choice, productId: product.id, price, nonce, created: Date.now(),
  }));
  return `/login?next=${encodeURIComponent(path + "?resume=" + nonce)}`;
}

// Consume synchronously before any network call, including on repeated callbacks.
// The cart RPC independently checks the signed-in user, variant, price and stock.
export function takeBoutiqueChoice(product?: Product): BoutiqueChoice | undefined {
  const nonce = new URLSearchParams(location.search).get("resume");
  if (!nonce) return;
  history.replaceState(null, "", location.pathname);
  const raw = sessionStorage.getItem(key);
  if (!raw) return;
  let saved;
  try {
    saved = JSON.parse(raw);
  } catch {
    sessionStorage.removeItem(key);
    throw new Error("Please select the saree again.");
  }
  if (saved?.nonce !== nonce) return;
  sessionStorage.removeItem(key);
  if (!product) return;
  const { created, productId, qty, color, size, price, buyNow } = saved;
  if (!Number.isSafeInteger(created) || created > Date.now() || Date.now() - created > lifetime)
    throw new Error("Your selection expired. Please select the saree again.");
  if (productId !== product.id || typeof buyNow !== "boolean" ||
      !Number.isSafeInteger(qty) || qty < 1 ||
      (color !== undefined && typeof color !== "string") ||
      (size !== undefined && typeof size !== "string"))
    throw new Error("Please select the saree again.");
  const current = boutiqueSelection(product, color, size);
  if (current.stock < qty) throw new Error("This selection is no longer available in that quantity.");
  if (current.price !== price) throw new Error("The price changed. Please review the new price before continuing.");
  return { qty, color, size, buyNow };
}
