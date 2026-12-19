import { NextResponse } from "next/server";
import { z } from "zod";
import { createClient } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";

const userIdSchema = z.string().uuid();

type RouteContext = {
  params: Promise<{
    userId: string;
  }>;
};

async function getAuthenticatedUser() {
  const supabase = await createClient();

  const {
    data: { user },
    error,
  } = await supabase.auth.getUser();

  if (error || !user) {
    return {
      supabase,
      user: null,
    };
  }

  return {
    supabase,
    user,
  };
}

async function getTargetUserId(context: RouteContext) {
  const { userId } = await context.params;
  return userIdSchema.safeParse(userId);
}

export async function GET(_: Request, context: RouteContext) {
  const { supabase, user } = await getAuthenticatedUser();

  if (!user) {
    return NextResponse.json(
      { error: "Authentication required." },
      { status: 401 },
    );
  }

  const parsedUserId = await getTargetUserId(context);

  if (!parsedUserId.success) {
    return NextResponse.json(
      { error: "Invalid user ID." },
      { status: 400 },
    );
  }

  const targetUserId = parsedUserId.data;

  if (targetUserId === user.id) {
    return NextResponse.json({
      blocked: false,
    });
  }

  const { data: block, error } = await supabase
    .from("blocks")
    .select("blocker_id, blocked_id")
    .eq("blocker_id", user.id)
    .eq("blocked_id", targetUserId)
    .maybeSingle();

  if (error) {
    console.error(
      "Failed to load Agore block status:",
      error,
    );

    return NextResponse.json(
      { error: "Unable to load block status." },
      { status: 500 },
    );
  }

  return NextResponse.json({
    blocked: Boolean(block),
  });
}

export async function POST(_: Request, context: RouteContext) {
  const { user } = await getAuthenticatedUser();

  if (!user) {
    return NextResponse.json({ error: "Authentication required." }, { status: 401 });
  }

  const parsedUserId = await getTargetUserId(context);
  if (!parsedUserId.success) {
    return NextResponse.json({ error: "Invalid user ID." }, { status: 400 });
  }

  const admin = createAdminClient();
  const { data, error } = await admin.rpc("agore_block_user", {
    p_actor_id: user.id,
    p_target_user_id: parsedUserId.data,
  });

  if (error) {
    if (error.code === "22023") {
      return NextResponse.json({ error: "You cannot block yourself." }, { status: 400 });
    }
    if (error.code === "P0002") {
      return NextResponse.json({ error: "User not found." }, { status: 404 });
    }

    console.error("Failed to block Agore user:", error);
    return NextResponse.json({ error: "Unable to block this user." }, { status: 500 });
  }

  return NextResponse.json({
    blocked: true,
    changed: data?.changed === true,
    block: data?.block ?? null,
  });
}

export async function DELETE(_: Request, context: RouteContext) {
  const { user } = await getAuthenticatedUser();

  if (!user) {
    return NextResponse.json(
      { error: "Authentication required." },
      { status: 401 },
    );
  }

  const parsedUserId = await getTargetUserId(context);

  if (!parsedUserId.success) {
    return NextResponse.json(
      { error: "Invalid user ID." },
      { status: 400 },
    );
  }

  const targetUserId = parsedUserId.data;

  if (targetUserId === user.id) {
    return NextResponse.json(
      { error: "You cannot unblock yourself." },
      { status: 400 },
    );
  }

  const admin = createAdminClient();
  const { error: deleteError } = await admin.rpc("agore_unblock_user", {
    p_actor_id: user.id,
    p_target_user_id: targetUserId,
  });

  if (deleteError) {
    if (deleteError.code === "42501") {
      return NextResponse.json({ error: "An active Agoré account is required." }, { status: 403 });
    }

    console.error(
      "Failed to remove Agore block:",
      deleteError,
    );

    return NextResponse.json(
      { error: "Unable to unblock this user." },
      { status: 500 },
    );
  }

  return new NextResponse(null, { status: 204 });
}
