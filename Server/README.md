# Budgy API

A Cloudflare Worker (TypeScript) with a D1 database. It signs people in with Apple, keeps each
person's Budgy data so it survives reinstalls and syncs across devices, and talks to Plaid so bank
keys never live on a phone. Everything runs on Cloudflare's free plan.

## Environments

| | Production | Dev |
|---|---|---|
| Worker | `budgy` | `budgy-dev` |
| URL | https://budgy.thebudgyapp.workers.dev | https://budgy-dev.thebudgyapp.workers.dev |
| Plaid | production | sandbox |
| D1 | `budgy-prod` | `budgy-dev` |
| Deploys | Workers Builds, on every push to `main` (`npm run deploy`) | from a Mac: `npm run deploy:dev` |

Both deploy commands apply new D1 migrations first, then deploy the worker. All configuration lives
in `wrangler.toml`; the only values set by hand are the secrets below.

## Setup on a Mac

```sh
cd Server
npm install
npx wrangler login
npm test            # runs inside the Workers runtime with a local D1; Plaid and Apple are mocked
npm run deploy:dev
npm run e2e:dev     # end-to-end check of budgy-dev against Plaid's sandbox
```

## Secrets

Set with `npx wrangler secret put NAME` (add `--env dev` for dev). Never paste them into chat or git.

| Secret | What it is |
|---|---|
| `PLAID_CLIENT_ID`, `PLAID_SECRET` | Plaid keys (production secret for prod, sandbox secret for dev) |
| `TOKEN_KEYS` | AES-256 keys that encrypt Plaid access tokens and Apple refresh tokens in D1, as JSON `{"1": "<base64>"}`. **Production's is backed up in the Mac's login Keychain as "Budgy production TOKEN_KEYS"**; losing it means re-linking every bank. |
| `SESSION_SIGNING_KEY` | Signs Budgy's one-hour access tokens (losing it just signs everyone out) |
| `APPLE_SIWA_PRIVATE_KEY` | The Sign in with Apple key (`AuthKey_VGLUZ6H3NV.p8` in `~/.appstoreconnect/private_keys/`) |
| `DEV_TEST_LOGIN_SECRET` | Dev only: enables `/dev/login` for scripted tests (copy kept in `Server/.dev.vars`) |

## API

All bodies are JSON. Errors look like `{"error": {"code": "…", "message": "…"}}`.

| Route | Auth | Purpose |
|---|---|---|
| `GET /health` | – | Environment and deployed version |
| `POST /auth/apple` | – | Sign in with Apple: `identity_token`, `raw_nonce`, `authorization_code`, optional `full_name`, `time_zone` |
| `POST /auth/refresh` | – | Rotate the refresh token, get a new access token |
| `POST /auth/signout` | – | End this device's session |
| `GET /me`, `DELETE /me` | ✓ | Profile; delete the account (disconnects banks at Plaid, revokes Apple, deletes all data) |
| `GET /sync/changes?since=N` | ✓ | Everything that changed after version N, oldest first, in pages |
| `POST /sync/push` | ✓ | The app's own edits; newest `updated_at` wins per row |
| `POST /sync/plaid` | ✓ | Fetch new bank data now (used on refresh and during a first import) |
| `POST /link/create`, `POST /link/complete` | ✓ | Plaid Hosted Link; pass `item_id` to reconnect a bank |
| `DELETE /items/:id` | ✓ | Disconnect a bank (stops Plaid billing); its accounts stay as manual ones |
| `POST /plaid/webhook` | Plaid signature | Plaid's updates, verified before use |

## How sync works

- Every data row is keyed by `(user_id, id)`, and every query is scoped to the signed-in user.
- Each change gets a per-user `version`. The app asks for changes since the last version it saw and
  pushes its own edits with a client `updated_at`.
- Plaid data (amounts, dates, names, balances) is written only by the server; the app owns
  categories, notes, and everything else. A posted transaction inherits the category of the pending
  one it replaces.
- Webhooks trigger syncs, and a cron every 10 minutes catches anything missed. Each run does a small,
  bounded amount of work because the free plan allows 10 ms of CPU and 50 subrequests per request.

## Restoring the database

D1 Time Travel keeps 7 days of history on the free plan. A restore replaces the whole database for
everyone, and anything saved after the restore point is lost, so use it only for real data damage.
From `Server/`:

1. Note the current bookmark, so the restore itself can be undone:
   ```sh
   npx wrangler d1 time-travel info budgy-prod
   ```
2. Restore to a moment before the damage:
   ```sh
   npx wrangler d1 time-travel restore budgy-prod --timestamp=<unix seconds>
   ```
3. Move every account's change counter past anything a phone has already seen. **Don't skip this:**
   phones ask for "changes since version N", and after a restore the server is behind N, so new
   changes would be silently missed.
   ```sh
   npx wrangler d1 execute budgy-prod --remote --command "UPDATE users SET version = version + 1000000"
   ```
4. On each phone, sign out of Budgy and back in. That reloads everything from the account, so the
   phone matches the restored data.

Banks linked after the restore point are missing from the restored database but still active at
Plaid. Look them up in the Plaid dashboard before linking them again.

For a copy that lasts longer than 7 days, `npx wrangler d1 export budgy-prod --remote --output <file>`
writes everything to a `.sql` file. It contains real financial data: keep it out of this repository.

## Card dates (Plaid Liabilities)

Statement and due dates come from `/liabilities/get`, at most once every 20 hours per bank with a credit card.
Plaid bills this **monthly per bank from the first call**, until the bank is removed, so it's behind the
`CARD_DETAILS` setting in `wrangler.toml`: `on` for dev, `off` for production. Check the price in the Plaid
dashboard before turning it on. Banks connected earlier need one more sign-in (Credit page, "Get dates").
