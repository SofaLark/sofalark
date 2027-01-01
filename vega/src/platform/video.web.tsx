// Only for looking at the app in a browser.
import React, {useEffect, useRef} from 'react';
import {Player, Told} from './types';

export function Video({url, from, fill, told, onPlayer}: {url: string; from: number; fill: boolean; told: Told; onPlayer: (p: Player | null) => void}) {
  const v = useRef<HTMLVideoElement>(null), tell = useRef(told);
  tell.current = told;
  useEffect(() => {
    const p = v.current!; p.muted = true; p.src = url; p.currentTime = from; p.play().catch(() => {});
    onPlayer({play: () => void p.play(), pause: () => p.pause(), seek: t => { p.currentTime = t; }, at: () => p.currentTime, length: () => (Number.isFinite(p.duration) ? p.duration : 0), running: () => !p.paused, close: () => {}});
    return () => { onPlayer(null); p.removeAttribute('src'); p.load(); };
  }, [url]);
  return <video ref={v} style={{position: 'absolute', width: '100%', height: '100%', objectFit: fill ? 'cover' : 'contain'}} onPlaying={() => tell.current.ready()} onTimeUpdate={() => tell.current.moving()} onWaiting={() => tell.current.waiting()} onEnded={() => tell.current.ended()} onError={() => tell.current.failed('web')} />;
}
