import { NextResponse } from "next/server";
import { z } from "zod";

import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const querySchema = z.object({
  direction: z.enum(["both", "followers", "following"]).default("both"),
  limit: z.coerce.number().int().min(1).max(100).default(50),
  afterAt: z.iso.datetime({ offset: true }).optional(),
  afterId: z.uuid().optional(),
}).refine((value) =>
  Boolean(value.afterAt) === Boolean(value.afterId) &&
    (value.direction !== "both" || !value.afterAt),
  "Invalid connection cursor.",
);

type RouteContext = { params: Promise<{ userId: string }> };
type Direction = "followers" | "following";
type Connection = {
  id: string;
  display_name: string;
  username: string;
  avatar_path: string | null;
  created_at: string;
};

function privateJson(body: unknown, status = 200) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "private, no-store", Vary: "Cookie" },
  });
}

export async function GET(request: Request, context: RouteContext) {
  const supabase = await createClient();
  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user) return privateJson({ error: "Authentication required." }, 401);

  const { userId } = await context.params;
  const target = z.uuid().safeParse(userId);
  if (!target.success) return privateJson({ error: "Invalid user ID." }, 400);

  const params = new URL(request.url).searchParams;
  const parsed = querySchema.safeParse({
    direction: params.get("direction") ?? undefined,
    limit: params.get("limit") ?? undefined,
    afterAt: params.get("afterAt") ?? undefined,
    afterId: params.get("afterId") ?? undefined,
  });
  if (!parsed.success) return privateJson({ error: "Invalid connection parameters." }, 400);
  const { direction, limit, afterAt, afterId } = parsed.data;
  const targetId = target.data;

  // Only the exact target/viewer block pair needs privileged lookup, to
  // preserve the explicit outgoing-block state without exposing incoming blocks.
  const admin = createAdminClient();
  const [profile, blocks] = await Promise.all([
    supabase.from("profiles").select("id, account_status").eq("id", targetId).maybeSingle(),
    admin.from("blocks").select("blocker_id, blocked_id")
      .or(`and(blocker_id.eq.${user.id},blocked_id.eq.${targetId}),and(blocker_id.eq.${targetId},blocked_id.eq.${user.id})`),
  ]);
  if (profile.error || blocks.error) {
    console.error("Failed to resolve Agore connection access:", profile.error ?? blocks.error);
    return privateJson({ error: "Unable to load profile connections." }, 500);
  }
  if (!profile.data || profile.data.account_status !== "active" ||
      blocks.data?.some((row) => row.blocker_id === targetId && row.blocked_id === user.id)) {
    return privateJson({ error: "Profile not found." }, 404);
  }
  if (blocks.data?.some((row) => row.blocker_id === user.id && row.blocked_id === targetId)) {
    return privateJson({ blocked: true, followers: [], following: [], cursors: { followers: null, following: null } });
  }

  const empty = { rows: [] as Connection[], cursor: null as { afterAt: string; afterId: string } | null };
  async function loadPage(kind: Direction) {
    if (direction !== "both" && direction !== kind) return empty;
    const { data, error } = await supabase.rpc("agore_connection_page", {
      p_target_id: targetId, p_direction: kind, p_limit: limit,
      p_after_at: afterAt ?? null, p_after_id: afterId ?? null,
    });
    if (error) throw new Error("Agore connection query failed.");
    const records = (data ?? []) as Connection[];
    const rows = records.slice(0, limit);
    const last = rows[rows.length - 1];
    return {
      rows,
      cursor: records.length > limit && last
        ? { afterAt: last.created_at, afterId: last.id }
        : null,
    };
  }

  try {
    const [followers, following] = await Promise.all([loadPage("followers"), loadPage("following")]);
    return privateJson({
      blocked: false,
      followers: followers.rows,
      following: following.rows,
      cursors: { followers: followers.cursor, following: following.cursor },
    });
  } catch {
    return privateJson({ error: "Unable to load profile connections." }, 500);
  }
}
