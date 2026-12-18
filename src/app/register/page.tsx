import type { Metadata } from "next";
import { RegisterForm } from "@/components/auth/RegisterForm";
import { safeNextPath } from "@/lib/safeNextPath";

export const metadata: Metadata = {
  title: "Create Account",
  description: "",
};

interface Props {
  searchParams: Promise<{ next?: string }>;
}

export default async function RegisterPage({ searchParams }: Props) {
  const sp = await searchParams;
  const next = safeNextPath(sp.next);

  return (
    <main className="mx-auto flex max-w-md flex-1 flex-col justify-center px-4 py-10 sm:px-6">
      <RegisterForm next={next} />
    </main>
  );
}
