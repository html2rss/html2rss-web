import path from 'node:path';
import { expect, test, type Page } from '@playwright/test';
import { COPY } from '../src/journey/copy';

// Shared frame contract: every state starts at the same top edge, nothing fixed covers content,
// no horizontal overflow, and the top-bar task links stay reachable at wide and narrow widths.
const VIEWPORTS = [
  { width: 1440, height: 900 },
  { width: 390, height: 844 },
] as const;

// Each state's first block: the URL field, the token prompt card, the feed workspace summary.
const STATE_TOP = {
  create: '.form-shell[data-state="create"] .dominant-field',
  token: '.token-dialog .token-gate',
  result: '.feed-workspace .feed-summary',
} as const;

const json = (body: unknown, status = 200) => ({
  status,
  contentType: 'application/json',
  body: JSON.stringify(body),
});

async function mockApi(page: Page) {
  await page.route(/\/api\/v1$/, (route) =>
    route.fulfill(
      json({
        success: true,
        data: {
          api: {
            name: 'html2rss-web API',
            description: '',
            openapi_url: 'https://example.test/openapi.yaml',
          },
          instance: {
            feed_creation: { enabled: true, access_token_required: true },
            catalog: { enabled: true, url: '/api/v1/configs' },
          },
        },
      })
    )
  );
  await page.route(/\/api\/v1\/feeds$/, (route) =>
    route.fulfill(
      json(
        {
          success: true,
          data: {
            feed: {
              id: 'feed-123',
              name: 'Example Feed',
              url: 'https://example.com/articles',
              feed_token: 'generated-token',
              public_url: '/api/v1/feeds/generated-token',
              json_public_url: '/api/v1/feeds/generated-token.json',
              created_at: '2026-04-05T08:59:00.000Z',
              updated_at: '2026-04-05T09:00:00.000Z',
            },
          },
        },
        201
      )
    )
  );
  await page.route(/\/api\/v1\/feeds\/generated-token\.json$/, (route) =>
    route.fulfill(json({ items: PREVIEW_ITEMS }))
  );
}

const LONG_TITLE =
  'An unusually long preview headline that keeps going well past the width of any reasonable column so it must be clamped to one line';

const PREVIEW_ITEMS = [
  { title: LONG_TITLE, url: 'https://example.com/articles/2026/04/an-unusually-long-preview-headline-slug' },
  ...Array.from({ length: 39 }, (_, index) => ({
    title: `Sample preview item ${index + 1}`,
    url: `https://example.com/articles/sample-${index + 1}`,
  })),
];

async function mockCustomize(page: Page, quality?: { warnings: string[] }) {
  await page.route(/\/api\/v1$/, (route) =>
    route.fulfill(
      json({
        success: true,
        data: {
          api: {
            name: 'html2rss-web API',
            description: '',
            openapi_url: 'https://example.test/openapi.yaml',
          },
          instance: {
            feed_creation: { enabled: true, access_token_required: true },
            customize: { enabled: true },
            catalog: { enabled: true, url: '/api/v1/configs' },
          },
        },
      })
    )
  );
  await page.route(/\/api\/v1\/feeds\/suggestions$/, (route) =>
    route.fulfill(
      json({
        success: true,
        data: {
          candidates: {
            items: [{ selector: 'article', enhance: false, sample: 'Hello' }],
            title: [{ selector: 'h2', sample: 'Hello' }],
            link: [],
            published: [],
          },
        },
      })
    )
  );
  await page.route(/\/api\/v1\/strategies$/, (route) =>
    route.fulfill(json({ success: true, data: { strategies: [] }, meta: { total: 0 } }))
  );
  await page.route(/\/api\/v1\/feeds\/validate$/, (route) =>
    route.fulfill(json({ success: true, data: { report: { success: true, issues: [] } } }))
  );
  await page.route(/\/api\/v1\/feeds\/preview$/, (route) =>
    route.fulfill(
      json({
        success: true,
        data: { item_count: 140, sample_items: PREVIEW_ITEMS, quality_report: quality },
      })
    )
  );
}

