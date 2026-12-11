/// <reference types="@cloudflare/vitest-pool-workers/types" />

import type { D1Migration } from "cloudflare:test";
import type { Env as SaviaEnv } from "../src/env";

declare global {
  namespace Cloudflare {
    interface Env extends SaviaEnv {
      TEST_MIGRATIONS: D1Migration[];
    }
  }
}
