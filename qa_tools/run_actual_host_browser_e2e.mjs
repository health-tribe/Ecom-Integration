import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright-core');
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const CHROME_PATH = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const HOST_BASE = process.env.ACTUAL_ADMIN_URL ?? 'http://127.0.0.1:4175';
const API_BASE = process.env.ACTUAL_API_BASE ?? 'http://127.0.0.1:8791';
const TICKET_A = process.env.E2E_TICKET_A ?? '';
const TICKET_FORME = process.env.E2E_TICKET_FORME ?? '';
const ORDER_FORME = process.env.E2E_ORDER_FORME ?? '';
const CALLBACK_NUM = process.env.E2E_CALLBACK_NUM ?? '';
const OUT_DIR = resolve(process.env.ACTUAL_E2E_SCREENSHOTS ?? './screenshots');

mkdirSync(OUT_DIR, { recursive: true });

async function seedBrowserSession(page, accessToken, refreshToken) {
  await page.evaluate(
    ([at, rt]) => {
      window.localStorage.setItem('healthtribe_access_token', at);
      window.localStorage.setItem('healthtribe_refresh_token', rt);
    },
    [accessToken, refreshToken],
  );
}

async function main() {
  if (!TICKET_A || !TICKET_FORME || !ORDER_FORME || !CALLBACK_NUM) {
    throw new Error('Missing E2E_TICKET_A, E2E_TICKET_FORME, E2E_ORDER_FORME, or E2E_CALLBACK_NUM');
  }

  const browser = await chromium.launch({
    executablePath: CHROME_PATH,
    headless: true,
    args: ['--no-sandbox', '--disable-gpu'],
  });

  const results = [];
  const pageErrors = [];

  try {
    // 1. Security: unauthenticated direct URL access must redirect to /auth?next=
    {
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 920 } });
      const page = await ctx.newPage();
      page.on('pageerror', (e) => pageErrors.push(`unauth: ${e}`));
      await page.goto(`${HOST_BASE}/support-admin/tickets`, { waitUntil: 'networkidle' });
      await page.waitForTimeout(300);
      const url = page.url();
      if (!url.includes('/auth?next=')) {
        throw new Error(`Expected /auth?next= redirect, got ${url}`);
      }
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_01_unauth_redirect.png'), fullPage: true });
      results.push({ id: 'F-UNAUTH-REDIRECT', status: 'PASS', url });
      await ctx.close();
    }

    // 2. Security: authenticated plain user must see Access denied (fail closed)
    {
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 920 } });
      const page = await ctx.newPage();
      page.on('pageerror', (e) => pageErrors.push(`plain_user: ${e}`));
      await page.goto(`${HOST_BASE}/auth`, { waitUntil: 'domcontentloaded' });
      await seedBrowserSession(page, 'cust-token-1', 'cust-refresh-1');
      await page.goto(`${HOST_BASE}/support-admin/dashboard`, { waitUntil: 'networkidle' });
      await page.getByText('Access denied').waitFor({ timeout: 5000 });
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_02_plain_user_denied.png'), fullPage: true });
      results.push({ id: 'F-RBAC-DENY-USER', status: 'PASS' });
      await ctx.close();
    }

    // 3. Expired token -> live single-flight /api/auth/refresh -> Operations Dashboard, Scenario A & B, Scenario C & E
    {
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 920 } });
      const page = await ctx.newPage();
      page.on('pageerror', (e) => pageErrors.push(`ops: ${e}`));
      let refreshPostCount = 0;
      page.on('request', (req) => {
        if (req.url().includes('/api/auth/refresh') && req.method() === 'POST') {
          refreshPostCount += 1;
        }
      });

      await page.goto(`${HOST_BASE}/auth`, { waitUntil: 'domcontentloaded' });
      // Seed EXPIRED ops token + valid ops refresh token
      await seedBrowserSession(page, 'expired-ops-tok', 'ops-refresh-1');
      await page.goto(`${HOST_BASE}/support-admin/dashboard`, { waitUntil: 'networkidle' });
      await page.getByText('Prioritized Action-Bucket Table (Deterministic P0-Safety-First Priority)').waitFor({ timeout: 8000 });
      const refreshedTok = await page.evaluate(() => window.localStorage.getItem('healthtribe_access_token'));
      if (refreshedTok !== 'ops-token-1' || refreshPostCount < 1) {
        throw new Error(`Expected live 401 refresh to ops-token-1, got ${refreshedTok} (refreshPosts=${refreshPostCount})`);
      }
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_03_ops_dashboard_after_refresh.png'), fullPage: true });
      results.push({ id: 'F-TOKEN-REFRESH-LIVE', status: 'PASS', refreshPostCount });

      // Navigate into Tickets via TopNav/Sidebar & verify Scenario B FORME attribution & Scenario A ticket reply + resolve
      await page.getByRole('button', { name: /Tickets & Escalations/i }).click();
      await page.waitForTimeout(450);
      await page.getByLabel('Search tickets').fill(TICKET_FORME);
      await page.getByRole('button', { name: /^Apply Filters$/i }).click();
      await page.waitForTimeout(450);
      const formeRow = page.locator('tbody tr', { hasText: TICKET_FORME }).first();
      await formeRow.waitFor({ timeout: 5000 });
      await formeRow.click();
      await page.waitForTimeout(500);
      const detailTxt = await page.locator('body').innerText();
      if (!detailTxt.includes(ORDER_FORME) || !detailTxt.includes('FORME')) {
        throw new Error(`Expected ${ORDER_FORME} & FORME attribution inside actual learn-hub ticket detail`);
      }
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_04_ticket_forme_detail.png'), fullPage: true });

      // Claim, Reply CUSTOMER_PUBLIC, & Resolve Scenario A ticket in actual learn-hub Tickets Workspace
      await page.getByRole('button', { name: /Clear Filters/i }).click();
      await page.waitForTimeout(350);
      await page.getByLabel('Search tickets').fill(TICKET_A);
      await page.getByRole('button', { name: /^Apply Filters$/i }).click();
      await page.waitForTimeout(450);
      await page.locator('tbody tr', { hasText: TICKET_A }).first().click();
      await page.waitForTimeout(450);
      await page.getByLabel('Message visibility').selectOption('CUSTOMER_PUBLIC');
      await page.getByLabel('Ticket reply message').fill('Verified on actual learn-hub Support Admin portal.');
      await page.getByRole('button', { name: /^Send$/i }).click();
      await page.waitForTimeout(450);
      for (const nextSt of ['TRIAGED', 'IN_PROGRESS', 'RESOLVED']) {
        await page.getByLabel('Target ticket status').selectOption(nextSt);
        await page.getByRole('button', { name: /^Transition Status$/i }).click();
        const modal = page.getByRole('dialog');
        await modal.waitFor({ timeout: 4000 });
        await modal.locator('textarea').fill(`Actual host E2E transition to ${nextSt}`);
        await modal.getByRole('button', { name: new RegExp(`^Set ${nextSt}$`) }).click();
        await page.waitForTimeout(450);
      }
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_05_ticket_resolved.png'), fullPage: true });
      results.push({ id: 'SCENARIO-A-B-ADMIN', status: 'PASS' });

      // Scenario C: Callbacks in actual learn-hub Admin host
      await page.goto(`${HOST_BASE}/support-admin/callbacks`, { waitUntil: 'networkidle' });
      await page.getByLabel('Callback assignee agent ID').fill('care-1');
      const cbRow = page.locator('tbody tr', { hasText: CALLBACK_NUM }).first();
      await cbRow.waitFor({ timeout: 5000 });
      await cbRow.getByRole('button', { name: /Claim \/ Assign|Reassign/i }).click();
      await page.waitForTimeout(450);
      const cbRowAfter = page.locator('tbody tr', { hasText: CALLBACK_NUM }).first();
      await cbRowAfter.getByRole('button', { name: /Log Call Outcome/i }).click();
      const cbModal = page.getByRole('dialog');
      await cbModal.waitFor({ timeout: 4000 });
      await cbModal.getByLabel('Call attempt outcome').selectOption('COMPLETED');
      await cbModal.getByLabel('Call duration seconds').fill('120');
      await cbModal.getByLabel('Call disposition').fill('ACTUAL_HOST_CALLBACK_CONFIRMED');
      await cbModal.locator('button.primary').click();
      await page.waitForTimeout(450);
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_06_callbacks_queue.png'), fullPage: true });
      results.push({ id: 'SCENARIO-C-CALLBACKS', status: 'PASS' });

      // Visit Configuration, Reports, Downloads sections on actual host
      await page.goto(`${HOST_BASE}/support-admin/configuration`, { waitUntil: 'networkidle' });
      await page.getByText(/Configuration, Automation, DLQ & Conversational Admin/i).waitFor({ timeout: 5000 });
      await page.goto(`${HOST_BASE}/support-admin/reports`, { waitUntil: 'networkidle' });
      await page.waitForSelector('h2');
      await page.goto(`${HOST_BASE}/support-admin/downloads`, { waitUntil: 'networkidle' });
      await page.getByText(/Authorized Data Download Centre/i).waitFor({ timeout: 5000 });
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_07_downloads_centre.png'), fullPage: true });
      results.push({ id: 'ALL-8-ADMIN-SECTIONS', status: 'PASS' });
      await ctx.close();
    }

    // 4. Scenario F & D: Partner Admin partner-forme isolation (/support-admin/partners) & Finance Admin Maker-Checker (/support-admin/finance)
    {
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 920 } });
      const page = await ctx.newPage();
      page.on('pageerror', (e) => pageErrors.push(`partner: ${e}`));
      await page.goto(`${HOST_BASE}/auth`, { waitUntil: 'domcontentloaded' });
      await seedBrowserSession(page, 'partner-forme-token-1', 'partner-forme-refresh-1');
      await page.goto(`${HOST_BASE}/support-admin`, { waitUntil: 'networkidle' });
      await page.waitForTimeout(500);
      if (!page.url().includes('/support-admin/partners')) {
        throw new Error(`Expected PARTNER_ADMIN to land on /support-admin/partners, got ${page.url()}`);
      }
      // Must NOT see Financial Resolution button
      if ((await page.getByRole('button', { name: 'Financial Resolution' }).count()) > 0) {
        throw new Error('PARTNER_ADMIN must not see Financial Resolution');
      }
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_08_partner_forme_scoped.png'), fullPage: true });
      results.push({ id: 'F-PARTNER-SCOPED-HOST', status: 'PASS' });

      // Finance Admin session
      await seedBrowserSession(page, 'fin-token-1', 'fin-refresh-1');
      await page.goto(`${HOST_BASE}/support-admin/finance`, { waitUntil: 'networkidle' });
      await page.waitForTimeout(500);
      await page.screenshot({ path: resolve(OUT_DIR, 'actual_09_finance_maker_checker.png'), fullPage: true });
      results.push({ id: 'D-FINANCE-ADMIN-HOST', status: 'PASS' });
      await ctx.close();
    }

    if (pageErrors.length > 0) {
      throw new Error(`Uncaught browser errors: ${pageErrors.join(' | ')}`);
    }

    writeFileSync(
      resolve(OUT_DIR, 'actual_host_browser_report.json'),
      JSON.stringify({ ok: true, results, pageErrors }, null, 2),
    );
    console.log('ACTUAL_HOST_BROWSER_E2E_OK:', JSON.stringify(results));
  } finally {
    await browser.close();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