async function boxOf(page: Page, selector: string) {
  const locator = page.locator(selector).first();
  await expect(locator).toBeVisible();
  return locator.evaluate((element) => {
    const { left, width } = element.getBoundingClientRect();
    return { left, width };
  });
}

// The Copy / Copied! action sits in the input's reserved end padding, never over the URL text.
async function expectCopyActionClear(page: Page) {
  await page.getByRole('button', { name: COPY.copyFeedUrl }).click();
  await expect(page.locator('.feed-summary .dominant-field__action')).toHaveText(COPY.copied);
  const { actionLeft, textRight, actionFits } = await page
    .locator('.feed-summary .dominant-field')
    .evaluate((field) => {
      const input = field.querySelector('input')!;
      const action = field.querySelector<HTMLElement>('.dominant-field__action')!;
      const inputBox = input.getBoundingClientRect();
      const paddingEnd = Number(getComputedStyle(input).paddingInlineEnd.replace('px', ''));
      return {
        actionLeft: action.getBoundingClientRect().left,
        textRight: inputBox.right - paddingEnd,
        actionFits: action.scrollWidth <= action.clientWidth,
      };
    });
  expect(actionLeft).toBeGreaterThanOrEqual(textRight);
  expect(actionFits).toBe(true);
}

async function expectCompactRow(page: Page) {
  const row = page.locator('.feed-workspace__preview .ui-item').first();
  const title = row.getByRole('heading', { name: LONG_TITLE });
  await expect(title).toBeVisible();
  await expect(title.locator('a')).toHaveAttribute('title', LONG_TITLE);
  const metrics = await row.evaluate((element) => {
    const heading = element.querySelector<HTMLElement>('.ui-item__title')!;
    const style = getComputedStyle(heading);
    // The link (when present) is the clamped box; otherwise the heading clamps its own text.
    const clamped = heading.querySelector<HTMLElement>('a') ?? heading;
    return {
      rowHeight: element.getBoundingClientRect().height,
      headingHeight: heading.getBoundingClientRect().height,
      lineHeight: Number(style.lineHeight.replace('px', '')),
      clipped: clamped.scrollWidth > clamped.clientWidth,
      overflow: getComputedStyle(clamped).textOverflow,
    };
  });
  expect(metrics.rowHeight).toBeLessThanOrEqual(64);
  expect(metrics.headingHeight).toBeLessThanOrEqual(metrics.lineHeight + 1);
  expect(metrics.clipped).toBe(true);
  expect(metrics.overflow).toBe('ellipsis');
}

async function createFeed(page: Page) {
  await page.goto('/');
  await page.getByLabel(COPY.urlLabel).fill('https://example.com/articles');
  await page.getByRole('button', { name: COPY.createFeed }).click();
  await page.locator('#access-token').fill('token-123');
  await page.getByRole('button', { name: COPY.saveAndContinue }).click();
  await expect(page.getByText(COPY.feedReady)).toBeVisible();
}

// Wide workspace: the grid ends inside the viewport, the preview scrolls inside itself, the side pane is
// its own scroller, and both pane edges sit on the top bar's content edges.
async function expectWorkspaceFillsViewport(page: Page) {
  const metrics = await page.evaluate(() => {
    const grid = document.querySelector('.feed-workspace')!.getBoundingClientRect();
    const side = document.querySelector<HTMLElement>('.feed-workspace__side')!;
    const preview = document.querySelector<HTMLElement>('.feed-workspace__preview')!;
    const inner = document.querySelector<HTMLElement>('.top-bar__inner')!;
    return {
      gridBottom: grid.bottom,
      innerHeight: window.innerHeight,
      sideOverflow: getComputedStyle(side).overflowY,
      previewScrolls: preview.scrollHeight > preview.clientHeight,
      previewOverflow: getComputedStyle(preview).overflowY,
      sideLeft: side.getBoundingClientRect().left,
      previewRight: preview.getBoundingClientRect().right,
      barLeft: inner.firstElementChild!.getBoundingClientRect().left,
      barRight: inner.lastElementChild!.getBoundingClientRect().right,
    };
  });
  expect(metrics.gridBottom).toBeLessThanOrEqual(metrics.innerHeight);
  expect(metrics.sideOverflow).toBe('auto');
  expect(metrics.previewOverflow).toBe('auto');
  expect(metrics.previewScrolls).toBe(true);
  expect(Math.abs(metrics.sideLeft - metrics.barLeft)).toBeLessThanOrEqual(1);
  expect(Math.abs(metrics.previewRight - metrics.barRight)).toBeLessThanOrEqual(1);
}

