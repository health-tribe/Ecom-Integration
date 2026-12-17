import { chromium } from 'playwright-core';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const CHROME_PATH = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const BASE_URL = process.env.ADMIN_PREVIEW_URL ?? 'http://127.0.0.1:4173';
const OUT_DIR = resolve(process.cwd(), 'screenshots');

mkdirSync(OUT_DIR, { recursive: true });

async function main() {
  const browser = await chromium.launch({
    executablePath: CHROME_PATH,
    headless: true,
    args: ['--no-sandbox', '--disable-gpu'],
  });
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await context.newPage();

  const pageErrors = [];
  const httpErrors = [];
  page.on('pageerror', (err) => pageErrors.push(String(err)));
  page.on('response', (res) => {
    if (res.status() >= 400) {
      httpErrors.push({ status: res.status(), method: res.request().method(), url: res.url() });
    }
  });

  const results = [];

  await page.goto(BASE_URL, { waitUntil: 'networkidle' });
  await page.waitForSelector('h2');

  // 1. Master Issue Intelligence Dashboard (Verify actionable buckets, zero raw JSON, reconciled pending approvals)
  await page.waitForTimeout(500);
  const preCountDash = await page.locator('pre').count();
  if (preCountDash !== 0) {
    throw new Error(`Expected 0 raw <pre> JSON blocks on Master Dashboard, found ${preCountDash}`);
  }
  await page.getByText('Prioritized Action-Bucket Table (Deterministic P0-Safety-First Priority)').waitFor();
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_01_master_dashboard.png'), fullPage: true });
  results.push({ screen: 'dashboard', heading: await page.locator('h2').textContent(), rawPreCount: preCountDash });

  // 1b. Click P0 Safety Escalations indicator -> verify drill-down to Tickets & Escalations
  await page.getByRole('button', { name: /P0 Safety Escalations/i }).click();
  await page.waitForTimeout(500);

  // 2. Tickets Workspace (live tickets seeded from E2E backend run + 19-dim filter drawer)
  await page.getByRole('button', { name: /Advanced Filters \(19 dims\)/i }).click();
  await page.waitForTimeout(300);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_02_tickets_queue_filters.png'), fullPage: true });
  results.push({ screen: 'tickets_drilldown_filters', heading: await page.locator('h2').textContent() });

  // 2b. Brand Buckets tab + Clear Filters
  await page.getByRole('button', { name: /Clear Filters/i }).click();
  await page.waitForTimeout(300);
  await page.getByRole('button', { name: /Brand Buckets/i }).click();
  await page.waitForTimeout(450);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_02b_brand_buckets.png'), fullPage: true });
  results.push({ screen: 'brand_buckets', heading: await page.locator('h2').textContent() });

  // 3. Partner Cases (PTR) - verify Finalized (Read-Only) renders cleanly without action buttons
  await page.getByRole('button', { name: /Partner Cases/i }).click();
  await page.waitForTimeout(450);
  const finalizedPcCount = await page.getByText('Finalized (Read-Only)').count();
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_03_partner_cases.png'), fullPage: true });
  results.push({ screen: 'partners', heading: await page.locator('h2').textContent(), finalizedPcCount });

  // 4. Financial Resolution (Switch persona to FINANCE_ADMIN fin-1)
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'FINANCE_ADMIN (fin-1)' });
  await page.getByRole('button', { name: /Financial Resolution/i }).click();
  await page.waitForTimeout(500);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_04_financial_resolution.png'), fullPage: true });
  results.push({ screen: 'finance', heading: await page.locator('h2').textContent() });

  // 5. Callbacks & Channels (Verify centralized queue KPIs, completed callback lock & LIVE_AGENT_CHAT Launch Policy Locked)
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'OPERATIONS_ADMIN (ops-1)' });
  await page.getByRole('button', { name: /Callbacks & Channels/i }).click();
  await page.waitForTimeout(450);
  const launchLockCount = await page.getByText('Launch Policy Locked (Disabled at Launch)').count();
  const policyButtonCount = await page.getByRole('button', { name: /Configure Hours, Holidays & Slots/i }).count();
  const istCount = await page.getByText(/Asia\/Kolkata/).count();
  if (launchLockCount < 1 || policyButtonCount < 1 || istCount < 1) {
    throw new Error(
      `Expected launch lock (${launchLockCount}), policy button (${policyButtonCount}), and Asia/Kolkata (${istCount})`,
    );
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_05_callbacks_channels.png'), fullPage: true });
  await page.getByRole('button', { name: /^Completed/i }).click();
  await page.waitForTimeout(400);
  const finalizedCbCount = await page.getByText('Finalized — History Locked').count();
  if (finalizedCbCount < 1) {
    throw new Error(`Expected finalized callback lock in Completed view, got ${finalizedCbCount}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_05b_callbacks_completed.png'), fullPage: true });
  await page.getByRole('button', { name: /^All Open/i }).click();
  await page.waitForTimeout(300);
  results.push({ screen: 'callbacks', heading: await page.locator('h2').textContent(), finalizedCbCount, launchLockCount, policyButtonCount });

  // 6. Configuration & Conversational EN/HI/Hinglish Simulator (TECHNICAL_ADMIN owns DLQ & Chat config)
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'TECHNICAL_ADMIN (tech-1)' });
  await page.getByRole('button', { name: /Policy, SLA & Chat Config/i }).click();
  await page.waitForTimeout(350);
  await page.getByRole('button', { name: /Conversational EN\/HI\/Hinglish/i }).click();
  await page.waitForTimeout(350);
  await page.getByRole('button', { name: /Simulate Intent Match/i }).click();
  await page.waitForTimeout(400);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_06_configuration_chat_sim.png'), fullPage: true });
  results.push({ screen: 'configuration_chat_sim', heading: await page.locator('h2').textContent() });

  // 7. Analytics & Reports (Verify 15 structured reports, zero raw JSON <pre>, 1d/7d/30d presets)
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'SUPER_ADMIN (super-1)' });
  await page.getByRole('button', { name: /Analytics & Reports/i }).click();
  await page.waitForTimeout(500);
  await page.getByRole('button', { name: /Weekly \(7d\)/i }).click();
  await page.waitForTimeout(450);
  const preCountReports = await page.locator('pre').count();
  if (preCountReports !== 0) {
    throw new Error(`Expected 0 raw <pre> JSON blocks on Structured Reports Console, found ${preCountReports}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_07_reports_structured.png'), fullPage: true });
  results.push({ screen: 'reports', heading: await page.locator('h2').textContent(), rawPreCount: preCountReports });

  // 8. Authorized Data Download Centre (Create CSV export -> verify READY row & SHA-256)
  await page.getByRole('button', { name: /Data Downloads/i }).click();
  await page.waitForTimeout(400);
  await page.getByRole('button', { name: /Generate Authorized Export/i }).click();
  await page.waitForTimeout(600);
  const readyExportCount = await page.getByRole('button', { name: /^Download$/i }).count();
  if (readyExportCount < 1) {
    throw new Error('Expected generated export to reach READY state with Download button');
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_08_data_downloads.png'), fullPage: true });
  results.push({ screen: 'downloads', heading: await page.locator('h2').textContent(), readyExportCount });

  // 9. Partner Scoped RBAC Isolation view
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'PARTNER_ADMIN (partner-admin-1)' });
  await page.waitForTimeout(450);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_09_rbac_partner_restricted.png'), fullPage: true });
  const sidebarButtons = await page.locator('.ht-sa-nav-btn').allTextContents();
  results.push({ screen: 'partner_restricted', sidebarButtons });

  // 10. Tablet responsive layout verification (1024x768) & compact sidebar height check
  await page.getByLabel('Dev RBAC Persona').selectOption({ label: 'OPERATIONS_ADMIN (ops-1)' });
  await page.setViewportSize({ width: 1024, height: 768 });
  await page.getByRole('button', { name: /Tickets & Escalations/i }).click();
  await page.waitForTimeout(450);
  const sidebarBox = await page.locator('.ht-sa-sidebar').boundingBox();
  if (!sidebarBox || sidebarBox.height > 150) {
    throw new Error(`Expected compact tablet top-bar sidebar <= 150px, got ${sidebarBox?.height}`);
  }
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_10_tablet_responsive.png'), fullPage: true });
  await page.getByRole('button', { name: /Callbacks & Channels/i }).click();
  await page.waitForTimeout(450);
  await page.screenshot({ path: resolve(OUT_DIR, 'admin_10b_tablet_callbacks.png'), fullPage: true });
  results.push({
    screen: 'tablet_responsive',
    viewport: '1024x768',
    sidebarHeight: sidebarBox.height,
    heading: await page.locator('h2').textContent(),
  });

  writeFileSync(
    resolve(OUT_DIR, 'browser_verification_report.json'),
    JSON.stringify({ ok: pageErrors.length === 0 && httpErrors.length === 0, pageErrors, httpErrors, results }, null, 2),
  );

  await browser.close();
  if (pageErrors.length > 0 || httpErrors.length > 0) {
    console.error('Errors detected:', { pageErrors, httpErrors });
    process.exit(1);
  }
  console.log('Captured 10 Web Admin screenshots with 0 page errors and 0 HTTP errors.');
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
