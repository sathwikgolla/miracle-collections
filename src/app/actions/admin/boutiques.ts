"use server";

import { randomBytes } from "node:crypto";
import { revalidatePath } from "next/cache";
import { ADMIN_MESSAGES, type AdminActionResult } from "@/lib/adminActionResult";
import { requireAdmin } from "@/lib/supabase/require-admin";
import { createBoutiqueAccount, listBoutiques } from "@/lib/supabase/boutiques";
import type { AdminBoutique } from "@/lib/adminTypes";
import type { BoutiqueOrder } from "@/lib/boutiqueOrders";
import { adminSupabase } from "@/lib/supabase/admin";

/**
 * Boutique account management (main admin only).
 *
 * All actions resolve the caller's role on the server with `requireAdmin()`
 * before touching the database with the service-role client. A Boutique owner
 * (role `boutique_owner`) therefore cannot list or create Boutique accounts.
 */

export interface CreateBoutiqueInput {
  name: string;
  ownerName: string;
  email: string;
  address: string;
  phone: string;
  pincode: string;
  deliveryAddress: string;
}

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const PHONE_PATTERN = /^[0-9]{10}$/;
const PINCODE_PATTERN = /^[1-9][0-9]{5}$/;

export async function adminListBoutiques(): Promise<AdminActionResult<AdminBoutique[]>> {
  const guard = await requireAdmin();
  if (!guard.ok) return guard.failure;

  return { success: true, data: await listBoutiques() };
}

export async function adminBoutiqueOrders(): Promise<AdminActionResult<BoutiqueOrder[]>> {
  const guard = await requireAdmin();
  if (!guard.ok) return guard.failure;

  // Approval links the original submission to exactly one order. Keep the
  // submitted line and address snapshots even if the catalog changes later.
  const history: BoutiqueOrder[] = [];
  let cursor: string | undefined;
  for (;;) {
    let query = adminSupabase.from("payment_verifications").select(`
      id, submitted_at, status, customer_name, customer_phone, customer_email,
      items, shipping, orders(id, placed_at, payment_status, order_status)
    `).order("id", { ascending: false }).limit(500);
    if (cursor) query = query.lt("id", cursor);
    const { data, error } = await query;
    if (error) return { success: false, status: 500, error: ADMIN_MESSAGES.failed };
    if (!data.length) break;
    for (const row of data) {
      const items = (row.items as BoutiqueOrder["items"])
        .filter(item => item.boutique_code)
        .map(item => ({
          product_id: String(item.product_id),
          product_name: item.product_name,
          boutique_name: item.boutique_name,
          boutique_code: item.boutique_code,
          color: String(item.color ?? ""),
          size: String(item.size ?? ""),
          quantity: Number(item.quantity),
          expected_price: item.expected_price,
        }));
      if (!items.length) continue;
      const order = Array.isArray(row.orders) ? row.orders[0] : row.orders;
      const pending = row.status === "pending";
      history.push({
        requestId: row.id,
        orderId: order?.id ?? null,
        date: order?.placed_at ?? row.submitted_at,
        payment: order?.payment_status ?? (pending ? "Pending verification" : row.status === "rejected" ? "Rejected" : "Approved"),
        status: order?.order_status ?? (pending ? "Awaiting verification" : row.status === "rejected" ? "Rejected" : "Order unavailable"),
        customer: row.customer_name,
        email: row.customer_email,
        phone: row.customer_phone,
        shipping: {
          name: String(row.shipping.name ?? ""),
          phone: String(row.shipping.phone ?? ""),
          line1: String(row.shipping.line1 ?? ""),
          line2: String(row.shipping.line2 ?? ""),
          landmark: String(row.shipping.landmark ?? ""),
          city: String(row.shipping.city ?? ""),
          state: String(row.shipping.state ?? ""),
          pincode: String(row.shipping.pincode ?? ""),
        },
        items,
      });
    }
    cursor = data[data.length - 1].id;
    if (data.length < 500) break;
  }
  history.sort((a, b) => Date.parse(b.date) - Date.parse(a.date));
  return { success: true, data: history };
}

export async function adminCreateBoutique(
  input: CreateBoutiqueInput
): Promise<AdminActionResult<{ boutique: AdminBoutique; password: string }>> {
  const guard = await requireAdmin();
  if (!guard.ok) return guard.failure;

  const name = (input.name ?? "").trim();
  const ownerName = (input.ownerName ?? "").trim();
  const email = (input.email ?? "").trim();
  const password = randomBytes(24).toString("base64url") + "aA1!";
  const address = (input.address ?? "").trim();
  const phone = (input.phone ?? "").trim();
  const pincode = (input.pincode ?? "").trim();
  const deliveryAddress = (input.deliveryAddress ?? "").trim();

  if (!name || !ownerName || !email || !address || !phone || !pincode || !deliveryAddress) {
    return { success: false, status: 400, error: "All fields are required." };
  }
  if (!EMAIL_PATTERN.test(email)) {
    return { success: false, status: 400, error: "Enter a valid email address." };
  }
  if (!PHONE_PATTERN.test(phone)) {
    return { success: false, status: 400, error: "Enter a valid 10-digit phone number." };
  }
  if (!PINCODE_PATTERN.test(pincode)) {
    return { success: false, status: 400, error: "Enter a valid 6-digit PIN code." };
  }

  try {
    const result = await createBoutiqueAccount({
      name,
      ownerName,
      email,
      password,
      address,
      phone,
      pincode,
      deliveryAddress,
    });

    if ("error" in result) {
      return { success: false, status: result.status, error: result.error };
    }

    revalidatePath("/admin/boutiques");
    revalidatePath("/admin/products");
    return { success: true, data: { boutique: result.boutique, password } };
  } catch (error) {
    // Never log the input: it contains the password.
    console.error("Error creating Boutique:", error instanceof Error ? error.message : "unknown error");
    return { success: false, status: 500, error: ADMIN_MESSAGES.failed };
  }
}
