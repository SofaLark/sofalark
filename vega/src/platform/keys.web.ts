import {useEffect, useRef} from 'react';
import {Key} from './types';
const words: Record<string, Key> = {ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Enter: 'select', p: 'playpause', PageUp: 'channel_up', PageDown: 'channel_down'};
export function useKeys(f: (k: Key) => void) {
  const now = useRef(f); now.current = f;
  useEffect(() => { const h = (e: KeyboardEvent) => { const k = words[e.key]; if (k) now.current(k); }; window.addEventListener('keydown', h); return () => window.removeEventListener('keydown', h); }, []);
}
