import { useEffect, useState } from 'preact/hooks';
import type { ApiMetadataRecord } from '../api/contracts';
import { COPY } from '../journey/copy';

interface ApiMetadataState {
  metadata?: ApiMetadataRecord;
  isLoading: boolean;
  error?: string;
}

interface ApiMetadataPayload {
  success?: boolean;
  data?: unknown;
}

interface UseApiMetadataOptions {
  /**
  Access token; capabilities such as Customize are published only to an authenticated caller.
  */
  token?: string;
  /**
  False while the token is still loading, so a token holder never fetches as a guest first.
  */
  enabled?: boolean;
}

export function useApiMetadata({ token, enabled = true }: UseApiMetadataOptions = {}) {
  const [state, setState] = useState<ApiMetadataState>({
    isLoading: true,
  });
  const authToken = token?.trim() ?? '';

  useEffect(() => {
    if (!enabled) return;
    let isCancelled = false;

    const load = async () => {
      // A refetch after a token change keeps the current metadata, so the app never drops back to loading.
      setState((previous) => ({ ...previous, isLoading: previous.metadata === undefined, error: undefined }));

      try {
        const headers: Record<string, string> = { Accept: 'application/json' };
        if (authToken) headers.Authorization = `Bearer ${authToken}`;
        const response = await fetch('/api/v1', { headers });
        const payload = await parseMetadataPayload(response);
        const metadata = payload.data as ApiMetadataRecord | undefined;

        if (!response.ok || !payload.success || !metadata?.instance) {
          throw new Error(COPY.instanceUnavailable);
        }
        if (isCancelled) return;

        setState({
          metadata,
          isLoading: false,
        });
      } catch (error) {
        if (isCancelled) return;

        // A failed refetch keeps the metadata already shown; only a failed first load is an error.
        setState((previous) =>
          previous.metadata
            ? { ...previous, isLoading: false }
            : {
                isLoading: false,
                error: error instanceof Error ? error.message : COPY.instanceUnavailable,
              }
        );
      }
    };

    load();
    return () => {
      isCancelled = true;
    };
  }, [enabled, authToken]);

  return state;
}

async function parseMetadataPayload(response: Response): Promise<ApiMetadataPayload> {
  const body = await response.text();
  if (!body.trim()) return {};

  try {
    return JSON.parse(body) as ApiMetadataPayload;
  } catch {
    return {};
  }
}
