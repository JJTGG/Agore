import { NextResponse } from "next/server";
import { z } from "zod";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

const addMemberSchema = z.object({
  userId: z.string().uuid(),
});

const updateMemberRoleSchema = z.object({
  userId: z.string().uuid(),
  role: z.enum(["admin", "member"]),
});

type RouteContext = {
  params: Promise<{
    conversationId: string;
  }>;
};

type Conversation = {
  id: string;
  type: "direct" | "group";
  created_by: string;
};

type Membership = {
  conversation_id: string;
  user_id: string;
  role: string;
  joined_at: string;
  left_at: string | null;
  last_read_at: string | null;
};

function invalidConversationId() {
  return NextResponse.json(
    { error: "A valid conversation ID is required." },
    { status: 400 },
  );
}

async function getAuthenticatedUser() {
  const supabase = await createClient();

  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError || !user) {
    return {
      user: null,
      response: NextResponse.json(
        { error: "Authentication required." },
        { status: 401 },
      ),
    };
  }

  return {
    user,
    response: null,
  };
}

async function getGroupConversation(
  admin: ReturnType<typeof createAdminClient>,
  conversationId: string,
) {
  const { data: conversation, error } = await admin
    .from("conversations")
    .select("id, type, created_by")
    .eq("id", conversationId)
    .maybeSingle();

  if (error) {
    console.error(
      "Failed to load Agore group conversation:",
      error,
    );

    return {
      conversation: null,
      response: NextResponse.json(
        { error: "Unable to access this group." },
        { status: 500 },
      ),
    };
  }

  if (!conversation) {
    return {
      conversation: null,
      response: NextResponse.json(
        { error: "Conversation not found." },
        { status: 404 },
      ),
    };
  }

  if ((conversation as Conversation).type !== "group") {
    return {
      conversation: null,
      response: NextResponse.json(
        { error: "This conversation is not a group." },
        { status: 400 },
      ),
    };
  }

  return {
    conversation: conversation as Conversation,
    response: null,
  };
}

export async function GET(
  request: Request,
  context: RouteContext,
) {
  const { user, response } = await getAuthenticatedUser();

  if (!user) {
    return response;
  }

  const { conversationId } = await context.params;

  if (!z.string().uuid().safeParse(conversationId).success) {
    return invalidConversationId();
  }

  const admin = createAdminClient();

  const {
    conversation,
    response: conversationResponse,
  } = await getGroupConversation(admin, conversationId);

  if (!conversation) {
    return conversationResponse;
  }

  const { data: membership, error: membershipError } =
    await admin
      .from("conversation_members")
      .select(`
        conversation_id,
        user_id,
        role,
        joined_at,
        left_at,
        last_read_at
      `)
      .eq("conversation_id", conversationId)
      .eq("user_id", user.id)
      .is("left_at", null)
      .maybeSingle();

  if (membershipError) {
    console.error(
      "Failed to verify Agore group membership:",
      membershipError,
    );

    return NextResponse.json(
      { error: "Unable to load group members." },
      { status: 500 },
    );
  }

  if (!membership) {
    return NextResponse.json(
      { error: "You are not a member of this group." },
      { status: 403 },
    );
  }

  const { data: members, error: membersError } =
    await admin
      .from("conversation_members")
      .select(`
        conversation_id,
        user_id,
        role,
        joined_at,
        left_at,
        last_read_at
      `)
      .eq("conversation_id", conversationId)
      .is("left_at", null)
      .order("joined_at", { ascending: true });

  if (membersError) {
    console.error(
      "Failed to load Agore group members:",
      membersError,
    );

    return NextResponse.json(
      { error: "Unable to load group members." },
      { status: 500 },
    );
  }

  const userIds = [
    ...new Set(
      (members ?? []).map(
        (member: Membership) => member.user_id,
      ),
    ),
  ];

  let profiles: Array<{
    id: string;
    display_name: string;
    username: string;
    avatar_path: string | null;
  }> = [];

  if (userIds.length > 0) {
    const {
      data: profileRows,
      error: profilesError,
    } = await admin
      .from("profiles")
      .select("id, display_name, username, avatar_path")
      .in("id", userIds)
      .eq("account_status", "active");

    if (profilesError) {
      console.error(
        "Failed to load Agore group member profiles:",
        profilesError,
      );

      return NextResponse.json(
        { error: "Unable to load group members." },
        { status: 500 },
      );
    }

    profiles = profileRows ?? [];
  }

  const profileMap = new Map(
    profiles.map((profile) => [
      profile.id,
      profile,
    ]),
  );

  const result = (members ?? []).map(
    (member: Membership) => ({
      userId: member.user_id,
      role: member.role,
      joinedAt: member.joined_at,
      profile: profileMap.get(member.user_id) ?? null,
    }),
  );

  return NextResponse.json({
    conversation: {
      id: conversation.id,
      type: conversation.type,
      createdBy: conversation.created_by,
    },
    members: result,
    currentUserRole: membership.role,
  });
}

