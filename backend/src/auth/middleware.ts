import type { Context, MiddlewareHandler } from "hono";
import type { Env } from "../env";
import { AppError, type AuthSession, type PreferredLanguage, type UserRow } from "../types";
import { verifySessionJwt } from "./crypto";

export interface AppVariables {
  auth?: AuthSession;
  user?: UserRow;
  requestLang: PreferredLanguage;
}

export type AppContext = Context<{ Bindings: Env; Variables: AppVariables }>;

export function detectRequestLanguage(req: Request): PreferredLanguage {
  const header = req.headers.get("accept-language")?.toLowerCase() ?? "";
  if (header.startsWith("pl") || header.includes(",pl") || header.includes(" pl")) {
    return "pl";
  }
  return "en";
}

function extractBearerToken(req: Request): string | null {
  const authHeader = req.headers.get("authorization");
  if (!authHeader) {
    return null;
  }
  const match = /^Bearer\s+(.+)$/i.exec(authHeader.trim());
  return match?.[1]?.trim() ?? null;
}

export const attachRequestLanguage: MiddlewareHandler<{
  Bindings: Env;
  Variables: AppVariables;
}> = async (c, next) => {
  c.set("requestLang", detectRequestLanguage(c.req.raw));
  await next();
};

export const requireAuth: MiddlewareHandler<{
  Bindings: Env;
  Variables: AppVariables;
}> = async (c, next) => {
  const token = extractBearerToken(c.req.raw);
  if (!token) {
    throw new AppError({
      status: 401,
      code: "UNAUTHORIZED",
      userMessage:
        c.get("requestLang") === "pl"
          ? "Zaloguj się ponownie, aby kontynuować."
          : "Please sign in to continue.",
      internalMessage: "Missing Bearer authorization header.",
    });
  }

  const session = await verifySessionJwt(token, c.env);

  const [userResult, deviceResult] = await c.env.DB.batch([
    c.env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1").bind(session.userId),
    c.env.DB.prepare(
      "SELECT id, revoked_at FROM device_push_tokens WHERE id = ? AND user_id = ? LIMIT 1",
    ).bind(session.deviceId, session.userId),
  ]);

  const user = (userResult?.results?.[0] as UserRow | undefined) ?? null;
  const device = (deviceResult?.results?.[0] as { id: string; revoked_at: number | null } | undefined) ?? null;

  if (!user || !device || device.revoked_at !== null) {
    throw new AppError({
      status: 401,
      code: "UNAUTHORIZED",
      userMessage:
        c.get("requestLang") === "pl"
          ? "Twoja sesja wygasła. Zaloguj się ponownie."
          : "Your session has ended. Please sign in again.",
      internalMessage: "Authenticated user or active device session not found.",
    });
  }

  c.set("auth", session);
  c.set("user", user);
  c.set("requestLang", user.preferred_language);
  await next();
};

export const optionalAuth: MiddlewareHandler<{
  Bindings: Env;
  Variables: AppVariables;
}> = async (c, next) => {
  const token = extractBearerToken(c.req.raw);
  if (token) {
    try {
      const session = await verifySessionJwt(token, c.env);
      const user = await c.env.DB.prepare("SELECT * FROM users WHERE id = ? LIMIT 1")
        .bind(session.userId)
        .first<UserRow>();
      if (user) {
        c.set("auth", session);
        c.set("user", user);
        c.set("requestLang", user.preferred_language);
      }
    } catch {
      // Anonymous fallback allowed on optionalAuth endpoints (e.g., GET /v1/flags).
    }
  }
  await next();
};

export function getAuthenticatedUser(c: AppContext): {
  auth: AuthSession;
  user: UserRow;
} {
  const auth = c.get("auth");
  const user = c.get("user");
  if (!auth || !user) {
    throw new AppError({
      status: 401,
      code: "UNAUTHORIZED",
      userMessage: "Please sign in to continue.",
      internalMessage: "getAuthenticatedUser called without requireAuth middleware.",
    });
  }
  return { auth, user };
}
