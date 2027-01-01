/**
 * The tabs of a page (WAI-ARIA tabs): the buttons of `[role=tablist]` each show their panel. One whose button is hidden is not offered.
 * The chosen one is kept in the address (`?tab=`), so a reload and a link open it again.
 */
export function tabs(list: HTMLElement): { open: (name: string) => void } {
  const all = () => [...list.querySelectorAll<HTMLButtonElement>('[role=tab]')].filter((b) => !b.hidden);
  const panel = (b: HTMLButtonElement) => document.getElementById(b.getAttribute('aria-controls') ?? '');
  const open = (name: string) => {
    const offered = all();
    const chosen = offered.find((b) => b.dataset.tab === name) ?? offered[0];
    for (const b of list.querySelectorAll<HTMLButtonElement>('[role=tab]')) {
      const on = b === chosen;
      b.setAttribute('aria-selected', String(on));
      b.tabIndex = on ? 0 : -1;
      const p = panel(b);
      if (p) p.hidden = !on;
    }
    const url = new URL(location.href);
    if (chosen?.dataset.tab !== undefined) url.searchParams.set('tab', chosen.dataset.tab);
    history.replaceState(null, '', url.pathname + url.search);
  };
  list.addEventListener('click', (e) => {
    const b = (e.target as Element).closest<HTMLButtonElement>('[role=tab]');
    if (b) open(b.dataset.tab ?? '');
  });
  list.addEventListener('keydown', (e) => {
    const offered = all();
    const at = offered.indexOf(document.activeElement as HTMLButtonElement);
    if (at < 0 || !['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return;
    e.preventDefault();
    const to = e.key === 'Home' ? 0 : e.key === 'End' ? offered.length - 1 : at + (e.key === 'ArrowRight' ? 1 : -1);
    const next = offered[(to + offered.length) % offered.length]!;
    open(next.dataset.tab ?? '');
    next.focus();
  });
  open(new URL(location.href).searchParams.get('tab') ?? '');
  return { open };
}
