import type { CreatedPreview, FeedPreviewItem } from '../api/contracts';

const EXCERPT_LIMIT = 240;

export function normalizeString(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() ? value.trim() : undefined;
}

// eslint-disable-next-line unicorn/consistent-boolean-name
export function normalizeBoolean(value: unknown, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

export function normalizeRenderableItems(items: unknown[] | undefined): FeedPreviewItem[] {
  return Array.isArray(items)
    ? items
        .map((item) => normalizePreviewItem(item))
        .filter((item): item is FeedPreviewItem => item !== undefined)
    : [];
}

export function normalizePreviewItem(value: unknown): FeedPreviewItem | undefined {
  if (!value || typeof value !== 'object') return undefined;

  const candidate = value as {
    title?: unknown;
    published_label?: unknown;
    publishedLabel?: unknown;
    date_published?: unknown;
    datePublished?: unknown;
    date_modified?: unknown;
    dateModified?: unknown;
    url?: unknown;
    summary?: unknown;
    content_text?: unknown;
  };

  const title = normalizeString(candidate.title);
  if (!title) return undefined;

  const url = normalizeString(candidate.url);
  const excerpt = normalizeString(candidate.summary ?? candidate.content_text)?.slice(0, EXCERPT_LIMIT);

  return {
    title,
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
    ...(excerpt && { excerpt }),
  };
}

/**
The items a plain create already extracted, as the JSON Feed would list them; undefined when the preview is absent
or cut short (a feed over its 100 items), so the page reads the feed instead.
*/
export function createdPreviewItems(preview: CreatedPreview | undefined): FeedPreviewItem[] | undefined {
  if (!preview || preview.sample_items.length < preview.item_count) return undefined;

  return normalizeRenderableItems(
    preview.sample_items.map((item) => ({
      title: item.title,
      url: item.url,
      date_published: item.published_at,
      content_text: item.excerpt,
    }))
  );
}
