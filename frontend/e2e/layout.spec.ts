import path from 'node:path';
import { expect, test, type Page } from '@playwright/test';
import { COPY } from '../src/journey/copy';

// One page grid: 12 columns, 24px gutters, 1120px of content, fluid below it. Landing, creating and error span
// columns 3-10; the workbench puts the side pane on columns 1-4 and the preview on 5-12 and stacks below 64rem.
// Every state shares the top bar, nothing fixed covers content, and nothing scrolls sideways.
const VIEWPORTS = [
  { width: 1440, height: 900 },
  { width: 390, height: 844 },
] as const;
const GUTTER = 24;
const LANDING_TOP = { wide: 96, phone: 40 };
const WORKBENCH_TOP = { wide: 40, phone: 32 };

const json = (body: unknown, status = 200) => ({
  status,
  contentType: 'application/json',
  body: JSON.stringify(body),
});

const LONG_TITLE =
  'An unusually long preview headline that keeps going well past the width of any reasonable column so it must wrap instead of clipping';

const PREVIEW_ITEMS = [
  {
    title: LONG_TITLE,
    url: 'https://example.com/articles/2026/04/an-unusually-long-preview-headline-slug',
    content_text: 'Battery, display and update policy side by side for this season’s most popular models.',
  },
  ...Array.from({ length: 39 }, (_, index) => ({
    title: `Sample preview item ${index + 1}`,
    url: `https://example.com/articles/sample-${index + 1}`,
  })),
];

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

async function createFeed(page: Page) {
  await page.goto('/');
  await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
  await page.getByRole('button', { name: COPY.createFeed }).click();
  // A saved token goes straight to creating; otherwise the token prompt asks first.
  const token = page.locator('#access-token');
  await expect(token.or(page.getByText(COPY.feedReady))).toBeVisible();
  if (await token.isVisible()) {
    await token.fill('token-123');
    await page.getByRole('button', { name: COPY.saveAndContinue }).click();
  }
  await expect(page.getByText(COPY.feedReady)).toBeVisible();
}

const customizeToggle = (page: Page) => page.getByRole('button', { name: new RegExp(`^${COPY.customize}`) });

interface Box {
  left: number;
  right: number;
  top: number;
  bottom: number;
  width: number;
}

async function boxOf(page: Page, selector: string): Promise<Box> {
  const locator = page.locator(selector).first();
  await expect(locator).toBeVisible();
  return locator.evaluate((element) => {
    const { left, right, top, bottom, width } = element.getBoundingClientRect();
    return { left, right, top, bottom, width };
  });
}

/**
Column geometry of the page grid, derived from the grid container's own box: 12 columns and 11 gutters.
*/
async function gridOf(page: Page, selector: string) {
  const box = await boxOf(page, selector);
  const column = (box.width - 11 * GUTTER) / 12;
  const span = (from: number, count: number) => ({
    left: box.left + (from - 1) * (column + GUTTER),
    width: count * column + (count - 1) * GUTTER,
  });
  return { box, span };
}

const near = (actual: number, expected: number) =>
  expect(Math.abs(actual - expected), `${actual} vs ${expected}`).toBeLessThanOrEqual(1.5);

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
      // eslint-disable-next-line unicorn/prefer-global-this -- evaluated in the page, where window is the global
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

// The first block of a state starts a fixed distance under the top bar: the landing offset for landing, creating,
// error and the token prompt; the workbench offset for the result and Customize.
async function expectTopEdge(page: Page, selector: string, offset: number) {
  const bar = await boxOf(page, '.top-bar');
  const block = await boxOf(page, selector);
  near(block.top - bar.bottom, offset);
}

// Landing, creating and error: heading, field and cards share columns 3-10 (the full grid below 48rem).
async function expectLandingColumn(page: Page, isWide: boolean) {
  const { span, box } = await gridOf(page, '.create-view');
  const expected = isWide ? span(3, 8) : { left: box.left, width: box.width };
  for (const selector of ['.create-view__title', '.dominant-field']) {
    const element = await boxOf(page, selector);
    near(element.left, expected.left);
    near(element.width, expected.width);
  }
}

