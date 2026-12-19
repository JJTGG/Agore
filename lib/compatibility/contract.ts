import { NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";
import { parseContractPhase, type ContractPhase } from "./contract-phase";

export async function getSharedBackendPhase(): Promise<ContractPhase> {
  try {
    const admin = createAdminClient();
    const { data, error } = await admin.rpc("agore_shared_backend_phase");
    if (error) return "transition";
    return parseContractPhase(data);
  } catch {
    return "transition";
  }
}

export function contractUnavailable() {
  return NextResponse.json(
    { error: "Agoré is temporarily updating its data services. Please try again shortly.", code: "SHARED_BACKEND_TRANSITION" },
    { status: 503, headers: { "Cache-Control": "private, no-store", "Retry-After": "30" } },
  );
}

export async function runCompatibleRoute<Args extends unknown[]>(
  legacy: (...args: Args) => Promise<Response>,
  upgraded: (...args: Args) => Promise<Response>,
  args: Args,
): Promise<Response> {
  // Authenticate before calling any service-role function. The selected
  // handler also performs its original authentication/authorization checks.
  const supabase = await createClient();
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error || !user) return NextResponse.json({ error: "Authentication required." }, { status: 401 });
  const phase = await getSharedBackendPhase();
  // Never retry with a legacy handler when an upgraded handler fails.
  switch (phase) {
    case "legacy": return legacy(...args);
    case "v1": return upgraded(...args);
    default: return contractUnavailable();
  }
}
