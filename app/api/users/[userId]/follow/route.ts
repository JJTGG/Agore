import { NextResponse } from "next/server";
import { z } from "zod";
import { createNotification } from "@/lib/notifications";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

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
      following: false,
    });
  }

  const { data: follow, error } = await supabase
    .from("follows")
    .select("follower_id, following_id")
    .eq("follower_id", user.id)
    .eq("following_id", targetUserId)
    .maybeSingle();

  if (error) {
    console.error(
      "Failed to load Agore follow status:",
      error,
    );

    return NextResponse.json(
      { error: "Unable to load follow status." },
      { status: 500 },
    );
  }

  return NextResponse.json({
    following: Boolean(follow),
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

  const targetUserId = parsedUserId.data;
  const admin = createAdminClient();
  const { data, error } = await admin.rpc("agore_create_follow", {
    p_actor_id: user.id,
    p_target_user_id: targetUserId,
  });

  if (error) {
    if (error.code === "22023") {
      return NextResponse.json({ error: "You cannot follow yourself." }, { status: 400 });
    }
    if (error.code === "P0002") {
      return NextResponse.json({ error: "User not found." }, { status: 404 });
    }
    if (error.code === "42501") {
      return NextResponse.json({ error: "You cannot follow this user." }, { status: 403 });
    }

    console.error("Failed to create Agore follow:", error);
    return NextResponse.json({ error: "Unable to follow this user." }, { status: 500 });
  }

  if (data?.changed === true) {
    await createNotification({
      recipientId: targetUserId,
      actorId: user.id,
      type: "follow",
      entityId: targetUserId,
    });
  }

  return NextResponse.json({
    following: true,
    changed: data?.changed === true,
    follow: data?.follow ?? null,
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
      { error: "You cannot unfollow yourself." },
      { status: 400 },
    );
  }

  const admin = createAdminClient();
  const { data, error: deleteError } = await admin.rpc("agore_remove_follow", {
    p_actor_id: user.id,
    p_target_user_id: targetUserId,
  });

  if (deleteError) {
    if (deleteError.code === "42501") {
      return NextResponse.json({ error: "An active Agoré account is required." }, { status: 403 });
    }

    console.error(
      "Failed to remove Agore follow:",
      deleteError,
    );

    return NextResponse.json(
      { error: "Unable to unfollow this user." },
      { status: 500 },
    );
  }

  return NextResponse.json({
    following: false,
    changed: data?.changed === true,
  });
}