export async function POST(
  request: Request,
  context: RouteContext,
) {
  const { user, response } = await getAuthenticatedUser();

  if (!user) {
    return response;
  }

  const { conversationId } = await context.params;

  if (!z.string().uuid().safeParse(conversationId).success) {
    return invalidConversationId();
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

  const parsedBody = addMemberSchema.safeParse(body);

  if (!parsedBody.success) {
    return NextResponse.json(
      { error: "A valid user ID is required." },
      { status: 400 },
    );
  }

  const targetUserId = parsedBody.data.userId;
  const admin = createAdminClient();

  const {
    conversation,
    response: conversationResponse,
  } = await getGroupConversation(
    admin,
    conversationId,
  );

  if (!conversation) {
    return conversationResponse;
  }

  const {
    data: callerMembership,
    error: callerMembershipError,
  } = await admin
    .from("conversation_members")
    .select("role")
    .eq("conversation_id", conversationId)
    .eq("user_id", user.id)
    .is("left_at", null)
    .maybeSingle();

  if (callerMembershipError) {
    console.error(
      "Failed to verify Agore group admin membership:",
      callerMembershipError,
    );

    return NextResponse.json(
      { error: "Unable to add the member." },
      { status: 500 },
    );
  }

  if (
    !callerMembership ||
    callerMembership.role !== "admin"
  ) {
    return NextResponse.json(
      { error: "Only active group admins can add members." },
      { status: 403 },
    );
  }

  const {
    data: targetProfile,
    error: targetProfileError,
  } = await admin
    .from("profiles")
    .select(
      "id, display_name, username, avatar_path, account_status",
    )
    .eq("id", targetUserId)
    .eq("account_status", "active")
    .maybeSingle();

  if (targetProfileError) {
    console.error(
      "Failed to load Agore group member target:",
      targetProfileError,
    );

    return NextResponse.json(
      { error: "Unable to add the member." },
      { status: 500 },
    );
  }

  if (!targetProfile) {
    return NextResponse.json(
      { error: "User not found or unavailable." },
      { status: 404 },
    );
  }

  // Load every currently active member. A new member must
  // be checked against the entire group, not just the admin
  // who initiated the addition.
  const {
    data: activeMembers,
    error: activeMembersError,
  } = await admin
    .from("conversation_members")
    .select("user_id")
    .eq("conversation_id", conversationId)
    .is("left_at", null);

  if (activeMembersError) {
    console.error(
      "Failed to load active Agore group members for block validation:",
      activeMembersError,
    );

    return NextResponse.json(
      { error: "Unable to add the member." },
      { status: 500 },
    );
  }

  const existingMemberIds = [
    ...new Set(
      (activeMembers ?? []).map(
        (member) => member.user_id,
      ),
    ),
  ];

  if (existingMemberIds.length === 0) {
    return NextResponse.json(
      { error: "Unable to verify the current group members." },
      { status: 500 },
    );
  }

  // Include the proposed member and all active members.
  // The additional OR filter limits the block check to
  // relationships involving the proposed member, avoiding
  // rejection because of unrelated pre-existing blocks.
  const participantIds = [
    ...new Set([
      ...existingMemberIds,
      targetUserId,
    ]),
  ];

  const {
    data: blockRelationships,
    error: blockError,
  } = await admin
    .from("blocks")
    .select("blocker_id, blocked_id")
    .in("blocker_id", participantIds)
    .in("blocked_id", participantIds)
    .or(
      `blocker_id.eq.${targetUserId},blocked_id.eq.${targetUserId}`,
    )
    .limit(1);

  if (blockError) {
    console.error(
      "Failed to check Agore group participant block relationships:",
      blockError,
    );

    return NextResponse.json(
      { error: "Unable to add the member." },
      { status: 500 },
    );
  }

  if (
    blockRelationships &&
    blockRelationships.length > 0
  ) {
    return NextResponse.json(
      {
        error:
          "You cannot add this user because an active block exists between them and a current group member.",
      },
      { status: 403 },
    );
  }

  const { data: addResult, error: addError } = await admin.rpc(
    "agore_add_group_member",
    {
      p_conversation_id: conversationId,
      p_actor_id: user.id,
      p_target_user_id: targetUserId,
    },
  );

  if (addError) {
    if (addError.code === "42501") {
      if (addError.message?.includes("AGORE_GROUP_BLOCKED_MEMBER")) {
        return NextResponse.json(
          {
            error:
              "You cannot add this user because an active block exists between them and a current group member.",
          },
          { status: 403 },
        );
      }

      return NextResponse.json(
        { error: "Only group admins can add members." },
        { status: 403 },
      );
    }

    if (addError.code === "23505") {
      return NextResponse.json(
        { error: "That user is already a member of this group." },
        { status: 409 },
      );
    }

    if (
      addError.code === "23514" &&
      addError.message?.includes("AGORE_GROUP_MEMBER_LIMIT")
    ) {
      return NextResponse.json(
        { error: "This group has reached its 50-member limit." },
        { status: 400 },
      );
    }

    if (addError.code === "P0002") {
      return NextResponse.json(
        { error: "User or group is unavailable." },
        { status: 404 },
      );
    }

    console.error("Failed to add Agore group member:", addError);
    return NextResponse.json(
      { error: "Unable to add the member." },
      { status: 500 },
    );
  }

  const membership = (addResult as { member?: Record<string, unknown> } | null)?.member;

  if (!membership) {
    return NextResponse.json(
      { error: "Unable to verify the new group membership." },
      { status: 500 },
    );
  }

  return NextResponse.json(
    {
      member: {
        ...membership,
        profile: targetProfile,
      },
    },
    { status: 201 },
  );
}

export async function PATCH(
  request: Request,
  context: RouteContext,
) {
  const { user, response } = await getAuthenticatedUser();

  if (!user) {
    return response;
  }

  const { conversationId } = await context.params;

  if (!z.string().uuid().safeParse(conversationId).success) {
    return invalidConversationId();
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

  const parsedBody = updateMemberRoleSchema.safeParse(body);

  if (!parsedBody.success) {
    return NextResponse.json(
      {
        error:
          parsedBody.error.issues[0]?.message ??
          "Invalid member role update.",
      },
      { status: 400 },
    );
  }

  const admin = createAdminClient();
  const { data, error } = await admin.rpc(
    "agore_update_group_member_role",
    {
      p_conversation_id: conversationId,
      p_actor_id: user.id,
      p_target_user_id: parsedBody.data.userId,
      p_role: parsedBody.data.role,
    },
  );

  if (error) {
    if (error.code === "42501") {
      return NextResponse.json(
        { error: "Only active group admins can change member roles." },
        { status: 403 },
      );
    }

    if (error.code === "P0002") {
      return NextResponse.json(
        { error: "The group or active member could not be found." },
        { status: 404 },
      );
    }

    if (
      error.code === "23514" &&
      error.message?.includes("AGORE_LAST_GROUP_ADMIN")
    ) {
      return NextResponse.json(
        { error: "The last group admin cannot be demoted. Assign another admin first." },
        { status: 409 },
      );
    }

    console.error("Failed to update Agore group member role:", error);
    return NextResponse.json(
      { error: "Unable to update member role." },
      { status: 500 },
    );
  }

  return NextResponse.json(data);
}

export async function DELETE(
  request: Request,
  context: RouteContext,
) {
  const { user, response } = await getAuthenticatedUser();

  if (!user) {
    return response;
  }

  const { conversationId } = await context.params;

  if (!z.string().uuid().safeParse(conversationId).success) {
    return invalidConversationId();
  }

  let targetUserId = user.id;

  try {
    const requestedUserId = new URL(request.url).searchParams.get("userId");

    if (requestedUserId) {
      if (!z.string().uuid().safeParse(requestedUserId).success) {
        return NextResponse.json(
          { error: "Invalid member user ID." },
          { status: 400 },
        );
      }

      targetUserId = requestedUserId;
    }
  } catch {
    return NextResponse.json(
      { error: "Invalid member request." },
      { status: 400 },
    );
  }

  const admin = createAdminClient();
  const { data, error } = await admin.rpc(
    "agore_remove_group_member",
    {
      p_conversation_id: conversationId,
      p_actor_id: user.id,
      p_target_user_id: targetUserId,
    },
  );

  if (error) {
    if (error.code === "42501") {
      return NextResponse.json(
        { error: "Only active group admins can remove other members." },
        { status: 403 },
      );
    }

    if (error.code === "P0002") {
      return NextResponse.json(
        { error: "The group or active member could not be found." },
        { status: 404 },
      );
    }

    if (
      error.code === "23514" &&
      error.message?.includes("AGORE_LAST_GROUP_ADMIN")
    ) {
      return NextResponse.json(
        { error: "The last group admin cannot leave or be removed. Assign another admin first." },
        { status: 409 },
      );
    }

    console.error("Failed to update Agore group membership:", error);
    return NextResponse.json(
      { error: "Unable to update group membership." },
      { status: 500 },
    );
  }

  return NextResponse.json(data);
}
