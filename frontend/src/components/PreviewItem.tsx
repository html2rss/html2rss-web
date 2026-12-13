interface PreviewItemProperties {
  title: string;
  excerpt?: string;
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

export function PreviewItem({ title, excerpt, url, publishedLabel }: PreviewItemProperties) {
  const published = publishedLabel ? formatPublished(publishedLabel) : undefined;

  return (
    <>
      {published && (
        <p class="ui-item__meta">
          {published.dateTime ? <time dateTime={published.dateTime}>{published.text}</time> : published.text}
        </p>
      )}
      <h2 class="ui-item__title">
        {url ? (
          <a href={url} target="_blank" rel="noopener noreferrer">
            {title}
          </a>
        ) : (
          title
        )}
      </h2>
      {title && excerpt && <p class="ui-item__excerpt">{excerpt}</p>}
    </>
  );
}
