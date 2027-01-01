/** Services send numbers as words, words as numbers, and leave things out. */
export const str = (v: unknown): string | undefined => {
  if (typeof v === 'string') { const s = v.trim(); return s && s !== 'null' ? s : undefined; }
  return typeof v === 'number' || typeof v === 'boolean' ? String(v) : undefined;
};
export const num = (v: unknown): number | undefined => { const s = str(v); if (s === undefined) return undefined; const n = Number(s); return Number.isFinite(n) ? n : undefined; };
export const int = (v: unknown): number | undefined => { const n = num(v); return n === undefined || Math.abs(n) > 1e15 ? undefined : Math.trunc(n); };
export const web = (v: unknown): string | undefined => { const s = str(v); return s && /^https?:\/\//.test(s) ? s : undefined; };
export const obj = (v: unknown): Record<string, unknown> | undefined => (v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : undefined);
/** A list, also when it comes as {"0": …, "1": …}. */
export const list = (v: unknown): Record<string, unknown>[] =>
  (Array.isArray(v) ? v : obj(v) ? Object.values(v as object) : []).filter(x => obj(x)) as Record<string, unknown>[];

const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
/** Titles in guides come packed this way. What isn't packed stays as it is. */
export function unpacked(v: unknown): string | undefined {
  const s = str(v);
  if (!s) return undefined;
  const t = s.replace(/=+$/, '');
  if (t.length % 4 === 1 || !/^[A-Za-z0-9+/]+$/.test(t)) return s;
  const b: number[] = []; let w = 0, n = 0;
  for (const c of t) { w = (w << 6) | A.indexOf(c); n += 6; if (n >= 8) { n -= 8; b.push((w >> n) & 255); } }
  return utf8(b)?.trim() || undefined;
}
function utf8(b: number[]): string | undefined {
  let o = '';
  for (let i = 0; i < b.length;) {
    const c = b[i++], more = c < 128 ? 0 : c >> 5 === 6 ? 1 : c >> 4 === 14 ? 2 : c >> 3 === 30 ? 3 : -1;
    if (more < 0 || i + more > b.length) return undefined;
    let p = more === 0 ? c : c & (63 >> more);
    for (let k = 0; k < more; k++) p = (p << 6) | (b[i++] & 63);
    o += String.fromCodePoint(p);
  }
  return o;
}

export const clean = (s: string) => s.replace(/\s+/g, ' ').trim();
/** Small letters without accents. */
export function fold(s: string): string {
  const l = s.toLowerCase();
  // eslint-disable-next-line no-control-regex
  return /^[\x00-\x7f]*$/.test(l) ? l : l.normalize('NFKD').replace(/[\u0300-\u036f]/g, '');
}
