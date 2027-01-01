// Stands in for the TV's react-native in a browser: arrow keys move the focus, Escape is Back.
export * from 'react-native-web';
import React from 'react';
import {Pressable as P, TextInput as I} from 'react-native-web';
const held: (() => boolean)[] = [];
export const BackHandler = {addEventListener: (_: string, f: () => boolean) => { held.push(f); return {remove: () => { const i = held.indexOf(f); if (i >= 0) held.splice(i, 1); }}; }};
const first = (r: React.RefObject<any>, on?: boolean) => React.useEffect(() => { if (on) setTimeout(() => r.current?.focus(), 30); }, []);
const join = (a: React.RefObject<any>, b: any) => (n: any) => { a.current = n; if (b) b.current = n; };
export const Pressable = ({hasTVPreferredFocus: f, ref, ...p}: any) => { const r = React.useRef<any>(null); first(r, f); return <P {...p} ref={join(r, ref)} dataSet={{spot: 1}} />; };
export const TextInput = ({hasTVPreferredFocus: f, ref, ...p}: any) => { const r = React.useRef<any>(null); first(r, f); return <I {...p} ref={join(r, ref)} dataSet={{spot: 1}} />; };
window.addEventListener('keydown', e => {
  if (e.key === 'Escape') { for (let i = held.length - 1; i >= 0; i--) if (held[i]()) return; return; }
  const d = ({ArrowUp: [0, -1], ArrowDown: [0, 1], ArrowLeft: [-1, 0], ArrowRight: [1, 0]} as Record<string, number[]>)[e.key];
  if (!d) return;
  e.preventDefault();
  const at = document.activeElement?.getBoundingClientRect(); let best: HTMLElement | undefined, least = Infinity, other: HTMLElement | undefined, far = Infinity;
  if (!at || document.activeElement === document.body) { document.querySelector<HTMLElement>('[data-spot]')?.focus(); return; }
  for (const n of document.querySelectorAll<HTMLElement>('[data-spot]')) {
    const r = n.getBoundingClientRect();
    if (!r.width || n === document.activeElement) continue;
    const along = d[0] ? (d[0] > 0 ? r.left - at.right : at.left - r.right) : d[1] > 0 ? r.top - at.bottom : at.top - r.bottom;
    if (along < -6) continue;
    const gap = d[0] ? Math.max(0, r.top - at.bottom, at.top - r.bottom) : Math.max(0, r.left - at.right, at.left - r.right), mid = d[0] ? Math.abs(r.top + r.height / 2 - at.top - at.height / 2) : Math.abs(r.left + r.width / 2 - at.left - at.width / 2);
    if (d[0] && gap > 0) { const w = Math.max(0, along) + gap * 4; if (w < far) { far = w; other = n; } continue; }
    const score = Math.max(0, along) + gap * 4 + mid * 0.1;
    if (score < least) { least = score; best = n; }
  }
  best ??= other; best?.focus(); best?.scrollIntoView({block: 'nearest', inline: 'nearest'});
}, true);
