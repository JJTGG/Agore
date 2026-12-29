import { NextResponse } from "next/server";
import { z } from "zod";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const directConversationSchema = z.object({
  userId: z.string().uuid(),
});

export async function POST(request: Request) {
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

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON body." }, { status: 400 });
  }

  const parsedBody = directConversationSchema.safeParse(body);
  if (!parsedBody.success) {
    return NextResponse.json({ error: "A valid user ID is required." }, { status: 400 });
  }

  const admin = createAdminClient();
  const { data, error } = await admin.rpc("agore_create_direct_conversation", {
    p_actor_id: user.id,
    p_target_user_id: parsedBody.data.userId,
  });

  if (error) {
    if (error.code === "22023") {
      return NextResponse.json(
        { error: "You cannot start a conversation with yourself." },
        { status: 400 },
      );
    }

    if (error.code === "P0002") {
      return NextResponse.json({ error: "User not found." }, { status: 404 });
    }

    if (error.code === "42501") {
      const blocked = error.message.includes("AGORE_DM_BLOCKED");
      return NextResponse.json(
        {
          error: blocked
            ? "You cannot message this user."
            : "This user only accepts messages from followers.",
        },
        { status: 403 },
      );
    }

    console.error("Failed to create Agore direct conversation:", error);
    return NextResponse.json(
      { error: "Unable to start the conversation." },
      { status: 500 },
    );
  }

  const created = data?.created === true;
  return NextResponse.json(
    {
      conversation: data?.conversation,
      participant: data?.participant,
      created,
    },
    { status: created ? 201 : 200 },
  );
}
