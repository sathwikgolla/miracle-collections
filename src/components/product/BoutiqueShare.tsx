"use client";

import { Copy } from "lucide-react";
import { useState } from "react";
import { productionBoutiqueUrl } from "@/lib/passwordRecovery";

export function BoutiqueShare({ slug }: { slug: string }) {
  const url = `${productionBoutiqueUrl()}/${encodeURIComponent(slug)}`;
  const [message, setMessage] = useState("");

  async function copy() {
    try {
      await navigator.clipboard.writeText(url);
      setMessage("Link copied successfully.");
    } catch {
      setMessage("Select the link and copy it manually.");
    }
  }

  return (
    <section className="mt-5 text-sm">
      <h2 className="mb-1.5 font-bold text-black">Share this saree</h2>
      <div className="flex flex-wrap items-center gap-2">
        <span className="min-w-0 flex-1 select-all text-neutral-600 [overflow-wrap:anywhere]">{url}</span>
        <button type="button" onClick={copy} className="flex items-center gap-1.5 rounded-md border border-neutral-300 px-3 py-2 font-semibold hover:border-black">
          <Copy size={15} /> Copy Link
        </button>
      </div>
      <p role="status" className="text-xs text-neutral-600">{message}</p>
    </section>
  );
}
