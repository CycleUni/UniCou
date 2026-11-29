/**
 * Small inline-SVG charts for the statistics page. Each chart shows ONE measure (small multiples instead of a legend
 * or a second axis), in the accent ink; text stays in the text colours. Every point has a hit target wider than the
 * mark with a native tooltip, and every chart has a table view (<details>) so nothing depends on seeing the line.
 */
import { numLocale, t } from './i18n';
import { h } from './ui';

const NS = 'http://www.w3.org/2000/svg';

function svg<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number> = {}, ...children: (Node | string)[]): SVGElementTagNameMap[K] {
  const el = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
  for (const c of children) el.append(c);
  return el;
}

export interface Point {
  label: string;
  value: number;
}

const fmt = (n: number) => n.toLocaleString(numLocale);

/** A round axis maximum (1, 2, 5 × 10^k) at or above `max`. */
function niceMax(max: number): number {
  if (max <= 0) return 1;
  const p = 10 ** Math.floor(Math.log10(max));
  for (const m of [1, 2, 5, 10]) if (m * p >= max) return m * p;
  return 10 * p;
}

/** Shorten YYYY-MM-DD to M/D for the axis; keep HH:00 and YYYY-MM as they are. */
const short = (label: string) => (/^\d{4}-\d{2}-\d{2}$/.test(label) ? `${Number(label.slice(5, 7))}/${Number(label.slice(8))}` : label);

function tableView(points: Point[], unit: string): HTMLElement {
  return h(
    'details',
    { class: 'chart-table' },
    h('summary', {}, t('表格檢視')),
    h(
      'div',
      { class: 'table-wrap' },
      h(
        'table',
        {},
        h('thead', {}, h('tr', {}, h('th', {}, t('時間')), h('th', {}, unit))),
        h('tbody', {}, ...points.map((p) => h('tr', {}, h('td', {}, p.label), h('td', {}, fmt(p.value))))),
      ),
    ),
  );
}

/**
 * Line (bars=false) or column chart of one series. `title` names the measure (no legend: one series); the
 * newest value is labelled at the right end.
 */
export function chart(title: string, points: Point[], opts: { bars?: boolean; unit?: string; total?: string } = {}): HTMLElement {
  // A small viewBox, so the 12–13px text stays readable when the card is ~400px wide.
  const W = 400;
  const H = 170;
  const pad = { l: 34, r: 10, t: 16, b: 24 };
  const iw = W - pad.l - pad.r;
  const ih = H - pad.t - pad.b;
  const max = niceMax(Math.max(0, ...points.map((p) => p.value)));
  const n = Math.max(1, points.length);
  const step = iw / n;
  const x = (i: number) => pad.l + step * i + step / 2;
  const y = (v: number) => pad.t + ih - (v / max) * ih;

  const root = svg('svg', { viewBox: `0 0 ${W} ${H}`, class: 'chart', role: 'img', 'aria-label': t('{title}，共 {n} 個時間點', { title, n: points.length }) });
  // Recessive grid: baseline + mid + top, labels in muted ink.
  for (const g of [0, max / 2, max]) {
    root.append(
      svg('line', { x1: pad.l, x2: W - pad.r, y1: y(g), y2: y(g), class: g === 0 ? 'axis' : 'grid' }),
      svg('text', { x: pad.l - 6, y: y(g) + 4, 'text-anchor': 'end', class: 'tick' }, fmt(g)),
    );
  }
  // At most ~7 axis labels, always including the last.
  const every = Math.max(1, Math.ceil(n / 5));
  points.forEach((p, i) => {
    if (i % every === 0 || i === n - 1) {
      if (i !== n - 1 && n - 1 - i < every) return;
      root.append(svg('text', { x: x(i), y: H - 6, 'text-anchor': 'middle', class: 'tick' }, short(p.label)));
    }
  });

  if (opts.bars) {
    const bw = Math.max(2, Math.min(28, step - 2));
    points.forEach((p, i) => {
      const top = y(p.value);
      const hgt = pad.t + ih - top;
      if (hgt <= 0) return;
      const r = Math.min(4, bw / 2, hgt);
      // Rounded data end, square at the baseline.
      const x0 = x(i) - bw / 2;
      const d = `M${x0},${pad.t + ih} V${top + r} Q${x0},${top} ${x0 + r},${top} H${x0 + bw - r} Q${x0 + bw},${top} ${x0 + bw},${top + r} V${pad.t + ih} Z`;
      root.append(svg('path', { d, class: 'bar' }));
    });
  } else if (points.length > 0) {
    const d = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.value).toFixed(1)}`).join(' ');
    root.append(svg('path', { d, class: 'line' }));
    const last = points[points.length - 1];
    if (last) root.append(svg('circle', { cx: x(n - 1), cy: y(last.value), r: 4, class: 'dot' }));
  }
  const last = points[points.length - 1];
  if (last) root.append(svg('text', { x: Math.min(x(n - 1), W - pad.r), y: Math.max(y(last.value) - 8, 10), 'text-anchor': 'end', class: 'val' }, fmt(last.value)));

  // Hover: a full-height hit column per point with a tooltip.
  points.forEach((p, i) => {
    root.append(
      svg('rect', { x: pad.l + step * i, y: pad.t, width: step, height: ih, class: 'hit', tabindex: 0 }, svg('title', {}, t('{label}：{value}{unit}', { label: p.label, value: fmt(p.value), unit: opts.unit ?? '' }))),
    );
  });

  return h(
    'figure',
    { class: 'card chart-card' },
    h('figcaption', {}, h('span', { class: 'chart-title' }, title), opts.total ? h('span', { class: 'chart-total' }, opts.total) : null),
    root,
    tableView(points, title),
  );
}

/** Cohort retention table: one row per cohort, one cell per later semester; shade = share retained (single hue). */
export function cohortTable(columns: string[], rows: { label: string; size: number; retained: number[]; rates: (number | null)[] }[]): HTMLElement {
  const pct = (r: number | null) => (r === null ? '—' : `${Math.round(r * 100)}%`);
  return h(
    'div',
    { class: 'table-wrap' },
    h(
      'table',
      { class: 'cohorts' },
      h('thead', {}, h('tr', {}, h('th', {}, t('首次使用學期')), h('th', {}, t('人數')), ...columns.map((c) => h('th', {}, c)))),
      h(
        'tbody',
        {},
        ...rows.map((r) =>
          h(
            'tr',
            {},
            h('td', {}, r.label),
            h('td', {}, fmt(r.size)),
            ...columns.map((_, k) => {
              const rate = r.rates[k];
              if (rate === undefined) return h('td', { class: 'na' }, '');
              const cell = h('td', { class: 'heat', title: t('{retained} / {size} 人', { retained: fmt(r.retained[k] ?? 0), size: fmt(r.size) }) }, pct(rate));
              cell.style.setProperty('--heat', String(rate ?? 0));
              return cell;
            }),
          ),
        ),
      ),
    ),
  );
}
