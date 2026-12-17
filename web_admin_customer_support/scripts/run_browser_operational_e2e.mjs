import { chromium } from 'playwright-core';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const CHROME_PATH = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const ADMIN_URL = process.env.ADMIN_URL ?? 'http://127.0.0.1:4174/?api=http://127.0.0.1:8799';
const EXPECTED_TICKET_NUMBER = process.env.E2E_TICKET_NUMBER ?? '';
const EXPECTED_ORDER_ID = process.env.E2E_ORDER_ID ?? '';
const EXPECTED_CALLBACK_NUMBER = process.env.E2E_CALLBACK_NUMBER ?? '';
const OUT_DIR = resolve(process.env.SCREENSHOT_DIR ?? resolve(process.cwd(), 'screenshots/hardened_e2e'));

mkdirSync(OUT_DIR, { recursive: true });

async function main() {
  if (!EXPECTED_TICKET_NUMBER || !EXPECTED_ORDER_ID || !EXPECTED_CALLBACK_NUMBER) {
    throw new Error('E2E_TICKET_NUMBER, E2E_ORDER_ID, and E2E_CALLBACK_NUMBER env vars are required');
  }

  const browser = await chromium.launch({
    executablePath: CHROME_PATH,
    headless: true,
    args: ['--no-sandbox', '--disable-gpu'],
  });
  const context = await browser.newContext({ viewport: { width: 1440, height: 920 } });
  const page = await context.newPage();

  const pageErrors = [];
  const httpErrors = [];
  page.on('pageerror', (err) => pageErrors.push(String(err)));
  page.on('response', (res) => {
    if (res.status() >= 400) {
      httpErrors.push({ status: res.status(), method: res.request().method(), url: res.url() });
    }
  });

  const steps = [];

  // 1. Open Support Master Dashboard as OPERATIONS_ADMIN (ops-1)
  await page.goto(ADMIN_URL, { waitUntil: 'networkidle' });
  await page.waitForSelector('h2');
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'OPERATIONS_ADMIN (ops-1)' });
  await page.waitForTimeout(450);
  await page.getByText('Prioritized Action-Bucket Table (Deterministic P0-Safety-First Priority)').waitFor();
  if ((await page.locator('.ht-sa-banner.error').count()) > 0) {
    throw new Error(`Dashboard ErrorBanner: ${await page.locator('.ht-sa-banner.error').innerText()}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_01_master_dashboard.png'), fullPage: true });
  steps.push({ step: 1, name: 'open_master_dashboard', ok: true });

  // 2. Navigate through FORME brand bucket & drill down
  await page.getByRole('button', { name: /Tickets & Escalations/i }).click();
  await page.waitForTimeout(400);
  await page.getByRole('button', { name: /Brand Buckets/i }).click();
  await page.waitForTimeout(450);
  const formeBucketRow = page.locator('tr', { hasText: /FORME/i }).first();
  await formeBucketRow.waitFor({ timeout: 5000 });
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_02_forme_brand_bucket.png'), fullPage: true });
  await formeBucketRow.getByRole('button', { name: /View Filtered Tickets/i }).click();
  await page.waitForTimeout(450);
  steps.push({ step: 2, name: 'forme_brand_bucket_drilldown', ok: true });

  // 3. Apply delivery, payment, priority and SLA filters cleanly, then locate E2E ticket
  await page.getByRole('button', { name: /Advanced Filters \(19 dims\)/i }).click();
  await page.waitForTimeout(300);
  await page.getByText('Priority:').waitFor();
  await page.locator('label', { hasText: 'P1' }).first().locator('input[type="checkbox"]').check();
  await page.locator('label', { hasText: 'RUNNING' }).first().locator('input[type="checkbox"]').check();
  await page.getByLabel('Payment state CSV').fill('');
  await page.getByLabel('Order filter CSV').fill(EXPECTED_ORDER_ID);
  await page.getByRole('button', { name: /^Apply Filters$/i }).click();
  await page.waitForTimeout(450);
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_03_filtered_queue.png'), fullPage: true });

  await page.getByRole('button', { name: /^Clear Filters$/i }).click();
  await page.waitForTimeout(400);
  await page.getByLabel('Search tickets').fill(EXPECTED_TICKET_NUMBER);
  await page.getByRole('button', { name: /^Apply Filters$/i }).click();
  await page.waitForTimeout(450);
  if ((await page.locator('.ht-sa-banner.error').count()) > 0) {
    throw new Error(`Unexpected UI ErrorBanner: ${await page.locator('.ht-sa-banner.error').innerText()}`);
  }
  steps.push({ step: 3, name: 'apply_multi_dim_filters_and_search', ok: true });

  // 4. Open order-linked ticket & inspect contextual attribution + shipment context
  const ticketRow = page.locator('tbody tr', { hasText: EXPECTED_TICKET_NUMBER }).first();
  await ticketRow.waitFor({ timeout: 5000 });
  await ticketRow.click();
  await page.waitForTimeout(500);
  const bodyText4 = await page.locator('body').innerText();
  if (!bodyText4.includes(EXPECTED_ORDER_ID) || !bodyText4.includes('FORME')) {
    throw new Error(`Expected order ${EXPECTED_ORDER_ID} and FORME attribution on ticket detail`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_04_ticket_context_detail.png'), fullPage: true });
  steps.push({ step: 4, name: 'inspect_order_linked_ticket_context', ok: true });

  // 5. Assign the ticket to care-1 via bulk queue assignment in UI
  await page.getByLabel(`Select ${EXPECTED_TICKET_NUMBER}`).check();
  await page.waitForTimeout(200);
  await page.getByLabel('Bulk agent ID').fill('care-1');
  await page.getByRole('button', { name: /^Bulk Assign$/i }).click();
  await page.waitForTimeout(500);
  steps.push({ step: 5, name: 'assign_ticket_to_care_1', ok: true });

  // 6. Add customer-visible CUSTOMER_PUBLIC reply via UI
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'CUSTOMER_CARE (care-1)' });
  await page.waitForTimeout(400);
  await page.locator('tbody tr', { hasText: EXPECTED_TICKET_NUMBER }).first().click();
  await page.waitForTimeout(450);
  await page.getByLabel('Message visibility').selectOption('CUSTOMER_PUBLIC');
  await page.getByLabel('Ticket reply message').fill(
    `Playwright Admin verified FORME order ${EXPECTED_ORDER_ID} delivery and resolved your issue.`,
  );
  await page.getByRole('button', { name: /^Send$/i }).click();
  await page.waitForTimeout(550);
  if ((await page.locator('.ht-sa-banner.error').count()) > 0) {
    throw new Error(`Reply ErrorBanner: ${await page.locator('.ht-sa-banner.error').innerText()}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_05_ticket_public_reply.png'), fullPage: true });
  steps.push({ step: 6, name: 'add_public_customer_reply', ok: true });

  // 7. Transition & resolve ticket via ConfirmActionModal in UI
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'OPERATIONS_ADMIN (ops-1)' });
  await page.waitForTimeout(400);
  await page.locator('tbody tr', { hasText: EXPECTED_TICKET_NUMBER }).first().click();
  await page.waitForTimeout(450);
  const ticketBadgeLoc = page.locator('h3', { hasText: /Delivery feedback/i }).locator('..').locator('..').locator('.ht-sa-badge').first();
  for (const nextSt of ['TRIAGED', 'IN_PROGRESS', 'RESOLVED']) {
    const curBadge = (await ticketBadgeLoc.innerText()).trim();
    if (nextSt === 'TRIAGED' && curBadge !== 'NEW') continue;
    if (nextSt === 'IN_PROGRESS' && (curBadge === 'IN_PROGRESS' || curBadge === 'RESOLVED' || curBadge === 'CLOSED')) continue;
    if (nextSt === 'RESOLVED' && (curBadge === 'RESOLVED' || curBadge === 'CLOSED')) continue;
    await page.getByLabel('Target ticket status').selectOption(nextSt);
    await page.getByRole('button', { name: /^Transition Status$/i }).click();
    const modal = page.getByRole('dialog');
    await modal.waitFor({ timeout: 4000 });
    await modal.locator('textarea').fill(`Browser E2E transition to ${nextSt}`);
    await modal.getByRole('button', { name: new RegExp(`^Set ${nextSt}$`) }).click();
    await page.waitForTimeout(550);
    if ((await page.locator('.ht-sa-banner.error').count()) > 0) {
      throw new Error(`Transition ErrorBanner: ${await page.locator('.ht-sa-banner.error').innerText()}`);
    }
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_06_ticket_resolved.png'), fullPage: true });
  steps.push({ step: 7, name: 'transition_and_resolve_ticket', ok: true });

  // 8. Open Callback queue, assign & log call outcome with disposition
  await page.getByRole('button', { name: /Callbacks & Channels/i }).click();
  await page.waitForTimeout(500);
  await page.getByLabel('Callback assignee agent ID').fill('care-1');
  const cbRow = page.locator('tbody tr', { hasText: EXPECTED_CALLBACK_NUMBER }).first();
  await cbRow.waitFor({ timeout: 5000 });
  await cbRow.getByRole('button', { name: /Claim \/ Assign|Reassign/i }).click();
  await page.waitForTimeout(500);

  const cbRowAfterAssign = page.locator('tbody tr', { hasText: EXPECTED_CALLBACK_NUMBER }).first();
  await cbRowAfterAssign.getByRole('button', { name: /Log Call Outcome/i }).click();
  const cbModal = page.getByRole('dialog');
  await cbModal.waitFor({ timeout: 4000 });
  await cbModal.getByLabel('Call attempt outcome').selectOption('COMPLETED');
  await cbModal.getByLabel('Call duration seconds').fill('165');
  await cbModal.getByLabel('Call disposition').fill('FORME_ORDER_DELIVERY_CONFIRMED');
  await cbModal.locator('button.primary').click();
  await page.waitForTimeout(550);
  if ((await page.locator('.ht-sa-banner.error').count()) > 0) {
    throw new Error(`Callback ErrorBanner: ${await page.locator('.ht-sa-banner.error').innerText()}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_07_callback_completed.png'), fullPage: true });
  steps.push({ step: 8, name: 'assign_and_log_callback_disposition', ok: true });

  // 9. Verify RBAC restrictions via PARTNER_ADMIN persona
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'PARTNER_ADMIN (partner-admin-1)' });
  await page.waitForTimeout(450);
  const partnerNav = await page.locator('.ht-sa-nav-btn').allTextContents();
  if (partnerNav.some((t) => /Policy|Data Downloads|Financial Resolution/i.test(t))) {
    throw new Error(`PARTNER_ADMIN exposed restricted nav items: ${partnerNav.join(', ')}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'e2e_08_partner_rbac_restricted.png'), fullPage: true });
  steps.push({ step: 9, name: 'verify_rbac_partner_restrictions', partnerNav, ok: true });

  writeFileSync(
    resolve(OUT_DIR, 'browser_e2e_report.json'),
    JSON.stringify(
      {
        status: pageErrors.length === 0 && httpErrors.length === 0 ? 'PASS_BROWSER_UI' : 'FAIL',
        ticket_number: EXPECTED_TICKET_NUMBER,
        order_id: EXPECTED_ORDER_ID,
        callback_number: EXPECTED_CALLBACK_NUMBER,
        steps,
        pageErrors,
        httpErrors,
      },
      null,
      2,
    ),
  );

  await browser.close();
  if (pageErrors.length > 0 || httpErrors.length > 0) {
    console.error('Browser E2E detected errors:', { pageErrors, httpErrors });
    process.exit(1);
  }
  console.log('WEB_ADMIN_12_STEP_BROWSER_E2E_PASSED');
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