// Wide workbench: side pane on columns 1-4, preview on 5-12, panes on the top bar's content edges.
async function expectWorkbenchColumns(page: Page) {
  const { span, box } = await gridOf(page, '.workbench');
  const side = await boxOf(page, '.pane-header');
  const preview = await boxOf(page, '.preview-head');
  near(side.left, span(1, 4).left);
  near(side.width, span(1, 4).width);
  near(preview.left, span(5, 8).left);
  near(preview.width, span(5, 8).width);
  near(preview.right, box.right);
}

// Wide workbench: the shell ends inside the viewport (footer in view), the panes scroll on their own. In
// Customize the side pane's controls scroll and its action bar stays outside the scroller.
async function expectWorkbenchFillsViewport(page: Page) {
  const metrics = await page.evaluate(() => {
    const side =
      document.querySelector<HTMLElement>('.customize-pane__body') ??
      document.querySelector<HTMLElement>('.workbench__side')!;
    const preview = document.querySelector<HTMLElement>('.workbench__preview')!;
    return {
      footerBottom: document.querySelector('.app-footer')!.getBoundingClientRect().bottom,
      innerHeight: innerHeight,
      pageScrolls: document.scrollingElement!.scrollHeight > innerHeight,
      sideOverflow: getComputedStyle(side).overflowY,
      previewOverflow: getComputedStyle(preview).overflowY,
      previewScrolls: preview.scrollHeight > preview.clientHeight,
    };
  });
  expect(metrics.footerBottom).toBeLessThanOrEqual(metrics.innerHeight + 1);
  expect(metrics.pageScrolls).toBe(false);
  expect(metrics.sideOverflow).toBe('auto');
  expect(metrics.previewOverflow).toBe('auto');
  expect(metrics.previewScrolls).toBe(true);
}

// Preview rows wrap their title instead of clipping it, and show the excerpt the feed serves.
async function expectReadableRows(page: Page) {
  const row = page.locator('.workbench__preview .ui-item').first();
  const title = row.getByRole('heading', { name: LONG_TITLE });
  await expect(title).toBeVisible();
  await expect(row.locator('.ui-item__excerpt')).toBeVisible();
  const clipped = await title.evaluate((heading) => heading.scrollWidth > heading.clientWidth);
  expect(clipped).toBe(false);
}

