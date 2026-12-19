import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { getSharedBackendPhase } from "@/lib/compatibility/contract";

export async function GET() {
  const supabase = await createClient();
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error || !user) return NextResponse.json({ error: "Authentication required." }, { status: 401 });
  return NextResponse.json({ phase: await getSharedBackendPhase() }, { headers: { "Cache-Control": "private, no-store" } });
}
