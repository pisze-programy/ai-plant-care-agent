import { Hono } from "hono";
import type { ContentfulStatusCode } from "hono/utils/http-status";
import type { SaviaAIService } from "./ai/contracts";
import { attachRequestLanguage, type AppVariables } from "./auth/middleware";
import { runDeletionSweep } from "./cron/deletion-sweep";
import { runProactiveSweep } from "./cron/proactive-sweep";
import type { Env } from "./env";
import { createAccountRoutes, createAuthRoutes } from "./routes/auth";
import { createBillingRoutes } from "./routes/billing";
import { createChatAndCareRoutes } from "./routes/chat";
import { createPhotosRoutes } from "./routes/photos";
import { createPreferencesRoutes } from "./routes/preferences";
import { createSyncRoutes } from "./routes/sync";
import { AppError, consumerMessage } from "./types";

export function createApp(
  aiService: SaviaAIService,
): Hono<{ Bindings: Env; Variables: AppVariables }> {
  const app = new Hono<{ Bindings: Env; Variables: AppVariables }>();

  app.use("*", attachRequestLanguage);

  // Health check (zero sensitive metadata)
  app.get("/health", (c) => c.json({ ok: true }));

  // Mount all canonical /v1 routes
  app.route("/v1/auth", createAuthRoutes());
  app.route("/v1/account", createAccountRoutes());
  app.route("/v1/billing", createBillingRoutes());
  app.route("/v1/photos", createPhotosRoutes(aiService));
  app.route("/v1/sync", createSyncRoutes());
  app.route("/v1", createPreferencesRoutes());
  app.route("/v1", createChatAndCareRoutes(aiService));

  // Not found handler (calm zero-jargon consumer copy)
  app.notFound((c) => {
    const lang = c.get("requestLang") ?? "en";
    return c.json(
      {
        error: {
          code: "NOT_FOUND",
          message: consumerMessage(lang, {
            en: "We couldn't find what you were looking for.",
            pl: "Nie udało się znaleźć tej strony.",
          }),
        },
      },
      404,
    );
  });

  // Global error handler — never leak raw stack traces, SQL, or developer jargon
  app.onError((err, c) => {
    const lang = c.get("requestLang") ?? "en";

    if (err instanceof AppError) {
      if (err.retryAfterSeconds !== undefined) {
        c.header("Retry-After", String(err.retryAfterSeconds));
      }
      return c.json(
        {
          error: {
            code: err.code,
            message: err.userMessage,
          },
        },
        err.status as ContentfulStatusCode,
      );
    }

    return c.json(
      {
        error: {
          code: "INTERNAL_ERROR",
          message: consumerMessage(lang, {
            en: "Something went wrong on our side. Please try again in a moment.",
            pl: "Coś poszło nie tak po naszej stronie. Spróbuj ponownie za chwilę.",
          }),
        },
      },
      500,
    );
  });

  return app;
}

export function createWorker(aiService: SaviaAIService): ExportedHandler<Env> {
  const app = createApp(aiService);

  return {
    fetch(request: Request, env: Env, ctx: ExecutionContext): Response | Promise<Response> {
      return app.fetch(request, env, ctx);
    },

    async scheduled(
      controller: ScheduledController,
      env: Env,
      ctx: ExecutionContext,
    ): Promise<void> {
      const nowMs = controller.scheduledTime || Date.now();
      if (controller.cron === "0 * * * *") {
        ctx.waitUntil(runDeletionSweep(env, { nowMs }));
      } else {
        ctx.waitUntil(runProactiveSweep(env, aiService, { nowMs }));
      }
    },
  };
}
