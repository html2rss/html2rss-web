import { describe, expect, it } from 'vitest';
import { decideJourney } from '../feed/decideJourney';

const emptyErrors = { url: '', form: '' };

describe('decideJourney', () => {
  it('keeps create idle when there is no creation failure', () => {
    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: false,
        route: { kind: 'create' },
        tokenError: '',
      })
    ).toEqual({ kind: 'create' });
  });

  it('projects an open Customize workspace ahead of result and create', () => {
    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: true,
        customizeUrl: 'https://example.com/a',
        route: { kind: 'create' },
        tokenError: '',
      })
    ).toEqual({ kind: 'customize', url: 'https://example.com/a' });
  });

  it('carries the feed in the result variant when tokens match', () => {
    const viewModel = decideJourney({
      feedFieldErrors: emptyErrors,
      isCreating: false,
      route: { kind: 'result', feedToken: 'token' },
      tokenError: '',
      result: {
        id: 'feed-1',
        name: 'Example',
        url: 'https://example.com',
        feed_token: 'token',
        public_url: '/feed',
        json_public_url: '/feed.json',
        created_at: '2024-01-01T00:00:00Z',
        updated_at: '2024-01-01T00:00:00Z',
      },
    });

    expect(viewModel).toMatchObject({ kind: 'result', feed: { feed_token: 'token' } });
  });

  it('does not treat a mismatched or missing result as the result kind', () => {
    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: false,
        route: { kind: 'result', feedToken: 'route-token' },
        tokenError: '',
        result: {
          id: 'feed-1',
          name: 'Example',
          url: 'https://example.com',
          feed_token: 'other-token',
          public_url: '/feed',
          json_public_url: '/feed.json',
          created_at: '2024-01-01T00:00:00Z',
          updated_at: '2024-01-01T00:00:00Z',
        },
      })
    ).toEqual({ kind: 'create' });

    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: false,
        route: { kind: 'result', feedToken: 'route-token' },
        tokenError: '',
      })
    ).toEqual({ kind: 'create' });
  });

  it('maps submitting and corrective input failures', () => {
    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: true,
        route: { kind: 'create' },
        tokenError: '',
      })
    ).toEqual({ kind: 'submitting' });

    expect(
      decideJourney({
        feedFieldErrors: { url: '', form: 'Bad url' },
        isCreating: false,
        route: { kind: 'create' },
        tokenError: '',
        creationError: {
          kind: 'input',
          code: 'INVALID_INPUT',
          retryable: false,
          nextAction: 'correct_input',
          retryAction: 'none',
          message: 'Bad url',
        },
      })
    ).toMatchObject({ kind: 'error', message: 'Bad url', errorKind: 'input' });
  });

  it('keeps token_prompt while creating on the token route', () => {
    expect(
      decideJourney({
        feedFieldErrors: emptyErrors,
        isCreating: true,
        route: { kind: 'token' },
        tokenError: '',
      })
    ).toEqual({ kind: 'token_prompt', tokenError: '' });
  });
});
