"use client";

import { useEffect } from "react";
import { takeBoutiqueChoice } from "@/lib/boutiqueIntent";

export default function UnavailableSaree() {
  useEffect(() => {
    try { takeBoutiqueChoice(); } catch { /* Storage may be blocked. */ }
  }, []);
  return <main className="mx-auto px-4 py-10">This saree is no longer available.</main>;
}
