import { compactUrl } from '../customize/customizeModel';

interface PreviewItemProperties {
  title: string;
  url?: string;
  publishedLabel?: string;
}

const ISO_DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const ISO_DATE_TIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$/i;

export function formatPublished(
  label: string,
  locale?: string,
  timeZone?: string
): { text: string; dateTime?: string } {
  const isDateOnly = ISO_DATE_ONLY.test(label);
  if (!isDateOnly && !ISO_DATE_TIME.test(label)) return { text: label };

  const parsed = new Date(label);
  if (Number.isNaN(parsed.getTime())) return { text: label };

  // A date-only label has no instant: render its calendar day, not a shifted local one.
  const text = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    ...(isDateOnly ? { timeZone: 'UTC' } : { timeStyle: 'short' as const, ...(timeZone && { timeZone }) }),
  }).format(parsed);
  return { text, dateTime: label };
}

// Compact two-line row: the title clamped to one line (full text in `title`), then host+path and date.
export function PreviewItem({ title, url, publishedLabel }: PreviewItemProperties) {
  const published = publishedLabel ? formatPublished(publishedLabel) : undefined;
  const source = url ? compactUrl(url) : undefined;

  return (
    <>
      <h2 class={url ? 'ui-item__title' : 'ui-item__title ui-item__clamp'} title={url ? undefined : title}>
        {url ? (
          <a class="ui-item__clamp" href={url} target="_blank" rel="noopener noreferrer" title={title}>
            {title}
          </a>
        ) : (
          title
        )}
      </h2>
      {(source || published) && (
        <p class="ui-item__source">
          {source && <span class="ui-item__source-url">{source}</span>}
          {published &&
            (published.dateTime ? (
              <time dateTime={published.dateTime}>{published.text}</time>
            ) : (
              <span>{published.text}</span>
            ))}
        </p>
      )}
    </>
  );
}
