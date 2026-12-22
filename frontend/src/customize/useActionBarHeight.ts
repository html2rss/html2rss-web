import { useEffect } from 'preact/hooks';

const NARROW = '(width < 64rem)';
const PROPERTY = '--action-bar-height';

/**
While stacked (below 64rem) the action bar sticks to the viewport bottom, so the page's scroll padding must match
its real height: a save-error notice, wrapped buttons or text zoom all change it. The CSS keeps a fallback value.
*/
export function useActionBarHeight(isActive: boolean) {
  useEffect(() => {
    if (!isActive || typeof ResizeObserver === 'undefined') return;
    const bar = document.querySelector<HTMLElement>('.workbench__actions');
    if (!bar) return;
    const narrow = matchMedia(NARROW);
    const rootStyle = document.documentElement.style;
    const sync = () => {
      if (narrow.matches) rootStyle.setProperty(PROPERTY, `${bar.offsetHeight}px`);
      else rootStyle.removeProperty(PROPERTY);
    };
    sync();
    const observer = new ResizeObserver(sync);
    observer.observe(bar);
    narrow.addEventListener('change', sync);
    return () => {
      observer.disconnect();
      narrow.removeEventListener('change', sync);
      rootStyle.removeProperty(PROPERTY);
    };
  }, [isActive]);
}
