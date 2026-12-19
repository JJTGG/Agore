
import { createServerClient } from "@supabase/ssr";
import {
  getSafeAuthReturnPath,
  requiresMfaChallenge,
} from "@/lib/identity/account-policy";
import {
  NextResponse,
  type NextRequest,
} from "next/server";

import {
  getConversationMessagingAccess,
} from "@/lib/messaging/conversation-access";
import {
  checkAgoreRateLimit,
  getAgoreRateLimitBucket,
} from "@/lib/security/rate-limit";

function getConversationIdFromPath(
  pathname: string,
) {
  const match = pathname.match(
    /^\/api\/conversations\/([^/]+)(?:\/|$)/,
  );

  const conversationId = match?.[1];

  if (
    !conversationId ||
    !/^[0-9a-fA-F-]{36}$/.test(
      conversationId,
    )
  ) {
    return null;
  }

  return conversationId;
}

export async function updateSession(
  request: NextRequest,
) {
  let response = NextResponse.next({
    request,
  });

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env
      .NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(
            ({ name, value }) => {
              request.cookies.set(
                name,
                value,
              );
            },
          );

          response = NextResponse.next({
            request,
          });

          cookiesToSet.forEach(
            ({
              name,
              value,
              options,
            }) => {
              response.cookies.set(
                name,
                value,
                options,
              );
            },
          );
        },
      },
    },
  );

  const {
    data: claimsData,
  } = await supabase.auth.getClaims();

  const userId =
    typeof claimsData?.claims?.sub ===
    "string"
      ? claimsData.claims.sub
      : null;

  const pathname = request.nextUrl.pathname;
  const isApiRequest =
    pathname.startsWith("/api/");
  const isAuthApiRequest =
    pathname === "/api/auth" ||
    pathname.startsWith("/api/auth/");

  /*
   * Enforce the provider's AAL2 requirement at the server boundary.
   * Client-side redirects are UX only; API and page requests must not
   * continue with an AAL1 session when a verified factor is required.
   * The verification page itself is the only authenticated page exempted.
   */
  if (
    userId &&
    !isAuthApiRequest &&
    pathname !== "/auth/mfa"
  ) {
    const {
      data: assurance,
      error: assuranceError,
    } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();

    if (assuranceError) {
      console.error(
        "Unable to verify Agore MFA assurance level:",
        assuranceError,
      );

      if (isApiRequest) {
        return NextResponse.json(
          {
            error: "Account security could not be verified. Please try again.",
            code: "MFA_ASSURANCE_UNAVAILABLE",
          },
          { status: 503, headers: { "cache-control": "no-store" } },
        );
      }

      const verificationUrl = request.nextUrl.clone();
      verificationUrl.pathname = "/auth/mfa";
      verificationUrl.search = "";
      verificationUrl.searchParams.set(
        "next",
        getSafeAuthReturnPath(pathname),
      );
      const verificationResponse = NextResponse.redirect(verificationUrl);
      response.cookies.getAll().forEach((cookie) => {
        verificationResponse.cookies.set(cookie);
      });
      return verificationResponse;
    }

    if (
      requiresMfaChallenge(
        assurance.currentLevel,
        assurance.nextLevel,
      )
    ) {
      if (isApiRequest) {
        return NextResponse.json(
          {
            error: "Complete authenticator verification before continuing.",
            code: "MFA_REQUIRED",
          },
          { status: 403, headers: { "cache-control": "no-store" } },
        );
      }

      const verificationUrl = request.nextUrl.clone();
      verificationUrl.pathname = "/auth/mfa";
      verificationUrl.search = "";
      verificationUrl.searchParams.set(
        "next",
        getSafeAuthReturnPath(pathname),
      );
      const verificationResponse = NextResponse.redirect(verificationUrl);
      response.cookies.getAll().forEach((cookie) => {
        verificationResponse.cookies.set(cookie);
      });
      return verificationResponse;
    }
  }

  /*
   * Restrict API access for accounts that are not active.
   * Auth endpoints remain available for authentication
   * and account recovery flows.
   *
   * A missing profile is not treated as a restricted
   * account because new users may still need onboarding.
   */
  if (
    userId &&
    isApiRequest &&
    !isAuthApiRequest
  ) {
    const {
      data: profile,
      error: profileError,
    } = await supabase
      .from("profiles")
      .select("account_status")
      .eq("id", userId)
      .maybeSingle();

    if (profileError) {
      console.error(
        "Unable to verify Agore API account status:",
        profileError,
      );

      const headers = new Headers(
        response.headers,
      );

      headers.set(
        "content-type",
        "application/json",
      );
      headers.set(
        "cache-control",
        "no-store",
      );

      return new NextResponse(
        JSON.stringify({
          error:
            "Account access could not be verified. Please try again.",
          code: "ACCOUNT_STATUS_UNAVAILABLE",
        }),
        {
          status: 503,
          headers,
        },
      );
    }

    if (
      profile &&
      profile.account_status !== "active"
    ) {
      const headers = new Headers(
        response.headers,
      );

      headers.set(
        "content-type",
        "application/json",
      );
      headers.set(
        "cache-control",
        "no-store",
      );

      return new NextResponse(
        JSON.stringify({
          error:
            "This account cannot currently access Agoré.",
          code: "ACCOUNT_RESTRICTED",
        }),
        {
          status: 403,
          headers,
        },
      );
    }
  }

  const bucket =
    getAgoreRateLimitBucket(
      request,
    );

  if (bucket && userId) {
    const {
      result,
      error,
    } = await checkAgoreRateLimit(
      supabase,
      bucket,
    );

    if (error) {
      console.error(
        "Agore rate limiter failed:",
        error,
      );

      const headers = new Headers(
        response.headers,
      );

      headers.set(
        "content-type",
        "application/json",
      );

      return new NextResponse(
        JSON.stringify({
          error:
            "Rate limiting is temporarily unavailable.",
        }),
        {
          status: 503,
          headers,
        },
      );
    }

    response.headers.set(
      "X-RateLimit-Limit",
      String(result.limit_count),
    );

    response.headers.set(
      "X-RateLimit-Remaining",
      String(result.remaining),
    );

    response.headers.set(
      "X-RateLimit-Reset",
      String(
        result.retry_after_seconds,
      ),
    );

    if (!result.allowed) {
      const headers = new Headers(
        response.headers,
      );

      headers.set(
        "content-type",
        "application/json",
      );

      headers.set(
        "Retry-After",
        String(
          result.retry_after_seconds,
        ),
      );

      return new NextResponse(
        JSON.stringify({
          error:
            "Too many requests. Please try again shortly.",
        }),
        {
          status: 429,
          headers,
        },
      );
    }
  }

  /*
   * Every conversation-scoped API request must pass
   * the same messaging access boundary.
   *
   * /api/conversations/direct
   * /api/conversations/group
   * and /api/conversations (list)
   * intentionally do not have a conversation UUID
   * in their pathname and are handled by their own routes.
   */
  if (userId) {
    const conversationId =
      getConversationIdFromPath(
        request.nextUrl.pathname,
      );

    if (conversationId) {
      const access =
        await getConversationMessagingAccess(
          conversationId,
          userId,
        );

      if (!access.ok) {
        const headers = new Headers(
          response.headers,
        );

        headers.set(
          "content-type",
          "application/json",
        );

        return new NextResponse(
          JSON.stringify({
            error: access.error,
          }),
          {
            status: access.status,
            headers,
          },
        );
      }
    }
  }

  return response;
}
