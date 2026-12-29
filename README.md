# Budgy

A private, Apple-native personal finance app for iPhone, built with SwiftUI, SwiftData, Swift Charts, and Liquid Glass.

## Features
- **Safe to Spend** until your next paycheck, the end of the month, or any date, with a spent-vs-left bar and spending donut
- **Base paycheck budgeting** that treats overtime as extra pay you can send to goals
- **Spending Groups** with automatic grouping, plus a swipe-to-sort tab for anything Budgy isn't sure about
- **Bills & Subscriptions** with automatic detection, price-increase alerts, and renewal reminders
- **Pay Yourself First** tracking for Roth IRA deposits against the yearly limit
- **Goals** with per-paycheck targets and what-if planning
- **Accounts & Investments** with net worth history
- **Advisor** powered by Apple's on-device Foundation Models
- Dark/Light mode, theme colors, alternate app icons, Face ID lock, Siri shortcut

## Project layout
| Folder | Contents |
|---|---|
| `budgy/` | The iOS app (open `budgy.xcodeproj` in Xcode) |
| `Server/` | Cloudflare Worker and D1 database: sign-in, sync, and Plaid; see `Server/README.md` |
| `scripts/` | Run on a phone, ship to TestFlight |

## Testing without a bank
Choose **Try with demo data** during setup, or go to **Settings → Bank Connections → Try with Demo Data**,
for realistic fake accounts and transactions. Demo data stays on the phone.

## Runbook

### Run on your iPhone
```sh
scripts/run-on-phone.sh
```

### Ship the server
Pushing to `main` deploys production automatically (Cloudflare Workers Builds, about 5 minutes),
including new database migrations. Before pushing, in `Server/`: `npm test`, `npm run typecheck`,
then `npm run deploy:dev` and `npm run e2e:dev`.

Then check that https://budgy.thebudgyapp.workers.dev/health shows a new version.

### Ship the app to TestFlight
Pushing app changes to `main` or `streams` runs the tests on GitHub, then uploads the build
(`.github/workflows/testflight.yml`). Progress is under the repository's **Actions** tab. It needs three
repository secrets: `ASC_KEY_ID` and `ASC_ISSUER_ID` (the values in `scripts/testflight.env`) and
`ASC_PRIVATE_KEY` (the whole `.p8` file).

To upload from a Mac instead, or to check signing without uploading:
```sh
scripts/testflight.sh
scripts/testflight.sh --check
```
Deploy the server first if the app needs something new from it, and keep the server working with older
builds until testers have updated. TestFlight builds expire 90 days after upload.

### When something breaks
| Problem | What to do |
|---|---|
| Bad server deploy | In `Server/`: `npx wrangler rollback`. Then fix or revert on `main`, or the next push brings it back. Rollbacks don't undo database migrations. |
| Errors in production | In `Server/`: `npx wrangler tail`, or Cloudflare dashboard → Workers → `budgy` → Logs |
| Lost or damaged data | "Restoring the database" in `Server/README.md` |
| A bank stops updating | In Budgy: Settings → Bank Connections, and reconnect it |

### Secrets
Plaid keys, signing keys, and encryption keys are never stored in this repository. `Server/README.md`
lists each one, where it lives, and what losing it means.
