import type { FeedPreviewItem } from '../api/contracts';

export function normalizeString(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() ? value.trim() : undefined;
}

// eslint-disable-next-line unicorn/consistent-boolean-name
export function normalizeBoolean(value: unknown, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

export const PREVIEW_SAMPLE_SIZE = 5;

export function normalizeRenderableItems(items: unknown[] | undefined): FeedPreviewItem[] {
  return Array.isArray(items)
    ? items
        .map((item) => normalizePreviewItem(item))
        .filter((item): item is FeedPreviewItem => item !== undefined)
    : [];
}

export function normalizePreviewItems(items: unknown[] | undefined): FeedPreviewItem[] {
  return normalizeRenderableItems(items).slice(0, PREVIEW_SAMPLE_SIZE);
}

export function normalizePreviewItem(value: unknown): FeedPreviewItem | undefined {
  if (!value || typeof value !== 'object') return undefined;

  const candidate = value as {
    title?: unknown;
    excerpt?: unknown;
    description?: unknown;
    content_text?: unknown;
    contentText?: unknown;
    published_label?: unknown;
    publishedLabel?: unknown;
    date_published?: unknown;
    datePublished?: unknown;
    date_modified?: unknown;
    dateModified?: unknown;
    url?: unknown;
  };

  const title = normalizeString(candidate.title);
  if (!title) return undefined;

  const url = normalizeString(candidate.url);

  return {
    title,
    excerpt:
      normalizeString(
        candidate.excerpt ?? candidate.description ?? candidate.content_text ?? candidate.contentText
      ) || '',
    publishedLabel:
      normalizeString(
        candidate.published_label ??
          candidate.publishedLabel ??
          candidate.date_published ??
          candidate.datePublished ??
          candidate.date_modified ??
          candidate.dateModified
      ) || '',
    ...(url && { url }),
  };
}
