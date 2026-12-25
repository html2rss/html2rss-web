import type { CreateFeedResponses, GetApiMetadataResponses } from './generated';

/**
What creating a feed already extracted, as the API sends it: the feed's items, and with Customize on its quality
checks, so the result page needs no preview request of its own.
*/
export type CreatedPreview = CreateFeedResponses[201]['data']['preview'];

export interface FeedRecord {
  id: string;
  name: string;
  url: string;
  feed_token: string;
  public_url: string;
  json_public_url: string;
  created_at: string;
  updated_at: string;
  /**
  The extraction that created the feed; absent on feeds read back and on feeds created with Customize options,
  whose preview the Customize workspace already holds.
  */
  preview?: CreatedPreview;
}

export type FeedPreviewStatus = 'preview_ready' | 'preview_failed';
export type FeedRetryAction = 'alternate' | 'primary' | 'none';
export type FeedNextAction = 'enter_token' | 'correct_input' | 'retry' | 'wait' | 'none';
export type FeedErrorKind = 'auth' | 'input' | 'network' | 'server' | 'client';

export type FeedCreationErrorCode =
  | 'EXTRACTION_EMPTY'
  | 'BLOCKED_SURFACE'
  | 'SCRAPER_UNAVAILABLE'
  | 'SCRAPER_UNCONFIGURED'
  | 'UPSTREAM_ERROR'
  | 'UPSTREAM_UNREACHABLE'
  | 'FETCH_LIMIT_EXCEEDED'
  | 'UNRESOLVABLE_HOST'
  | 'UNAUTHORIZED'
  | 'BAD_REQUEST'
  | 'FORBIDDEN'
  | 'TOO_MANY_REQUESTS'
  | 'SERVICE_UNAVAILABLE'
  | 'GATEWAY_TIMEOUT'
  | 'INTERNAL_SERVER_ERROR'
  | 'INVALID_RESPONSE'
  | 'NETWORK_ERROR'
  | 'UNKNOWN_ERROR'
  | (string & {});

export interface FeedPreviewItem {
  title: string;
  publishedLabel: string;
  url?: string;
  /**
  The feed's own summary, when the JSON Feed serves one.
  */
  excerpt?: string;
}

export interface FeedPreviewWarning {
  code: FeedCreationErrorCode;
  message: string;
  retryable: boolean;
  nextAction: FeedNextAction;
}

export interface FeedCreationError {
  kind: FeedErrorKind;
  code: FeedCreationErrorCode;
  retryable: boolean;
  nextAction: FeedNextAction;
  retryAction: FeedRetryAction;
  message: string;
  status?: number;
}

/**
`GET /api/v1` payload; `instance.customize` is present only for an authenticated caller or with a demo token.
*/
export type ApiMetadataRecord = GetApiMetadataResponses[200]['data'];
