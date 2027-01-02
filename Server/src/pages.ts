import type { Env } from "./env";

// Budgy's public web pages: the privacy policy and support page that the App Store, TestFlight and
// Plaid link to. Plain HTML with inline styles, no scripts, no cookies, no third-party requests.

export const SUPPORT_EMAIL = "thebudgyapp@gmail.com";
const UPDATED = "December 5, 2026";

const pageHeaders = {
  "content-type": "text/html; charset=utf-8",
  "cache-control": "public, max-age=3600",
  "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  "x-content-type-options": "nosniff",
  "referrer-policy": "no-referrer",
};

const mail = `<a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a>`;

function page(title: string, body: string): Response {
  const html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>${title}</title>
<style>
  :root { --ink: #13201C; --muted: #4C5B56; --canvas: #F3F6F4; --panel: #FFFFFF; --line: #DCE4E0; --accent: #2F6F8F; }
  @media (prefers-color-scheme: dark) {
    :root { --ink: #E6EEEA; --muted: #A3B2AC; --canvas: #0E1513; --panel: #161F1C; --line: #26322E; --accent: #7FB7D3; }
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--canvas); color: var(--ink); font: 17px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; -webkit-text-size-adjust: 100%; }
  main { max-width: 680px; margin: 0 auto; padding: 48px 22px 64px; }
  h1, h2 { font-family: "New York", ui-serif, Georgia, serif; font-weight: 600; letter-spacing: -0.01em; line-height: 1.2; }
  h1 { font-size: 34px; margin: 0 0 6px; }
  h2 { font-size: 22px; margin: 36px 0 8px; }
  p, li { color: var(--ink); }
  .meta { color: var(--muted); margin: 0 0 28px; font-size: 15px; }
  .lead { background: var(--panel); border: 1px solid var(--line); border-radius: 16px; padding: 16px 18px; }
  ul { padding-left: 22px; }
  li { margin: 6px 0; }
  a { color: var(--accent); }
  nav { display: flex; gap: 18px; margin-bottom: 28px; font-size: 15px; }
  nav a { text-decoration: none; }
  footer { margin-top: 48px; color: var(--muted); font-size: 14px; }
</style>
</head>
<body>
<main>
<nav><a href="/support">Support</a><a href="/privacy">Privacy</a></nav>
${body}
<footer>Budgy · ${mail}</footer>
</main>
</body>
</html>`;
  return new Response(html, { headers: pageHeaders });
}

export function privacyPage(_env: Env): Response {
  return page(
    "Budgy Privacy Policy",
    `<h1>Privacy Policy</h1>
<p class="meta">Last updated ${UPDATED}</p>

<p class="lead">Budgy uses your information only to run Budgy for you. There are no ads and no tracking, and Budgy never sells your data or shares it for marketing.</p>

<h2>What Budgy collects</h2>
<ul>
  <li><strong>Your account.</strong> When you sign in with Apple, Budgy receives an identifier for your Apple ID and, if you choose to share them, your name and email address. Apple may give Budgy a private relay address instead of your real email. Budgy also saves your time zone so paydays and daily totals land on the right day.</li>
  <li><strong>Bank data, if you connect a bank.</strong> Through Plaid, Budgy receives your account names, the last few digits of account numbers, account types, balances, and transactions (date, amount, merchant and description). If you connect a credit card, it can also receive the card's statement balance, statement date and payment due date. If you connect investments, it also receives your holdings. Budgy never sees your bank username or password: you enter those with Plaid or with your bank.</li>
  <li><strong>What you enter.</strong> Budgets, categories, goals, bills, your pay schedule, manual accounts, and the rules Budgy learns when you sort transactions.</li>
</ul>

<h2>How Budgy uses it</h2>
<ul>
  <li>To show your balances, transactions, budgets and goals, keep them in sync across your devices, and bring them back if you reinstall Budgy or get a new iPhone.</li>
  <li>To fetch new transactions in the background when your bank reports them.</li>
  <li>Budgy's Advisor uses Apple Intelligence, on your iPhone. Budgy doesn't send your financial data to any other AI service.</li>
</ul>

<h2>What Budgy doesn't do</h2>
<ul>
  <li>No advertising, and no third-party analytics or tracking tools.</li>
  <li>No tracking you across other apps or websites.</li>
  <li>No selling or renting your data, and no sharing it for anyone's marketing.</li>
</ul>

<h2>Where it's kept, and who helps run Budgy</h2>
<p>Your iPhone keeps a copy of your data. Budgy's server keeps the synced copy in a database hosted by Cloudflare. Everything travels over encrypted connections, and the keys Budgy uses to reach your bank through Plaid are encrypted again before they're saved.</p>
<p>Three companies help run Budgy. Each one handles your data only to provide its service to Budgy:</p>
<ul>
  <li><strong>Apple</strong> for Sign in with Apple and Apple Intelligence.</li>
  <li><strong>Plaid</strong> to connect your bank. Plaid's handling of your data is described in the <a href="https://plaid.com/legal/#end-user-privacy-policy">Plaid End User Privacy Policy</a>.</li>
  <li><strong>Cloudflare</strong> to host Budgy's server and database.</li>
</ul>
<p>Budgy's server logs record technical details about each request, such as the time, which feature was used, and whether it worked. They never include your transactions or balances, and they're deleted within 7 days.</p>
<p>Budgy may disclose information if the law requires it.</p>

<h2>Keeping and deleting your data</h2>
<ul>
  <li>Budgy keeps your data for as long as you have a Budgy account.</li>
  <li><strong>Disconnect a bank</strong> in Settings → Bank Connections. Budgy stops receiving data from it right away. The accounts and history already in Budgy stay until you delete them or your account.</li>
  <li><strong>Delete your account</strong> in Settings → Account → Delete Account. Budgy disconnects your banks at Plaid, stops using your Apple ID, and deletes your data from its server immediately. Encrypted database backups are overwritten within 30 days.</li>
  <li>Deleting the app removes the copy on your iPhone.</li>
  <li>You can also email ${mail} and ask Budgy to delete your data.</li>
</ul>

<h2>Your rights</h2>
<p>You can see, correct and delete your data in Budgy at any time. Depending on where you live, you may have rights to access, correct, delete or get a copy of your personal information. Email ${mail} and you'll get an answer within 30 days.</p>

<h2>Children</h2>
<p>Budgy isn't meant for children under 13 and doesn't knowingly collect information from them.</p>

<h2>Changes</h2>
<p>If this policy changes, the date at the top changes too. Budgy will tell you in the app before an important change takes effect.</p>

<h2>Contact</h2>
<p>Questions about privacy: ${mail}</p>`,
  );
}

export function supportPage(_env: Env): Response {
  return page(
    "Budgy Support",
    `<h1>Budgy Support</h1>
<p class="meta">Budgy is a budgeting app for iPhone that shows what's safe to spend.</p>

<p class="lead">Email ${mail}. Say which iPhone you have and what happened, and include a screenshot if you can. Please never send passwords or full account numbers.</p>

<h2>Connecting a bank</h2>
<p>Open Settings (the gear), tap <strong>Bank Connections</strong>, then <strong>Connect a Bank or Card</strong>. Budgy connects through Plaid: your bank login goes to your bank, never to Budgy.</p>

<h2>A bank says it needs attention</h2>
<p>Banks sometimes ask you to sign in again. In Settings → Bank Connections, tap <strong>Reconnect</strong> next to the bank and follow the steps.</p>

<h2>New transactions aren't showing</h2>
<p>Budgy checks for new transactions automatically, but banks can take up to a day to send them. In Settings → Bank Connections you can tap <strong>Refresh Now</strong>.</p>

<h2>New iPhone or reinstalling</h2>
<p>Sign in with the same Apple ID and your budget, goals and bank data come back.</p>

<h2>Deleting your account</h2>
<p>Settings → Account → <strong>Delete Account</strong> disconnects your banks and deletes everything Budgy saved for you. The <a href="/privacy">privacy policy</a> has the details.</p>`,
  );
}
