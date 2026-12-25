import { afterEach, describe, expect, it, vi } from 'vitest';
import { withViewTransition } from '../utils/viewTransition';

type StartViewTransition = (callback: () => Promise<void>) => {
  ready: Promise<void>;
  finished: Promise<void>;
};

function stubStartViewTransition(start?: StartViewTransition) {
  Object.defineProperty(document, 'startViewTransition', {
    value: start,
    configurable: true,
    writable: true,
  });
}

describe('withViewTransition', () => {
  afterEach(() => {
    // jsdom has no view transitions: deleting the stub restores that.
    Reflect.deleteProperty(document, 'startViewTransition');
  });

  it('applies the update at once when the browser has no view transitions', () => {
    const update = vi.fn();

    withViewTransition(update);

    expect(update).toHaveBeenCalledTimes(1);
  });

  it('runs the update inside startViewTransition, after the old view is captured', async () => {
    const order: string[] = [];
    let callback: (() => Promise<void>) | undefined;
    stubStartViewTransition((updateView) => {
      order.push('start');
      callback = updateView;
      return { ready: Promise.resolve(), finished: Promise.resolve() };
    });

    withViewTransition(() => {
      order.push('update');
    });

    expect(order).toEqual(['start']);
    await callback?.();
    expect(order).toEqual(['start', 'update']);
  });

  it('does not surface a skipped transition as an unhandled rejection', async () => {
    const skipped = Promise.reject(new DOMException('Skipped', 'AbortError'));
    stubStartViewTransition(() => ({ ready: skipped, finished: skipped }));
    const unhandled = vi.fn();
    process.on('unhandledRejection', unhandled);

    withViewTransition(vi.fn());
    await new Promise((resolve) => setTimeout(resolve, 10));

    process.off('unhandledRejection', unhandled);
    expect(unhandled).not.toHaveBeenCalled();
  });
});