async function topOf(page: Page, selector: string): Promise<number> {
  const locator = page.locator(selector).first();
  await expect(locator).toBeVisible();
  return locator.evaluate((element) => element.getBoundingClientRect().top);
}

async function expectFrameInvariants(page: Page) {
  const { fixedOverlaps, scrollWidth, innerWidth } = await page.evaluate(() => {
    const main = document.querySelector('main')!.getBoundingClientRect();
    const overlaps = [...document.querySelectorAll<HTMLElement>('body *')]
      .filter((element) => getComputedStyle(element).position === 'fixed')
      .filter((element) => {
        const box = element.getBoundingClientRect();
        return box.width > 0 && box.height > 0 && box.bottom > main.top && box.top < main.bottom;
      })
      .map((element) => element.className || element.tagName);
    return {
      fixedOverlaps: overlaps,
      scrollWidth: document.scrollingElement!.scrollWidth,
      innerWidth: window.innerWidth,
    };
  });
  expect(fixedOverlaps).toEqual([]);
  expect(scrollWidth).toBeLessThanOrEqual(innerWidth);
}

async function screenshot(page: Page, state: string, width: number | string, isFullPage = true) {
  const directory = process.env.SCREENSHOT_DIR;
  if (!directory) return;
  const prefix = process.env.SCREENSHOT_PREFIX ?? 'layout';
  await page.screenshot({
    path: path.join(directory, `${prefix}-${state}-${width}.png`),
    fullPage: isFullPage,
  });
}

