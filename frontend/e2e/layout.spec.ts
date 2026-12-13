import path from 'node:path';
import { expect, test, type Page } from '@playwright/test';
import { COPY } from '../src/journey/copy';

// Shared frame contract: every state starts at the same top edge, nothing fixed covers content,
// no horizontal overflow, and the top-bar task links stay reachable at wide and narrow widths.
const VIEWPORTS = [
  { width: 1440, height: 900 },
  { width: 390, height: 844 },
] as const;

// Each state's first block: the URL field, the token prompt card, the result header.
const STATE_TOP = {
  create: '.form-shell[data-state="create"] .dominant-field',
  token: '.token-dialog .token-gate',
  result: '.result-shell .result-header',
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
    route.fulfill(json({ items: [{ title: 'Sample preview item', url: 'https://example.com/a' }] }))
  );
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

async function screenshot(page: Page, state: string, width: number) {
  const directory = process.env.SCREENSHOT_DIR;
  if (!directory) return;
  await page.screenshot({ path: path.join(directory, `s1-${state}-${width}.png`), fullPage: true });
}

for (const viewport of VIEWPORTS) {
  test.describe(`shared frame at ${viewport.width}x${viewport.height}`, () => {
    test.use({ viewport });

    test('create, token prompt and result share one top edge without fixed chrome', async ({ page }) => {
      await mockApi(page);
      await page.goto('/');

      const createTop = await topOf(page, STATE_TOP.create);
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
      await expectFrameInvariants(page);
      await screenshot(page, 'result', viewport.width);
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
  });
}
