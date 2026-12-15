import { useEffect, useState } from 'preact/hooks';
import type { FeedPreviewItem } from '../api/contracts';
import { isAbortError, loadPreviewItemsWithRetry, PREVIEW_UNAVAILABLE_MESSAGE } from '../feeds/feedsService';

export type FeedPreview =
  | { readonly status: 'idle' }
  | { readonly status: 'loading' }
  | {
      readonly status: 'ready';
      readonly items: readonly FeedPreviewItem[];
      readonly title?: string;
      readonly homePageUrl?: string;
    }
  | {
      readonly status: 'failed';
      readonly message: string;
      readonly retryable: boolean;
      /**
      The first warning's code, e.g. `PREVIEW_HTTP_404`.
      */
      readonly code?: string;
    };

/**
Every item the created feed serves, read from its JSON Feed. Fetches only while `isEnabled`.
*/
export function useFeedPreview(jsonFeedUrl: string, isEnabled: boolean) {
  const [preview, setPreview] = useState<FeedPreview>({ status: 'idle' });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (!isEnabled) return;
    const controller = new AbortController();
    setPreview({ status: 'loading' });
    const load = async () => {
      try {
        const result = await loadPreviewItemsWithRetry(jsonFeedUrl, controller.signal);
        if (controller.signal.aborted) return;
        setPreview(
          result.status === 'preview_ready'
            ? { status: 'ready', items: result.items, title: result.title, homePageUrl: result.homePageUrl }
            : {
                status: 'failed',
                message: result.warnings[0]?.message ?? PREVIEW_UNAVAILABLE_MESSAGE,
                retryable: result.warnings.some((warning) => warning.retryable),
                code: result.warnings[0]?.code,
              }
        );
      } catch (error) {
        if (isAbortError(error)) return;
        setPreview({ status: 'failed', message: PREVIEW_UNAVAILABLE_MESSAGE, retryable: true });
      }
    };
    void load();
    return () => controller.abort();
  }, [jsonFeedUrl, isEnabled, attempt]);

  return { preview, retry: () => setAttempt((count) => count + 1) };
}
