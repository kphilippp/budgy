import type { Env, User } from "./env";
import { plaidTokenContext, seal } from "./lib/crypto";
import { versionedBatch } from "./lib/db";
import { ApiError, json } from "./lib/http";
import { PlaidError, plaid } from "./plaid/client";

// One-time move of the old single-user relay's bank connections (KV entries "item:<id>" with no
// owner) into D1 under their owner's account, so nothing has to be re-linked (and billed again).
// Only the user named by LEGACY_OWNER_USER_ID may run it, and only once. The KV entries stay
// until they're deleted by hand after everything checks out.

interface LegacyItem {
  access_token: string;
  institution_name?: string;
  is_investments?: boolean;
}

/** POST /migrate/claim-legacy */
export async function claimLegacyItems(env: Env, user: User): Promise<Response> {
  if (!env.LEGACY_ITEMS) throw new ApiError(404, "not_found", "Nothing to claim here.");
  if (!env.LEGACY_OWNER_USER_ID || env.LEGACY_OWNER_USER_ID !== user.id) {
    throw new ApiError(403, "not_owner", "These bank connections belong to a different account.");
  }
  const claimed = await env.DB.prepare("SELECT value FROM meta WHERE key = 'legacy_claim'").first<string>("value");
  if (claimed) throw new ApiError(409, "already_claimed", "Your earlier bank connections were already moved to your account.");

  const legacy: { id: string; item: LegacyItem }[] = [];
  let cursor: string | undefined;
  do {
    const page = await env.LEGACY_ITEMS.list({ prefix: "item:", cursor });
    for (const key of page.keys) {
      const item = await env.LEGACY_ITEMS.get<LegacyItem>(key.name, "json");
      if (item?.access_token) legacy.push({ id: key.name.slice("item:".length), item });
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);

  const now = Date.now();
  const batch = versionedBatch(env.DB, user.id);
  for (const { id, item } of legacy) {
    batch.add(
      `INSERT INTO plaid_items (user_id, id, institution_name, is_investments, access_token, needs_sync, is_legacy, created_at, updated_at, version)
       VALUES (?1, ?2, ?3, ?4, ?5, 1, 1, ?6, ?6, {version})
       ON CONFLICT (user_id, id) DO NOTHING`,
      id,
      item.institution_name ?? "Bank",
      item.is_investments ? 1 : 0,
      await seal(env, item.access_token, plaidTokenContext(user.id, id)),
      now,
    );
  }
  await batch.run();
  await env.DB.prepare("INSERT INTO meta (key, value, updated_at) VALUES ('legacy_claim', ?1, ?2)")
    .bind(JSON.stringify({ user_id: user.id, items: legacy.map((l) => l.id), at: now }), now)
    .run();

  // These items were linked without a webhook; point Plaid's updates at the new server.
  for (const { item } of legacy) {
    try {
      await plaid(env, "/item/webhook/update", { access_token: item.access_token, webhook: `${env.PUBLIC_URL}/plaid/webhook` });
    } catch (error) {
      console.warn(JSON.stringify({ event: "legacy_webhook_update_failed", code: (error as { code?: string })?.code }));
    }
  }

  console.log(JSON.stringify({ event: "legacy_claimed", items: legacy.length }));
  return json({
    items: legacy.map(({ id, item }) => ({ id, institution_name: item.institution_name ?? "Bank", is_investments: !!item.is_investments })),
  });
}

/**
 * One-time cleanup, run by the cron while LEGACY_CLEANUP is "remove": removes the old relay's bank
 * connections at Plaid (unused, but they'd still be billed on a paid plan), then deletes their KV
 * entries. A connection the app now uses (one claimed into D1) is never touched. Once the KV
 * namespace is empty this does nothing.
 */
export async function removeLegacyItems(env: Env): Promise<{ removed: number; failed: number; kept: number } | null> {
  if (env.LEGACY_CLEANUP !== "remove" || !env.LEGACY_ITEMS) return null;
  const { keys } = await env.LEGACY_ITEMS.list({ prefix: "item:", limit: 10 });
  if (keys.length === 0) return null;
  const result = { removed: 0, failed: 0, kept: 0 };
  for (const key of keys) {
    const id = key.name.slice("item:".length);
    const inUse = await env.DB.prepare("SELECT 1 AS used FROM plaid_items WHERE id = ?1 AND access_token IS NOT NULL").bind(id).first<number>("used");
    if (inUse) {
      result.kept += 1;
      continue;
    }
    const item = await env.LEGACY_ITEMS.get<LegacyItem>(key.name, "json");
    try {
      if (item?.access_token) await plaid(env, "/item/remove", { access_token: item.access_token });
    } catch (error) {
      const alreadyGone = error instanceof PlaidError && (error.code === "ITEM_NOT_FOUND" || error.code === "INVALID_ACCESS_TOKEN");
      if (!alreadyGone) {
        result.failed += 1;
        console.warn(JSON.stringify({ event: "legacy_remove_failed", code: (error as PlaidError)?.code }));
        continue;
      }
    }
    await env.LEGACY_ITEMS.delete(key.name);
    result.removed += 1;
  }
  console.log(JSON.stringify({ event: "legacy_cleanup", ...result }));
  return result;
}
