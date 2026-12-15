import { describe, it, expect, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/preact';
import { http, HttpResponse, delay } from 'msw';
import { server, buildFeedResponse } from './mocks/server';
import { App } from '../components/App';
import { COPY } from '../journey/copy';

const PAGE_URL = 'https://example.com/articles';
const FEED_TOKEN = 'token-gated-feed';

function stubCreateApi(delayMs = 0) {
  const creates = { count: 0 };
  server.use(
    // Like the server: Customize is published only to an authenticated caller.
    http.get('/api/v1', ({ request }) =>
      HttpResponse.json({
        success: true,
        data: {
          api: { name: 'html2rss-web API', description: '', openapi_url: '/openapi.yaml' },
          instance: {
            feed_creation: { enabled: true, access_token_required: true },
            catalog: { enabled: true, url: '/api/v1/configs' },
            ...(request.headers.get('authorization') && { customize: { enabled: true } }),
          },
        },
      })
    ),
    http.post('/api/v1/feeds', async ({ request }) => {
      creates.count += 1;
      const body = (await request.json()) as { url: string };
      expect(request.headers.get('authorization')).toBe('Bearer valid-token');
      if (delayMs) await delay(delayMs);
      return HttpResponse.json(
        buildFeedResponse({
          url: body.url,
          feed_token: FEED_TOKEN,
          public_url: `/api/v1/feeds/${FEED_TOKEN}`,
          json_public_url: `/api/v1/feeds/${FEED_TOKEN}.json`,
        }),
        { status: 201 }
      );
    }),
    http.get(`/api/v1/feeds/${FEED_TOKEN}.json`, () => HttpResponse.json({ items: [] }))
  );
  return creates;
}

async function submitToken() {
  const tokenInput = await screen.findByPlaceholderText(COPY.tokenPlaceholder);
  expect(location.hash).toMatch(/^#\/token\?url=/);
  fireEvent.input(tokenInput, { target: { value: 'valid-token' } });
  fireEvent.click(screen.getByRole('button', { name: COPY.saveAndContinue }));
}

async function expectWorkspace() {
  const copyButton = await screen.findByRole('button', { name: COPY.copyFeedUrl }, { timeout: 3000 });
  expect(location.hash).toBe(`#/result/${FEED_TOKEN}`);
  expect((screen.getByLabelText(COPY.feedUrl) as HTMLInputElement).value).toContain(FEED_TOKEN);
  expect(screen.queryByLabelText(COPY.urlLabel)).not.toBeInTheDocument();
  await waitFor(() => expect(document.activeElement).toBe(copyButton));
}

describe('App token-gated create', () => {
  beforeEach(() => {
    localStorage.clear();
    sessionStorage.clear();
  });

  it.each([0, 1500])('shows the workspace after entering a token (create delay %ims)', async (delayMs) => {
    history.replaceState({}, '', 'http://localhost:3000/#/create');
    stubCreateApi(delayMs);
    render(<App />);

    fireEvent.input(await screen.findByLabelText(COPY.urlLabel), { target: { value: PAGE_URL } });
    fireEvent.click(screen.getByRole('button', { name: COPY.createFeed }));
    await submitToken();

    await expectWorkspace();
  });

  it('shows the workspace for a bookmarklet create link after entering a token', async () => {
    history.replaceState({}, '', `http://localhost:3000/#/create?url=${encodeURIComponent(PAGE_URL)}`);
    stubCreateApi(500);
    render(<App />);

    await submitToken();

    await expectWorkspace();
  });

  it('ignores a repeat Enter in the token field while the create is in flight', async () => {
    history.replaceState({}, '', `http://localhost:3000/#/create?url=${encodeURIComponent(PAGE_URL)}`);
    const creates = stubCreateApi(500);
    render(<App />);

    const tokenInput = await screen.findByPlaceholderText(COPY.tokenPlaceholder);
    fireEvent.input(tokenInput, { target: { value: 'valid-token' } });
    fireEvent.keyDown(tokenInput, { key: 'Enter' });
    await screen.findByRole('button', { name: COPY.creating });
    fireEvent.keyDown(tokenInput, { key: 'Enter' });

    await expectWorkspace();
    expect(creates.count).toBe(1);
  });
  it('creates once through Back, Cancel and a resubmit after a tokenless bookmarklet link', async () => {
    history.replaceState({}, '', `http://localhost:3000/#/create?url=${encodeURIComponent(PAGE_URL)}`);
    const creates = stubCreateApi();
    render(<App />);

    // The link is consumed as it is read; the token prompt carries the page instead.
    await screen.findByPlaceholderText(COPY.tokenPlaceholder);
    fireEvent.click(screen.getByRole('button', { name: COPY.back }));
    const field = await screen.findByLabelText(COPY.urlLabel);
    expect(location.hash).toBe('#/create');
    expect(field).toHaveValue(PAGE_URL);

    fireEvent.click(screen.getByRole('button', { name: COPY.createFeed }));
    await submitToken();
    await expectWorkspace();
    expect(creates.count).toBe(1);

    // Back walks every entry this journey pushed; none of them creates again.
    for (let step = 0; step < 3; step += 1) {
      history.back();
      await new Promise((resolve) => setTimeout(resolve, 50));
    }
    expect(await screen.findByLabelText(COPY.urlLabel)).toHaveValue(PAGE_URL);
    await new Promise((resolve) => setTimeout(resolve, 200));
    expect(creates.count).toBe(1);
  });
});
