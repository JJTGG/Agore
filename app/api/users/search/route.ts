import { NextResponse } from "next/server";
import { z } from "zod";
import { createClient } from "@/lib/supabase/server";
import { escapeLikePattern } from "@/lib/search/postgrest-like";

const searchSchema = z.object({
  q: z.string().trim().min(2).max(50),
  limit: z.coerce.number().int().min(1).max(20).default(20),
});

export async function GET(request: Request) {
  const supabase = await createClient();

  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError || !user) {
    return NextResponse.json(
      { error: "Authentication required." },
      { status: 401 },
    );
  }

  const searchParams = new URL(request.url).searchParams;

  const parsedQuery = searchSchema.safeParse({
    q: searchParams.get("q") ?? "",
    limit: searchParams.get("limit") ?? undefined,
  });

  if (!parsedQuery.success) {
    return NextResponse.json(
      {
        error:
          parsedQuery.error.issues[0]?.message ??
          "Invalid search query.",
      },
      { status: 400 },
    );
  }

  const searchTerm = escapeLikePattern(parsedQuery.data.q);
  const limit = parsedQuery.data.limit;

  const usernameQuery = supabase
    .from("agore_discoverable_profiles")
    .select("id, display_name, username, bio, avatar_path, created_at")
    .ilike("username", `${searchTerm}%`)
    .order("username", { ascending: true })
    .order("id", { ascending: true })
    .limit(limit);

  const displayNameQuery = supabase
    .from("agore_discoverable_profiles")
    .select("id, display_name, username, bio, avatar_path, created_at")
    .ilike("display_name", `%${searchTerm}%`)
    .order("display_name", { ascending: true })
    .order("id", { ascending: true })
    .limit(limit);

  const [usernameResult, displayNameResult] = await Promise.all([
    usernameQuery,
    displayNameQuery,
  ]);

  if (usernameResult.error || displayNameResult.error) {
    console.error(
      "Failed to search Agore profiles:",
      {
        usernameError: usernameResult.error,
        displayNameError: displayNameResult.error,
      },
    );

    return NextResponse.json(
      { error: "Unable to search people." },
      { status: 500 },
    );
  }

  const mergedProfiles = new Map<
    string,
    NonNullable<typeof usernameResult.data>[number]
  >();

  for (const profile of usernameResult.data ?? []) {
    mergedProfiles.set(profile.id, profile);
  }

  for (const profile of displayNameResult.data ?? []) {
    mergedProfiles.set(profile.id, profile);
  }

  const profiles = Array.from(mergedProfiles.values()).slice(0, limit);

  return NextResponse.json({
    people: profiles,
  });
}
