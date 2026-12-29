import { NextResponse } from "next/server";
import { z } from "zod";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const groupConversationSchema = z.object({
  name: z.string().trim().min(1).max(80),
  description: z.string().trim().max(500).optional().default(""),
  memberIds: z
    .array(z.string().uuid())
    .min(1, "Select at least one other member.")
    .max(49, "A group can have at most 50 members."),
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
    return NextResponse.json(
      { error: "Invalid JSON body." },
      { status: 400 },
    );
  }

  const parsedBody = groupConversationSchema.safeParse(body);
  if (!parsedBody.success) {
    return NextResponse.json(
      {
        error:
          parsedBody.error.issues[0]?.message ??
          "Invalid group details.",
      },
      { status: 400 },
    );
  }

  const memberIds = [
    ...new Set(parsedBody.data.memberIds.filter((id) => id !== user.id)),
  ];

  if (memberIds.length === 0) {
    return NextResponse.json(
      { error: "Select at least one other member." },
      { status: 400 },
    );
  }

  if (memberIds.length > 49) {
    return NextResponse.json(
      { error: "A group can have at most 50 members." },
      { status: 400 },
    );
  }

  const admin = createAdminClient();
  const { data, error } = await admin.rpc("agore_create_group", {
    p_actor_id: user.id,
    p_name: parsedBody.data.name,
    p_description: parsedBody.data.description.trim(),
    p_member_ids: memberIds,
  });

  if (error) {
    if (error.code === "22023") {
      return NextResponse.json(
        { error: "The group details or selected members are invalid." },
        { status: 400 },
      );
    }

    if (error.code === "P0002") {
      return NextResponse.json(
        { error: "One or more selected users are unavailable." },
        { status: 400 },
      );
    }

    if (error.code === "42501") {
      return NextResponse.json(
        {
          error:
            "You cannot create a group when selected members have an active block relationship.",
        },
        { status: 403 },
      );
    }

    console.error("Failed to create Agore group:", error);
    return NextResponse.json(
      { error: "Unable to create the group." },
      { status: 500 },
    );
  }

  const conversation = (
    data as { conversation?: Record<string, unknown> } | null
  )?.conversation;

  if (!conversation || typeof conversation.id !== "string") {
    console.error("Agore group creation returned an invalid result.");
    return NextResponse.json(
      { error: "Unable to verify the created group." },
      { status: 500 },
    );
  }

  return NextResponse.json(
    {
      conversation,
      members: [
        { id: user.id, role: "admin" },
        ...memberIds.map((id) => ({ id, role: "member" })),
      ],
    },
    { status: 201 },
  );
}
