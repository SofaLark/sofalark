import React, {useEffect, useRef, useState} from 'react';
import {StyleSheet, View} from 'react-native';
import {KeplerVideoView, VideoPlayer} from '@amazon-devices/react-native-w3cmedia';
import {Player, Told} from './types';

/** The TV's own player. It takes plain streams, .mkv and .mp4 by their address. */
export function Video({url, from, fill, told, onPlayer}: {url: string; from: number; fill: boolean; told: Told; onPlayer: (p: Player | null) => void}) {
  const [v, setV] = useState<VideoPlayer | null>(null), tell = useRef(told);
  tell.current = told;
  useEffect(() => {
    let gone = false, began = false, last = -1, still = 0;
    const p = new VideoPlayer(), safely = <T,>(f: () => T, or: T): T => { try { return f(); } catch { return or; } };
    const on: [string, () => void][] = [
      ['ended', () => tell.current.ended()], ['waiting', () => tell.current.waiting()],
      ['error', () => tell.current.failed(String(safely(() => p.error?.code, undefined) ?? 'unknown'))],
    ];
    // Not every event comes for a plain address: whether it moves is looked at.
    const look = setInterval(() => {
      const t = safely(() => p.currentTime, 0);
      if (t > 0 && t !== last) {
        if (!began) { began = true; if (from > 1) safely(() => { p.currentTime = from; }, undefined); tell.current.ready(); }
        last = t; still = 0; tell.current.moving();
      } else if (!safely(() => p.paused, true) && ++still === 4) tell.current.waiting();
    }, 500);
    const made = p.initialize().then(() => {
      if (gone) return;
      for (const [n, f] of on) p.addEventListener(n, f);
      p.autoplay = true; p.src = url; setV(p); p.play();
      onPlayer({
        play: () => safely(() => p.play(), undefined), pause: () => safely(() => p.pause(), undefined), seek: t => safely(() => { p.currentTime = t; }, undefined),
        at: () => safely(() => p.currentTime, 0), length: () => { const d = safely(() => p.duration, 0); return Number.isFinite(d) && d > 0 ? d : 0; }, running: () => !safely(() => p.paused, true), close: () => {},
      });
    }).catch(() => { if (!gone) tell.current.failed('start'); });
    return () => {
      gone = true; clearInterval(look); onPlayer(null);
      made.finally(() => { for (const [n, f] of on) safely(() => p.removeEventListener(n, f), undefined); safely(() => p.pause(), undefined); p.deinitialize().catch(() => {}); });
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [url]);
  return <View style={StyleSheet.absoluteFill}>{v && <KeplerVideoView videoPlayer={v} showControls={false} showCaptions={false} scalingmode={fill ? 'fill' : 'fit'} />}</View>;
}