for (const viewport of VIEWPORTS) {
  const isWide = viewport.width >= 1024;
  const landingTop = isWide ? LANDING_TOP.wide : LANDING_TOP.phone;
  const workbenchTop = isWide ? WORKBENCH_TOP.wide : WORKBENCH_TOP.phone;

  test.describe(`page grid at ${viewport.width}x${viewport.height}`, () => {
    test.use({ viewport });

    test('landing sits on columns 3-10, keeps its heading, and the footer rests on the bottom edge', async ({
      page,
    }) => {
      await mockApi(page);
      await page.goto('/');

      await expect(page.getByRole('heading', { level: 1, name: COPY.landingTitle })).toBeVisible();
      await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toBeFocused();
      await expectTopEdge(page, '.create-view__title', landingTop);
      await expectLandingColumn(page, isWide);
      await expectFrameInvariants(page);
      // Short page: the footer is pinned to the bottom of the viewport, with no page scroll.
      const footer = await boxOf(page, '.app-footer');
      near(footer.bottom, viewport.height);
      await screenshot(page, 'landing', viewport.width);
    });

    test('the token prompt shares the landing top edge and the heading stays behind it', async ({ page }) => {
      await mockApi(page);
      await page.goto('/');
      const heading = await boxOf(page, '.create-view__title');

      await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
      await page.getByRole('button', { name: COPY.createFeed }).click();

      const dialog = await boxOf(page, '.token-dialog .token-gate');
      await expect(page.locator('#access-token')).toBeFocused();
      expect(await page.locator('dialog').evaluate((element) => getComputedStyle(element).position)).toBe(
        'absolute'
      );
      near(dialog.top, heading.top);
      await expectFrameInvariants(page);
      await screenshot(page, 'token', viewport.width);
    });

    test('creating and error keep the heading and the field in place, start-aligned in the column', async ({
      page,
    }) => {
      await mockApi(page);
      const { promise: gate, resolve: release } = Promise.withResolvers<void>();
      await page.route(/\/api\/v1\/feeds$/, async (route) => {
        await gate;
        await route.fulfill(json({ success: false, error: { kind: 'server', message: 'Boom' } }, 500));
      });
      await page.addInitScript(() => localStorage.setItem('html2rss_access_token', 'token-123'));
      await page.goto('/');
      const heading = await boxOf(page, '.create-view__title');
      const field = await boxOf(page, '.dominant-field');

      await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
      await page.getByRole('button', { name: COPY.createFeed }).click();
      await expect(page.getByRole('status').filter({ hasText: COPY.creating })).toBeVisible();
      await expect(page.getByRole('heading', { level: 1, name: COPY.landingTitle })).toBeVisible();
      await expect(page.getByRole('button', { name: COPY.clearUrl })).toHaveCount(0);
      const headingNow = await boxOf(page, '.create-view__title');
      near(headingNow.top, heading.top);
      const fieldNow = await boxOf(page, '.dominant-field');
      near(fieldNow.top, field.top);
      await expectLandingColumn(page, isWide);
      const progress = await boxOf(page, '.notice');
      near(progress.left, field.left);
      near(progress.width, field.width);
      await expectFrameInvariants(page);
      await screenshot(page, 'creating', viewport.width);

      release();
      await expect(page.getByRole('alert')).toBeVisible();
      await expect(page.getByRole('heading', { level: 1, name: COPY.landingTitle })).toBeVisible();
      const headingAgain = await boxOf(page, '.create-view__title');
      near(headingAgain.top, heading.top);
      const fieldAgain = await boxOf(page, '.dominant-field');
      near(fieldAgain.top, field.top);
      await expect(page.getByRole('button', { name: COPY.clearUrl })).toBeVisible();
      await expectLandingColumn(page, isWide);
      await expectFrameInvariants(page);
      await screenshot(page, 'error', viewport.width);
    });

    test('the result is a workbench: side pane on columns 1-4, preview on 5-12, stacked below 64rem', async ({
      page,
    }) => {
      await mockApi(page);
      await createFeed(page);

      await expect(page.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeVisible();
      await expect(page.getByRole('heading', { level: 1, name: COPY.landingTitle })).toHaveCount(0);
      await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toBeFocused();
      await expectTopEdge(page, '.pane-header', workbenchTop);
      // Without Customize the preview lists every item the feed serves, uncapped, and no controls.
      await expect(page.locator('.workbench__preview .ui-item')).toHaveCount(PREVIEW_ITEMS.length);
      await expect(page.getByText(COPY.previewItemCount(PREVIEW_ITEMS.length))).toBeVisible();
      await expect(customizeToggle(page)).toHaveCount(0);
      await expectReadableRows(page);
      await expectFrameInvariants(page);

      // The primary action fills the side pane and says Copied once used.
      const side = await boxOf(page, '.workbench__side .pane-header');
      const copy = await boxOf(page, '.feed-summary .btn--primary');
      near(copy.width, side.width);
      await page.getByRole('button', { name: COPY.copyFeedUrl }).click();
      await expect(page.getByRole('button', { name: COPY.copied })).toBeVisible();

      if (isWide) {
        await expectWorkbenchColumns(page);
        await expectWorkbenchFillsViewport(page);
      } else {
        const preview = await boxOf(page, '.preview-head');
        const header = await boxOf(page, '.pane-header');
        expect(preview.top).toBeGreaterThan(header.bottom);
        near(preview.left, header.left);
      }
      await screenshot(page, 'result', viewport.width, !isWide);
    });

    test('the Customize row opens the Customize state beside a preview that counts what the filter hides', async ({
      page,
    }) => {
      await mockApi(page);
      await mockCustomize(page, { warnings: ['items_without_url'] });
      await createFeed(page);

      await expect(page.getByText(COPY.previewItemCount(PREVIEW_ITEMS.length, 140))).toBeVisible();
      await expect(page.getByLabel(COPY.customizeHideTitleLabel)).toHaveCount(0);
      await expect(page.locator('.workbench__preview .customize-diagnostics')).toBeVisible();
      await screenshot(page, 'result-customizable', viewport.width, !isWide);

      await customizeToggle(page).click();
      await expect(page.getByLabel(COPY.customizeHideTitleLabel)).toBeVisible();
      await expect(page.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeVisible();
      await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toHaveCount(0);
      await expect(page.getByRole('button', { name: COPY.updateAnyway })).toBeVisible();
      await expectTopEdge(page, '.pane-header', workbenchTop);

      const hide = page.getByLabel(COPY.customizeHideTitleLabel);
      await hide.fill('Sponsored');
      await hide.press('Enter');
      await expect(page.locator('.chip')).toHaveCount(1);
      await expect(page.getByText(COPY.unsavedChanges)).toBeVisible();
      await expect(page.getByRole('button', { name: COPY.updateAnyway })).toBeEnabled();
      await expectFrameInvariants(page);
      // Stacked, the action bar repeats the preview state beside the controls; beside the preview it stays hidden.
      const feedback = page.locator('.workbench__actions .customize-feedback');
      if (isWide) {
        await expect(feedback).toBeHidden();
      } else {
        await expect(feedback).toContainText(COPY.previewItemCount(PREVIEW_ITEMS.length, 140));
        await expect(feedback).toHaveAttribute('aria-hidden', 'true');
      }

      if (isWide) {
        await expectWorkbenchColumns(page);
        await expectWorkbenchFillsViewport(page);
        // The action bar rests at the bottom of the side pane, inside the viewport.
        const bar = await boxOf(page, '.workbench__actions');
        const sidePane = await boxOf(page, '.workbench__side');
        expect(bar.bottom).toBeLessThanOrEqual(sidePane.bottom + 1);
        expect(bar.bottom).toBeLessThanOrEqual(viewport.height);
      }
      await screenshot(page, 'customize', viewport.width, !isWide);

      await page.getByRole('button', { name: COPY.discardChanges }).click();
      await expect(page.getByLabel(COPY.customizeHideTitleLabel)).toHaveCount(0);
      await expect(customizeToggle(page)).toBeFocused();
    });

    test('stacked, the action bar sticks to the viewport bottom and keeps focused fields clear of it', async ({
      page,
    }) => {
      test.skip(isWide, 'side by side, the action bar rests at the pane bottom instead');
      await mockApi(page);
      await mockCustomize(page);
      await createFeed(page);
      await customizeToggle(page).click();
      // Lengthen the pane past the viewport: the locale pickers and Choose items open.
      await page.getByRole('button', { name: COPY.customizeChangeLocale, exact: true }).click();
      await page.getByText(COPY.customizePickTitle).click();
      await page.getByLabel(COPY.customizePickSwitch).check();
      await expect(page.locator('#customize-pages')).toBeVisible();
      const hide = page.getByLabel(COPY.customizeHideTitleLabel);
      await hide.fill('Sponsored');
      await hide.press('Enter');
      await page.evaluate(() => scrollTo(0, 0));
      const pane = await boxOf(page, '.customize-pane');
      expect(pane.bottom).toBeGreaterThan(viewport.height);

      const update = page.getByRole('button', { name: COPY.updateFeedUrl });
      const before = await boxOf(page, 'button[type="submit"][form="customize-form"]');
      expect(before.bottom).toBeLessThanOrEqual(viewport.height);
      // The bar itself rests on the viewport bottom (the status line below the buttons sits inside it).
      const bar = await boxOf(page, '.workbench__actions');
      expect(Math.abs(bar.bottom - viewport.height)).toBeLessThanOrEqual(2);
      await page.evaluate(() => scrollBy(0, 120));
      const after = await boxOf(page, 'button[type="submit"][form="customize-form"]');
      expect(Math.abs(after.top - before.top)).toBeLessThanOrEqual(1);
      await expect(update).toBeVisible();

      const expectFocusedClearOfBar = async () => {
        for (const field of ['#customize-time-zone', '#customize-pages']) {
          await page.locator(field).focus();
          const focused = await boxOf(page, field);
          const stuck = await boxOf(page, '.workbench__actions');
          expect(focused.bottom, field).toBeLessThanOrEqual(stuck.top + 1);
        }
      };
      await expectFocusedClearOfBar();

      // A save error grows the bar; the scroll padding follows its measured height.
      await page.route(/\/api\/v1\/feeds$/, (route) =>
        route.fulfill(json({ success: false, error: { kind: 'server', message: 'Could not save' } }, 500))
      );
      await update.click();
      await expect(page.getByText(COPY.customizeSaveFailed)).toBeVisible();
      await expectFocusedClearOfBar();
    });

    test('Customize groups its controls: filter, choose items, reading the page', async ({ page }) => {
      await mockApi(page);
      await mockCustomize(page);
      await createFeed(page);
      await customizeToggle(page).click();

      const hide = page.getByLabel(COPY.customizeHideTitleLabel);
      await hide.fill('Sponsored');
      await hide.press('Enter');
      await hide.fill('Anzeige');
      await hide.press('Enter');
      await expect(page.getByRole('button', { name: COPY.customizeRemoveWord('Anzeige') })).toBeVisible();
      await expect(page.locator('.chip')).toHaveCount(2);
      await expect(page.locator('details.customize-group[open]')).toHaveCount(0);
      await expectFrameInvariants(page);

      // Labels sit above their controls in the narrow pane.
      const label = await boxOf(page, 'label[for="customize-hide-title"]');
      const field = await boxOf(page, '.chip-field');
      expect(label.bottom).toBeLessThanOrEqual(field.top + 1);

      await page.getByText(COPY.customizePickTitle, { exact: true }).click();
      await page.getByLabel(COPY.customizePickSwitch).check();
      await expect(page.locator('#customize-items')).toBeVisible();
      await page.getByRole('button', { name: COPY.customizeChangeLocale, exact: true }).click();
      await expect(page.getByRole('combobox', { name: COPY.customizeLanguageLabel })).toBeVisible();
      await expectFrameInvariants(page);
      await screenshot(page, 'customize-groups-open', viewport.width, !isWide);
    });

    test('create to result runs in a view transition when the browser has one, and works without', async ({
      page,
    }) => {
      await mockApi(page);
      await page.addInitScript(() => {
        const calls: string[] = [];
        Object.assign(globalThis, { __viewTransitions: calls });
        const original = document.startViewTransition?.bind(document);
        if (original) {
          document.startViewTransition = ((update: () => Promise<void>) => {
            calls.push('start');
            return original(update);
          }) as typeof document.startViewTransition;
        }
      });
      await createFeed(page);
      const calls = await page.evaluate(
        () => (globalThis as unknown as { __viewTransitions: string[] }).__viewTransitions
      );
      expect(calls.length).toBeGreaterThan(0);
      // The URL field and the result's source line carry one view-transition name, one at a time.
      expect(
        await page
          .locator('.pane-header__source')
          .evaluate((element) => getComputedStyle(element).viewTransitionName)
      ).toBe('source');

      const fallback = await page.context().newPage();
      await mockApi(fallback);
      await fallback.addInitScript(() => {
        Reflect.deleteProperty(Document.prototype, 'startViewTransition');
      });
      await createFeed(fallback);
      await expect(fallback.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeVisible();
    });

    test('reduced motion still swaps create for the result', async ({ page }) => {
      await page.emulateMedia({ reducedMotion: 'reduce' });
      await mockApi(page);
      await createFeed(page);

      await expect(page.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeVisible();
      await expect(page.locator('.workbench__preview .ui-item').first()).toBeVisible();
    });

    test('top-bar task links are reachable', async ({ page }) => {
      await mockApi(page);
      await page.goto('/');

      const nav = page.getByRole('navigation', { name: COPY.utilities });
      const toggle = nav.getByRole('button', { name: COPY.menu });
      const bookmarklet = nav.getByRole('link', { name: COPY.bookmarkletTitle });
      const directory = nav.getByRole('link', { name: /Browse Feed Directory/ });
      await expect(page.getByRole('navigation', { name: COPY.projectLinks })).toBeAttached();

      if (isWide) {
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
        if (!isWide) await toggle.click();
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
      await page.getByLabel(COPY.urlLabel, { exact: true }).fill('not a url');
      await page.getByLabel(COPY.urlLabel, { exact: true }).press('Enter');
      await openHelp(COPY.iosShortcutTitle);

      // Result frame: the workbench.
      await createFeed(page);
      await openHelp(COPY.bookmarkletTitle);
    });
  });
}
