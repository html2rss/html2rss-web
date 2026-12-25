import type { FeedCreationError, FeedRecord } from '../api/contracts';
import type { AppRoute } from '../routes/appRoute';

/**
Closed UI journey kinds owned by Feed Flow.
*/
export type AppViewModel =
  | { kind: 'create' }
  | { kind: 'customize'; url: string }
  | { kind: 'submitting' }
  | { kind: 'token_prompt'; tokenError: string; error?: FeedCreationError }
  | { kind: 'result'; feed: FeedRecord }
  | { kind: 'public_feed'; path: string }
  | {
      kind: 'error';
      message: string;
      error?: FeedCreationError;
      errorKind?: FeedCreationError['kind'];
    };

/**
Pure projection of journey kind from Feed Flow state.
Does not navigate — Feed Flow owns navigate + this projection together.
Auth → token_prompt is driven by route/tokenError after Feed Flow navigates.
*/
export function decideJourney({
  creationError,
  feedFieldErrors,
  isCreating,
  customizeUrl,
  route,
  tokenError,
  result,
}: {
  creationError?: FeedCreationError;
  feedFieldErrors: { url: string; form: string };
  isCreating: boolean;
  /**
  Page being customized before any feed exists (the automatic feed came out empty).
  */
  customizeUrl?: string;
  route: AppRoute;
  tokenError: string;
  result?: FeedRecord;
}): AppViewModel {
  if (customizeUrl) return { kind: 'customize', url: customizeUrl };

  if (result && route.kind === 'result' && result.feed_token === route.feedToken) {
    return { kind: 'result', feed: result };
  }

  // A result route without its fresh create (cold load, refresh) is the public page of that feed.
  if (route.kind === 'feed') return { kind: 'public_feed', path: route.path };
  if (route.kind === 'result') return { kind: 'public_feed', path: tokenFeedPath(route.feedToken) };

  // Token prompt: URL adapter kind and/or in-field token error after Feed Flow navigates.
  if (tokenError || route.kind === 'token') {
    return { kind: 'token_prompt', tokenError, error: creationError };
  }

  if (isCreating) return { kind: 'submitting' };

  if (feedFieldErrors.url || feedFieldErrors.form || creationError?.nextAction === 'correct_input') {
    return {
      kind: 'error',
      message: creationError?.message || feedFieldErrors.form,
      error: creationError,
      errorKind: creationError?.kind,
    };
  }

  if (creationError) {
    return {
      kind: 'error',
      message: creationError.message,
      error: creationError,
      errorKind: creationError.kind,
    };
  }

  return { kind: 'create' };
}

/**
URL path of a token feed's RSS, without the leading slash.
*/
export function tokenFeedPath(feedToken: string): string {
  return `api/v1/feeds/${feedToken}`;
}
