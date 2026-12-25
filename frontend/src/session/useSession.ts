import { useMemo } from 'preact/hooks';
import type { ApiMetadataRecord } from '../api/contracts';
import type { CatalogEntry } from '../catalog';
import { selectStarterFeeds, useCatalogEntries } from '../catalog';
import { useApiMetadata } from '../hooks/useApiMetadata';
import { useAccessToken } from './accessToken';

const DEFAULT_FEED_CREATION: ApiMetadataRecord['instance']['feed_creation'] = {
  enabled: true,
  access_token_required: true,
};

/**
Closed gate outcome for attempting feed creation with an optional token.
*/
export type MayCreateResult = 'proceed' | 'needToken' | 'disabled';

/**
Deep Session: Access Token persistence + feed-creation gate from API metadata.
Does not own route transitions — App clears token and navigates on logout.
*/
export function useSession() {
  const {
    token: savedToken,
    hasToken,
    saveToken,
    clearToken,
    isLoading: tokenLoading,
    error: tokenStateError,
  } = useAccessToken();

  const {
    metadata,
    isLoading: metadataLoading,
    error: metadataError,
  } = useApiMetadata({
    token: savedToken,
    enabled: !tokenLoading,
  });

  const isLoading = tokenLoading || metadataLoading;
  const feedCreation = metadata?.instance.feed_creation ?? DEFAULT_FEED_CREATION;
  const feedCreationEnabled = feedCreation.enabled;
  // A quickstart publishes the token it accepts; it wins over a token saved for an earlier instance on this origin.
  const token = feedCreation.demo_token ?? savedToken;
  const catalog = useCatalogEntries(metadata);
  const catalogEntries = catalog.entries;
  const featuredFeeds: CatalogEntry[] = useMemo(
    () => selectStarterFeeds(catalogEntries, catalog.starters),
    [catalogEntries, catalog.starters]
  );

  const mayCreate = (accessToken?: string): MayCreateResult => {
    if (!feedCreation.enabled) return 'disabled';
    const candidate = (accessToken ?? token ?? '').trim();
    return !candidate && feedCreation.access_token_required ? 'needToken' : 'proceed';
  };

  return {
    token,
    hasToken,
    metadata,
    catalogEntries,
    featuredFeeds,
    isLoading,
    metadataError,
    tokenStateError,
    saveToken,
    clearToken,
    feedCreationEnabled,
    mayCreate,
  };
}
