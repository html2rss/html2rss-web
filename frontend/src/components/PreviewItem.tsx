interface PreviewItemProperties {
  title: string;
  url?: string;
  excerpt?: string;
  publishedLabel?: string;
}

const ISO_DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const ISO_DATE_TIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$/i;
// The feed output writes a post dated only by day as midnight UTC; the label cannot tell it from a real midnight.
const UTC_MIDNIGHT = /^\d{4}-\d{2}-\d{2}[T ]00:00(:00(\.0+)?)?(Z|[+-]00:?00)$/i;

/**
The one date display for every screen: the day, no time. A date without a time (a bare date, or midnight UTC)
keeps its own calendar day in every zone; a real instant shows the day it falls on in the reader's zone. The exact
value stays in `dateTime`. A post truly published at 00:00 UTC is shown as that UTC day, which west of UTC may
differ from the reader's local day.
*/
export function formatPublished(
  label: string,
  locale?: string,
  timeZone?: string
): { text: string; dateTime?: string } {
  const isDateOnly = ISO_DATE_ONLY.test(label) || UTC_MIDNIGHT.test(label);
  if (!isDateOnly && !ISO_DATE_TIME.test(label)) return { text: label };

  const parsed = new Date(label);
  if (Number.isNaN(parsed.getTime())) return { text: label };

  const text = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    ...(isDateOnly ? { timeZone: 'UTC' } : timeZone && { timeZone }),
  }).format(parsed);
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
