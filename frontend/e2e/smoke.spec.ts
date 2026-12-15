import { expect, test } from '@playwright/test';
import { COPY } from '../src/journey/copy';

const json = (body: unknown, status = 200) => ({
  status,
  contentType: 'application/json',
  body: JSON.stringify(body),
});
const feed = (token: string) => ({
  success: true,
  data: {
    feed: {
      id: token,
      name: 'Example Feed',
      url: 'https://example.com/articles',
      feed_token: token,
      public_url: `/api/v1/feeds/${token}`,
      json_public_url: `/api/v1/feeds/${token}.json`,
      created_at: '2024-01-01T00:00:00Z',
      updated_at: '2024-01-01T00:00:00Z',
    },
  },
  meta: { created: true },
});

test.describe('frontend smoke', () => {
  test('loads create flow and inline access-token gate', async ({ page }) => {
    await page.route(/\/api\/v1$/, async (route) => {
      await route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({
          success: true,
          data: {
            api: {
              name: 'html2rss-web API',
              description: 'RESTful API for converting websites to RSS feeds',
              openapi_url: 'https://example.test/openapi.yaml',
            },
            instance: {
              feed_creation: {
                enabled: true,
                access_token_required: true,
              },
              catalog: { enabled: true, url: '/api/v1/configs' },
            },
          },
        }),
      });
    });

    await page.goto('/');

    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.createFeed })).toBeVisible();

    await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
    await page.getByRole('button', { name: COPY.createFeed }).click();

    await expect(page.getByRole('heading', { name: COPY.tokenTitle })).toBeVisible();
    await expect(page.getByRole('textbox', { name: COPY.tokenTitle })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.saveAndContinue })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.back })).toBeVisible();
    await expect(page.locator('dialog')).toHaveAttribute('open');
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toHaveCount(1);
    await expect(page.getByText(COPY.createFailedTitle, { exact: true })).toHaveCount(0);
    await expect(page.getByText(COPY.createFailedRetryTitle, { exact: true })).toHaveCount(0);

    await page.getByRole('button', { name: COPY.back }).click();
    await expect(page).toHaveURL(/#\/create(?:\?.*)?$/);
    await expect(page.getByRole('button', { name: COPY.createFeed })).toBeVisible();
    await expect(page.locator('.create-view')).toHaveAttribute('data-state', 'create');
    await expect(page.getByLabel(COPY.utilities)).toBeVisible();
  });

  test('remounts create from BrandLockup and hashbang and clears creation chrome', async ({ page }) => {
    await page.route(/\/api\/v1$/, async (route) => {
      await route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({
          success: true,
          data: {
            api: {
              name: 'html2rss-web API',
              description: 'RESTful API for converting websites to RSS feeds',
              openapi_url: 'https://example.test/openapi.yaml',
            },
            instance: {
              feed_creation: {
                enabled: true,
                access_token_required: false,
              },
              catalog: { enabled: true, url: '/api/v1/configs' },
            },
          },
        }),
      });
    });
    await page.route(/\/api\/v1\/feeds$/, async (route) => {
      await route.fulfill({
        status: 500,
        contentType: 'application/json',
        body: JSON.stringify({
          success: false,
          error: {
            kind: 'server',
            code: 'INTERNAL_SERVER_ERROR',
            retryable: true,
            next_action: 'retry',
            retry_action: 'primary',
            message: 'Access denied',
          },
        }),
      });
    });

    await page.goto('/#/create');

    await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
    await page.getByRole('button', { name: COPY.createFeed }).click();
    await expect(page.getByText(COPY.createFailedRetryTitle, { exact: true })).toBeVisible();

    await page.getByRole('link', { name: 'html2rss' }).click();
    await expect(page.getByText(COPY.createFailedRetryTitle, { exact: true })).toHaveCount(0);
    await expect(page.locator('.create-view')).toHaveAttribute('data-state', 'create');
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toBeFocused();

    await page.getByRole('button', { name: COPY.createFeed }).click();
    await expect(page.getByText(COPY.createFailedRetryTitle, { exact: true })).toBeVisible();

    await page.evaluate(() => {
      location.hash = '#!/create';
    });
    await expect(page).toHaveURL(/\/#\/create$/);
    await expect(page.getByText(COPY.createFailedRetryTitle, { exact: true })).toHaveCount(0);
    await expect(page.locator('.create-view')).toHaveAttribute('data-state', 'create');
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toBeFocused();
  });

  test('shows result after successful feed creation and recovers unmatched result routes onto create', async ({
    page,
  }) => {
    await page.route(/\/api\/v1$/, async (route) => {
      await route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({
          success: true,
          data: {
            api: {
              name: 'html2rss-web API',
              description: 'RESTful API for converting websites to RSS feeds',
              openapi_url: 'https://example.test/openapi.yaml',
            },
            instance: {
              feed_creation: {
                enabled: true,
                access_token_required: true,
              },
              catalog: { enabled: true, url: '/api/v1/configs' },
            },
          },
        }),
      });
    });

    await page.route(/\/api\/v1\/feeds$/, async (route) => {
      await route.fulfill({
        status: 201,
        contentType: 'application/json',
        body: JSON.stringify({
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
        }),
      });
    });

    await page.route(/\/api\/v1\/feeds\/generated-token\.json$/, async (route) => {
      await route.fulfill({
        status: 200,
        contentType: 'application/feed+json',
        body: JSON.stringify({
          title: 'Example Feed',
          items: [
            {
              title: 'Sample preview item',
              content_text: 'Current preview fetch includes rendered content.',
              date_published: '2026-04-05T09:00:00.000Z',
              url: 'https://example.com/articles/sample-preview-item',
            },
          ],
        }),
      });
    });

    await page.addInitScript(() => {
      localStorage.setItem('html2rss_access_token', 'token-123');
    });

    await page.goto('/');
    await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
    await page.getByRole('button', { name: COPY.createFeed }).click();

    await expect(page.getByText(COPY.feedReady)).toBeVisible();
    await expect(page.locator('.workbench')).toBeVisible();
    await expect(page.getByText('Example Feed')).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toBeVisible();
    await expect(page.getByRole('link', { name: 'Open feed' })).toHaveCount(0);
    await expect(page.getByRole('link', { name: 'JSON Feed' })).toHaveCount(0);
    await expect(page.getByRole('link', { name: COPY.openInFeedReader })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.createAnother })).toBeVisible();
    await expect(page.getByText('Sample preview item')).toBeVisible();
    await expect(page.getByText('Current preview fetch includes rendered content.')).toBeVisible();

    // A refresh drops the fresh create: the same feed continues as its public page, without Customize.
    await page.reload();
    await expect(page).toHaveURL(/#\/feed\/api\/v1\/feeds\/generated-token$/);
    await expect(page.getByRole('heading', { name: 'Example Feed' })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.copyJsonFeedUrl })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.createAnother })).toHaveCount(0);
    await expect(page.getByText('Sample preview item')).toBeVisible();
  });

  test('shows a public feed page from a bare #/feed route without a token', async ({ page }) => {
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
    await page.route(/\/example-static\.json$/, (route) =>
      route.fulfill({
        status: 200,
        contentType: 'application/feed+json',
        body: JSON.stringify({
          title: 'Static Example',
          home_page_url: 'https://example.com/news',
          items: [{ title: 'Static item', url: 'https://example.com/news/1' }],
        }),
      })
    );
    await page.route(/\/missing-feed\.json$/, (route) =>
      route.fulfill({ status: 404, contentType: 'text/plain', body: 'Not found' })
    );

    await page.goto('/#/feed/example-static');

    await expect(page.getByRole('heading', { name: 'Static Example' })).toBeVisible();
    await expect(page.getByText(COPY.feedEyebrow, { exact: true })).toBeVisible();
    await expect(page.getByText('Static item')).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.copyFeedUrl })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.copyJsonFeedUrl })).toBeVisible();
    await expect(page.getByRole('link', { name: COPY.openInFeedReader })).toBeVisible();
    await expect(page.getByRole('button', { name: COPY.customize })).toHaveCount(0);
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toHaveCount(0);

    await page.getByRole('link', { name: COPY.createYourOwn }).click();
    await expect(page).toHaveURL(/#\/create$/);
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toBeVisible();

    await page.goto('/#/feed/missing-feed');
    await expect(page.getByText(COPY.feedNotFoundTitle)).toBeVisible();
  });

  test('creates once from a bookmarklet link, and Back returns to the form without creating again', async ({
    page,
  }) => {
    const page_url = 'https://example.com/articles';
    let posts = 0;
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
    await page.route(/\/api\/v1\/feeds$/, (route) => {
      posts += 1;
      return route.fulfill(json(feed('bookmarklet-token'), 201));
    });
    await page.route(/\/api\/v1\/feeds\/bookmarklet-token\.json$/, (route) =>
      route.fulfill(json({ items: [{ title: 'Bookmarked item', url: `${page_url}/1` }] }))
    );
    await page.addInitScript(() => localStorage.setItem('html2rss_access_token', 'token-123'));

    // Cold load: the link is the tab's first navigation, as a bookmarklet opens it.
    await page.goto(`/#/create?url=${encodeURIComponent(page_url)}`);
    await expect(page.getByText(COPY.feedReady)).toBeVisible();
    expect(posts).toBe(1);

    await page.goBack();
    await expect(page).toHaveURL(/\/#\/create$/);
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toHaveValue(page_url);
    await page.waitForTimeout(500);
    expect(posts).toBe(1);

    // Forward and Back again replay nothing either.
    await page.goForward();
    // The result route has no fresh create now, so it continues as the feed's public page.
    await expect(page).toHaveURL(/#\/feed\/api\/v1\/feeds\/bookmarklet-token$/);
    await page.goBack();
    await expect(page.getByLabel(COPY.urlLabel, { exact: true })).toHaveValue(page_url);
    await page.waitForTimeout(500);
    expect(posts).toBe(1);
  });

  test('customizes the automatic feed into a new feed, with the same frame and focus handling', async ({
    page,
  }) => {
    const created: unknown[] = [];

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
    const jsonFetches: string[] = [];
    await page.route(/\/api\/v1\/feeds\/[^/]+\.json$/, (route) => {
      jsonFetches.push(route.request().url());
      return route.fulfill(json({ items: [{ title: 'Auto item', content_text: 'Text' }] }));
    });
    await page.route(/\/api\/v1\/feeds$/, async (route) => {
      const body = route.request().postDataJSON();
      created.push(body);
      await route.fulfill(json(feed(body.filters ? 'customized-token' : 'auto-token'), 201));
    });
    let suggestCalls = 0;
    await page.route(/\/api\/v1\/feeds\/suggestions$/, (route) => {
      suggestCalls += 1;
      return route.fulfill(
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
      );
    });
    await page.route(/\/api\/v1\/strategies$/, (route) =>
      route.fulfill(json({ success: true, data: { strategies: [] }, meta: { total: 0 } }))
    );
    await page.route(/\/api\/v1\/feeds\/validate$/, (route) =>
      route.fulfill(json({ success: true, data: { report: { success: true, issues: [] } } }))
    );
    let previewCalls = 0;
    await page.route(/\/api\/v1\/feeds\/preview$/, (route) => {
      previewCalls += 1;
      return route.fulfill(
        json({
          success: true,
          data: { item_count: 1, sample_items: [{ title: 'Customized item', url: 'https://example.com/1' }] },
        })
      );
    });

    await page.goto('/');
    await page.getByLabel(COPY.urlLabel, { exact: true }).fill('https://example.com/articles');
    await page.getByRole('button', { name: COPY.createFeed }).click();
    await page.getByRole('textbox', { name: COPY.tokenTitle }).fill('a-valid-access-token');
    await page.getByRole('button', { name: COPY.saveAndContinue }).click();

    // One workspace right after Create: Copy is focused, the preview comes from feeds/preview alone.
    await expect(page.getByText(COPY.feedReady)).toBeVisible();
    const copy = page.getByRole('button', { name: COPY.copyFeedUrl });
    await expect(copy).toBeFocused();
    await expect(page.getByText('Customized item')).toBeVisible();
    expect(previewCalls).toBe(1);
    expect(jsonFetches).toEqual([]);
    expect(suggestCalls).toBe(0);
    await expect(page.getByRole('button', { name: 'Customize feed' })).toHaveCount(0);

    await expect(page.getByLabel(COPY.customizeHideTitleLabel)).toHaveCount(0);
    const customize = page.getByRole('button', { name: new RegExp(`^${COPY.customize}`) });
    await customize.click();
    const hide = page.getByLabel(COPY.customizeHideTitleLabel);
    await hide.fill('Sponsored');
    await expect(page.getByText(COPY.unsavedChanges)).toBeVisible();
    const update = page.getByRole('button', { name: COPY.updateFeedUrl });
    await expect(update).toBeEnabled();
    await update.click();

    await expect(page).toHaveURL(/#\/result\/customized-token/);
    await expect(page.locator('#feed-url')).toHaveValue(/customized-token/);
    await expect(copy).toBeFocused();
    await expect(page.getByText(COPY.feedUrlUpdated)).toBeVisible();
    await expect(page.getByText(COPY.unsavedChanges)).toHaveCount(0);
    // The saved feed closes Customize; reopening it shows the saved word as a chip.
    await customize.click();
    await expect(page.getByRole('button', { name: COPY.customizeRemoveWord('Sponsored') })).toBeVisible();

    await page.getByText(COPY.customizePickTitle).click();
    await expect.poll(() => suggestCalls).toBe(1);

    // Update replaced the superseded feed's history entry: Back leaves the workspace without landing on it.
    await page.goBack();
    await expect(page).not.toHaveURL(/auto-token/);
    expect(created.at(-1)).toEqual({
      url: 'https://example.com/articles',
      filters: { exclude: [{ field: 'title', contains: 'Sponsored' }] },
    });
  });
});
