import {Programme} from './models';

const index = (l: Programme[], at: number) => { let lo = 0, hi = l.length; while (lo < hi) { const m = (lo + hi) >> 1; if (l[m].start <= at) lo = m + 1; else hi = m; } return lo; };
export const nowOn = (l: Programme[], at: number): Programme | undefined => { const p = l[index(l, at) - 1]; return p && p.end > at ? p : undefined; };
export const nextOn = (l: Programme[], at: number): Programme | undefined => l[index(l, at)];
export const progress = (p: Programme, at: number) => Math.min(1, Math.max(0, (at - p.start) / (p.end - p.start)));

export interface Cell { p?: Programme; start: number; end: number }
/** One row of the guide between two times, without holes: where nothing is known, a cell without a programme. */
export function cells(l: Programme[], from: number, to: number): Cell[] {
  const out: Cell[] = []; let at = from;
  for (const p of l) {
    if (p.end <= at) continue;
    if (p.start >= to) break;
    if (p.start > at + 60) out.push({start: at, end: p.start});
    const s = Math.max(at, p.start), e = Math.min(to, p.end);
    if (e > s) { out.push({p, start: s, end: e}); at = e; }
  }
  if (at < to - 60) out.push({start: at, end: to});
  return out;
}
