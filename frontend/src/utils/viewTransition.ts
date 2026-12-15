/**
Runs a view switch inside a same-document view transition when the browser has one; otherwise applies it at
once. The old view stays on screen until `update` runs, and the callback settles after Preact has committed
(its render is a microtask), so the new view is what gets captured. Motion itself lives in main.css, where
`prefers-reduced-motion` reduces it to a crossfade.
*/
export function withViewTransition(update: () => void): void {
  const { document } = globalThis;
  if (typeof document?.startViewTransition !== 'function') {
    update();
    return;
  }

  const transition = document.startViewTransition(async () => {
    update();
    await new Promise<void>((resolve) => setTimeout(resolve, 0));
  });
  void settle(transition);
}

// A skipped or interrupted transition rejects these; the view change itself has already happened.
async function settle(transition: ViewTransition): Promise<void> {
  await Promise.allSettled([transition.ready, transition.finished]);
}
