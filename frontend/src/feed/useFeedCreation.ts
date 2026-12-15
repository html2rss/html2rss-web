import { useEffect, useRef, useState } from 'preact/hooks';
import type { FeedCreationError, FeedRecord } from '../api/contracts';
import type { CustomizeFeedOptions } from '../customize';
import { normalizeFeedCreationError, requestFeedCreation } from '../feeds/feedsService';
import { withViewTransition } from '../utils/viewTransition';

interface CreationState {
  isCreating: boolean;
  result?: FeedRecord;
  error?: FeedCreationError;
}

/**
Feed creation IO only. Callers must pass an already-expanded http(s) URL
from `expandCreateUrl` — this module does not re-normalize or validate emptiness.
The created feed's preview is the workspace's job, so creating never fetches the feed itself.
*/
export function useFeedCreation() {
  const requestIdReference = useRef(0);
  const [state, setState] = useState<CreationState>({ isCreating: false });

  useEffect(
    () => () => {
      requestIdReference.current += 1;
    },
    []
  );

  /**
  `onCreated` runs in the same tick that commits the new feed, so a route change it makes renders
  together with the feed instead of one frame later. Both land inside one view transition.
  */
  async function createFeed(
    normalizedUrl: string,
    token: string,
    customizeOptions?: CustomizeFeedOptions,
    onCreated?: (feed: FeedRecord) => void
  ) {
    const requestId = requestIdReference.current + 1;
    requestIdReference.current = requestId;
    setState((previous) => ({ ...previous, isCreating: true, error: undefined }));

    try {
      const feed = await requestFeedCreation(normalizedUrl, token, customizeOptions);
      if (requestIdReference.current === requestId) {
        withViewTransition(() => {
          onCreated?.(feed);
          setState((previous) => ({ ...previous, isCreating: false, error: undefined, result: feed }));
        });
      }
      return feed;
    } catch (error) {
      const structuredError = normalizeFeedCreationError(error);
      setState((previous) => ({ ...previous, isCreating: false, error: structuredError }));
      throw structuredError;
    }
  }

  const clearResult = () => {
    globalThis.document?.body?.scrollIntoView({ behavior: 'smooth', block: 'start' });
    requestIdReference.current += 1;
    setState((previous) => ({ ...previous, isCreating: false, result: undefined }));
  };

  const clearError = () => {
    setState((previous) => ({ ...previous, error: undefined }));
  };

  return {
    isCreating: state.isCreating,
    result: state.result,
    error: state.error,
    createFeed,
    clearError,
    clearResult,
  };
}