for (const viewport of VIEWPORTS) {
  test.describe(`shared frame at ${viewport.width}x${viewport.height}`, () => {
    test.use({ viewport });

    test('create, token prompt and result share one top edge without fixed chrome', async ({ page }) => {
      await mockApi(page);
      await page.goto('/');

      const createTop = await topOf(page, STATE_TOP.create);
      const createBox = await boxOf(page, STATE_TOP.create);
      await expect(page.getByLabel(COPY.urlLabel)).toBeFocused();
      await expectFrameInvariants(page);
      await screenshot(page, 'create', viewport.width);

      await page.getByLabel(COPY.urlLabel).fill('https://example.com/articles');
      await page.getByRole('button', { name: COPY.createFeed }).click();

      const tokenTop = await topOf(page, STATE_TOP.token);
      await expect(page.locator('#access-token')).toBeFocused();
      expect(await page.locator('dialog').evaluate((dialog) => getComputedStyle(dialog).position)).toBe(
        'absolute'
      );
      expect(Math.abs(tokenTop - createTop)).toBeLessThanOrEqual(1);
      await expectFrameInvariants(page);
      await screenshot(page, 'token', viewport.width);

      await page.locator('#access-token').fill('token-123');
      await page.getByRole('button', { name: COPY.saveAndContinue }).click();

      const resultTop = await topOf(page, STATE_TOP.result);
      await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toBeFocused();
      expect(Math.abs(resultTop - createTop)).toBeLessThanOrEqual(1);
      if (viewport.width < 1024) {
        const resultBox = await boxOf(page, STATE_TOP.result);
        expect(Math.abs(resultBox.left - createBox.left)).toBeLessThanOrEqual(1);
      }
      // Without Customize the workspace lists every item the feed serves, uncapped, and no controls.
      await expect(page.locator('.feed-workspace__preview .ui-item')).toHaveCount(PREVIEW_ITEMS.length);
      await expect(page.getByLabel(COPY.customizeHideTitleLabel)).toHaveCount(0);
      await expectCompactRow(page);
      await expectCopyActionClear(page);
      await expectFrameInvariants(page);
      if (viewport.width >= 1024) await expectWorkspaceFillsViewport(page);
      await screenshot(page, 'workspace-nocustomize', viewport.width, false);
    });

    test('the feed workspace previews through customize beside its controls', async ({ page }) => {
      await mockApi(page);
      await mockCustomize(page);
      await createFeed(page);

      await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toBeFocused();
      await expect(page.locator('.feed-workspace__preview .ui-item')).toHaveCount(PREVIEW_ITEMS.length);
      await expect(page.getByText(COPY.previewItemCount(PREVIEW_ITEMS.length, 140))).toBeVisible();
      await expectCompactRow(page);
      await expectFrameInvariants(page);

      if (viewport.width >= 1024) {
        await expectWorkspaceFillsViewport(page);
        await screenshot(page, 'workspace', viewport.width, false);
        return;
      }

      // Stacked: the page scrolls, the actions are a sticky bar, and the last item ends above it.
      await screenshot(page, 'workspace', viewport.width, false);
      await page.evaluate(() => window.scrollTo(0, document.scrollingElement!.scrollHeight));
      const { lastItemBottom, barTop, barBottom } = await page.evaluate(() => {
        const items = document.querySelectorAll('.feed-workspace__preview .ui-item');
        const bar = document.querySelector('.feed-workspace__actions')!.getBoundingClientRect();
        return {
          lastItemBottom: items[items.length - 1]!.getBoundingClientRect().bottom,
          barTop: bar.top,
          barBottom: bar.bottom,
        };
      });
      expect(lastItemBottom).toBeLessThanOrEqual(barTop + 1);
      expect(barBottom).toBeLessThanOrEqual(viewport.height + 1);
      await screenshot(page, 'workspace', `${viewport.width}-bottom`, false);
    });

    test('quality warnings sit atop the preview and Update turns into Update anyway', async ({ page }) => {
      await mockApi(page);
      await mockCustomize(page, { warnings: ['items_without_url'] });
      await createFeed(page);

      await expect(page.locator('.feed-workspace__preview .customize-diagnostics')).toBeVisible();
      await page.getByLabel(COPY.customizeHideTitleLabel).fill('Sponsored');
      await expect(page.getByText(COPY.unsavedChanges)).toBeVisible();
      await expect(page.getByRole('button', { name: COPY.updateAnyway })).toBeEnabled();
      await expectFrameInvariants(page);
      if (viewport.width < 1024) return;
      await expectWorkspaceFillsViewport(page);
      await screenshot(page, 'workspace-issues', viewport.width, false);
    });

    test('the customize column groups its controls and fits a wide screen with the groups folded', async ({
      page,
    }) => {
      await mockApi(page);
      await mockCustomize(page);
      await createFeed(page);
      const shot = async (name: string) => {
        const directory = process.env.SCREENSHOT_DIR;
        if (directory) await page.screenshot({ path: path.join(directory, `${name}.png`) });
      };

      const hide = page.getByLabel(COPY.customizeHideTitleLabel);
      await hide.fill('Sponsored');
      await hide.press('Enter');
      await hide.fill('Anzeige');
      await hide.press('Enter');
      await expect(page.getByRole('button', { name: COPY.customizeRemoveWord('Anzeige') })).toBeVisible();
      await expect(page.locator('.chip')).toHaveCount(2);
      await expect(page.locator('details.customize-group[open]')).toHaveCount(0);
      await expectFrameInvariants(page);

      if (viewport.width < 1024) {
        await shot(`s4-workspace-${viewport.width}`);
        return;
      }

      // Label and control share a row in the wide column.
      const labelBox = await boxOf(page, `label[for="customize-hide-title"]`);
      const inputBox = await boxOf(page, '.chip-field');
      expect(labelBox.left + labelBox.width).toBeLessThanOrEqual(inputBox.left);
      const sideFits = await page.evaluate(() => {
        const side = document.querySelector<HTMLElement>('.feed-workspace__side')!;
        return side.scrollHeight <= side.clientHeight;
      });
      expect(sideFits).toBe(true);
      await expectWorkspaceFillsViewport(page);
      await shot(`s4-workspace-${viewport.width}`);

      await page.getByText(COPY.customizePickTitle, { exact: true }).click();
      await page.getByLabel(COPY.customizePickSwitch).check();
      await expect(page.locator('#customize-items')).toBeVisible();
      await page.getByText(COPY.customizeReadingTitle, { exact: true }).click();
      await expect(page.getByRole('combobox', { name: COPY.customizeLanguageLabel })).toBeVisible();
      await expectFrameInvariants(page);
      await shot(`s4-workspace-groups-open-${viewport.width}`);
    });

    test('top-bar task links are reachable', async ({ page }) => {
      await mockApi(page);
      await page.goto('/');

      const nav = page.getByRole('navigation', { name: COPY.utilities });
      const toggle = nav.getByRole('button', { name: COPY.menu });
      const bookmarklet = nav.getByRole('link', { name: COPY.bookmarkletTitle });
      const directory = nav.getByRole('link', { name: /Browse Feed Directory/ });
      await expect(page.getByRole('navigation', { name: COPY.projectLinks })).toBeAttached();

      if (viewport.width >= 1024) {
        await expect(toggle).toBeHidden();
        await expect(bookmarklet).toBeVisible();
        await expect(directory).toBeVisible();
        return;
      }

      await expect(bookmarklet).toBeHidden();
      await toggle.click();
      await expect(toggle).toHaveAttribute('aria-expanded', 'true');
      await expect(bookmarklet).toBeVisible();
      await expect(directory).toBeVisible();
      await expectFrameInvariants(page);
      await screenshot(page, 'menu', viewport.width);

      await page.keyboard.press('Escape');
      await expect(toggle).toHaveAttribute('aria-expanded', 'false');
      await expect(bookmarklet).toBeHidden();
      await expect(toggle).toBeFocused();

      // Activating an item closes the menu, so nothing covers the help Notice's focused Close.
      await toggle.click();
      await bookmarklet.click();
      await expect(toggle).toHaveAttribute('aria-expanded', 'false');
      await expect(bookmarklet).toBeHidden();
      const close = page.getByRole('button', { name: COPY.close });
      await expect(close).toBeFocused();
      const closeIsTopmost = await close.evaluate((element) => {
        const box = element.getBoundingClientRect();
        const hit = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
        return hit !== null && element.contains(hit);
      });
      expect(closeIsTopmost).toBe(true);
      await screenshot(page, 'help', viewport.width);

      // The invoker is hidden in the closed menu, so focus returns to the toggle.
      await page.keyboard.press('Enter');
      await expect(close).toHaveCount(0);
      await expect(toggle).toBeFocused();
    });

    test('top-bar help stays open outside the create frame', async ({ page }) => {
      await mockApi(page);
      const nav = page.getByRole('navigation', { name: COPY.utilities });
      const toggle = nav.getByRole('button', { name: COPY.menu });
      const openHelp = async (name: string) => {
        if (viewport.width < 1024) await toggle.click();
        const link = nav.getByRole('link', { name });
        await link.click();
        await page.waitForTimeout(300);
        // Below 1024px activating an item closes the ☰ menu, so the link is hidden but still expanded.
        await expect(nav.getByRole('link', { name, includeHidden: true })).toHaveAttribute(
          'aria-expanded',
          'true'
        );
        await expect(page.getByRole('button', { name: COPY.close })).toBeFocused();
        await page.keyboard.press('Enter');
      };

      // Error frame: an invalid URL.
      await page.goto('/');
      await page.getByLabel(COPY.urlLabel).fill('not a url');
      await page.getByLabel(COPY.urlLabel).press('Enter');
      await openHelp(COPY.iosShortcutTitle);

      // Result frame: the feed workspace.
      await createFeed(page);
      await openHelp(COPY.bookmarkletTitle);
    });
  });
}
