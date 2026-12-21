interface PreviewItemProperties {
  title: string;
  url?: string;
  excerpt?: string;
  publishedLabel?: string;
}

const ISO_DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const ISO_DATE_TIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$/i;
// The feed output writes a post dated only by day as midnight (UTC, or the feed's configured offset); the label
// cannot tell it from a real midnight.
const MIDNIGHT = /^\d{4}-\d{2}-\d{2}[T ]00:00(:00(\.0+)?)?(Z|[+-]\d{2}:?\d{2})$/i;

/**
The one date display for every screen: the day, no time. A date without a time (a bare date, or midnight UTC)
keeps its own calendar day in every zone; a real instant shows the day it falls on in the reader's zone. The exact
value stays in `dateTime`. A post truly published at midnight in the label's own offset is shown as that day, which
for a reader in another zone may differ from their local day.
*/
export function formatPublished(
  label: string,
  locale?: string,
  timeZone?: string
): { text: string; dateTime?: string } {
  const isDateOnly = ISO_DATE_ONLY.test(label) || MIDNIGHT.test(label);
  if (!isDateOnly && !ISO_DATE_TIME.test(label)) return { text: label };

  const parsed = new Date(label);
  if (Number.isNaN(parsed.getTime())) return { text: label };
  // The calendar day written in the label, formatted as itself in UTC.
  const day = isDateOnly ? new Date(`${label.slice(0, 10)}T00:00:00Z`) : parsed;

  const text = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    ...(isDateOnly ? { timeZone: 'UTC' } : timeZone && { timeZone }),
  }).format(day);
  return { text, dateTime: label };
}

/**
One preview row: title (a link when the item has one), a muted excerpt when the feed serves one, and the date.
*/
export function PreviewItem({ title, url, excerpt, publishedLabel }: PreviewItemProperties) {
  const published = publishedLabel ? formatPublished(publishedLabel) : undefined;

  return (
    <div class="ui-item__row">
      <h3 class="ui-item__title">
        {url ? (
          <a href={url} target="_blank" rel="noopener noreferrer">
            {title}
          </a>
        ) : (
          title
        )}
      </h3>
      {excerpt && <p class="ui-item__excerpt">{excerpt}</p>}
      {published &&
        (published.dateTime ? (
          <time class="ui-item__stamp" dateTime={published.dateTime}>
            {published.text}
          </time>
        ) : (
          <span class="ui-item__stamp">{published.text}</span>
        ))}
    </div>
  );
}
