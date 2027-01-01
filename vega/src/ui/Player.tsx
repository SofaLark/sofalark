import React, {useEffect, useRef, useState} from 'react';
import {ActivityIndicator, BackHandler, View} from 'react-native';
import {nextOn, nowOn} from '../core/guide';
import {Player as P, Key} from '../platform/types';
import {useKeys} from '../platform/keys';
import {Video} from '../platform/video';
import {useModel} from '../model';
import {Button, C, clock, Icon, Picture, Spot, T, timer, u, until, useNow} from './base';
import {IconName} from './icons';

/** With nothing on the picture: left and right skip, up and down change the channel, OK shows the buttons. */
export function PlayerScreen() {
  const m = useModel(), x = m.playing!, {entry: e, episode: ep} = x, live = e.kind === 'live', now = useNow(), id = e.id + (ep?.id ?? '');
  const p = useRef<P | null>(null), [buttons, setButtons] = useState(false), [bar, setBar] = useState(true), [touched, touch] = useState(0), [fill, setFill] = useState(false);
  const [waiting, setWaiting] = useState(true), [bad, setBad] = useState(false), [which, setWhich] = useState(0), [again, setAgain] = useState(0), [at, setAt] = useState(0), [length, setLength] = useState(0), [running, setRunning] = useState(true);
  /** Where skipping will go once the key is let go of for a moment: a server is asked once, not for every ten seconds. */
  const [goal, setGoal] = useState<number | null>(null), presses = useRef({n: 0, t: 0}), moved = useRef(Date.now()), seen = useRef(0), long = useRef(0);
  const reset = () => { setWaiting(true); setBad(false); setWhich(0); setAt(0); setLength(0); setGoal(null); setBar(true); touch(n => n + 1); seen.current = x.from; long.current = 0; moved.current = Date.now(); };
  useEffect(reset, [id]);
  useEffect(() => { if (live) m.want(e); }, [id]);
  useEffect(() => {
    let n = 0;
    const t = setInterval(() => {
      const q = p.current;
      if (q) { const a = q.at(), l = q.length(); setAt(a); setLength(l); setRunning(q.running()); if (a > 0) seen.current = a; if (l > 0) long.current = l; if (++n % 15 === 0) m.report(x, a, l); }
      // Nothing for a long time: the next address, or words.
      if (!bad && (!q || q.running()) && Date.now() - moved.current > (live ? 20000 : 45000)) failed();
    }, 1000);
    return () => { clearInterval(t); m.report(x, seen.current, long.current); };
  }, [id, bad, which, again]);
  useEffect(() => { if ((buttons || bar) && goal === null && running && !waiting) { const t = setTimeout(() => { setButtons(false); setBar(false); }, buttons ? 6000 : 4000); return () => clearTimeout(t); } return undefined; }, [buttons, bar, touched, goal, running, waiting]);
  useEffect(() => { if (goal === null) return undefined; const t = setTimeout(() => { p.current?.seek(goal); setAt(goal); setGoal(null); moved.current = Date.now(); }, 450); return () => clearTimeout(t); }, [goal]);
  useEffect(() => { const s = BackHandler.addEventListener('hardwareBackPress', () => { if (buttons) { setButtons(false); setBar(false); } else m.stop(); return true; }); return () => s.remove(); }, [buttons]);

  function failed() { moved.current = Date.now(); if (which + 1 < x.urls.length) { setWhich(which + 1); setWaiting(true); } else { setBad(true); setWaiting(false); } }
  function retry() { moved.current = Date.now(); setBad(false); setWaiting(true); setWhich(0); setAgain(n => n + 1); }
  function skip(s: number) { setBar(true); touch(n => n + 1); if (!live && p.current) setGoal(g => Math.max(0, Math.min((g ?? p.current!.at()) + s, length > 0 ? length - 2 : Infinity))); }
  function toggle(on?: boolean) { const q = p.current; if (!q) return; const go = on ?? !q.running(); if (go) { moved.current = Date.now(); q.play(); } else q.pause(); setRunning(go); setBar(true); touch(n => n + 1); }
  function show() { setButtons(true); setBar(true); touch(n => n + 1); }

  useKeys((k: Key) => {
    const t = Date.now(), c = presses.current; c.n = t - c.t < 350 ? c.n + 1 : 0; c.t = t; touch(n => n + 1);
    const far = c.n > 25 ? 60 : c.n > 8 ? 30 : 10, many = live && x.channels.length > 1;
    switch (k) { // the same whether the buttons are there or not
      case 'playpause': return toggle(); case 'play': return toggle(true); case 'pause': return toggle(false);
      case 'forward': return skip(30); case 'rewind': return skip(-30); case 'channel_up': return m.zap(-1); case 'channel_down': return m.zap(1);
      case 'next': return live ? m.zap(1) : x.queue.length ? m.next() : undefined;
    }
    if (buttons || bad) return;
    switch (k) {
      case 'left': return live ? show() : skip(-far); case 'right': return live ? show() : skip(far);
      case 'up': return many ? m.zap(-1) : show(); case 'down': return many ? m.zap(1) : show();
      case 'select': if (!live) toggle(); return show(); case 'menu': return show();
    }
  });

  const url = x.urls[which], here = goal ?? at, l = m.listed(e), on = nowOn(l, now), next = nextOn(l, now), last = live ? m.lastChannel() : undefined;
  return (
    <View style={{flex: 1, backgroundColor: '#000'}}>
      {url && !bad && <Video key={id + which + '/' + again} url={url} from={again || which ? seen.current : x.from} fill={fill} onPlayer={q => { p.current = q; }}
        told={{ready: () => setWaiting(false), moving: () => { moved.current = Date.now(); setWaiting(false); }, waiting: () => setWaiting(true), failed, ended: () => { if (live) retry(); else { m.report(x, length, length); m.next(); } }}} />}
      {waiting && !bad && <View style={{position: 'absolute', left: 0, right: 0, top: 0, bottom: 0, alignItems: 'center', justifyContent: 'center'}}><ActivityIndicator size="large" color={C.lark} /></View>}
      {(bar || buttons) && !bad && <View style={{position: 'absolute', left: 0, right: 0, bottom: 0, paddingHorizontal: u(48), paddingTop: u(18), paddingBottom: u(24), backgroundColor: '#000000B8', gap: u(9)}}>
        <View style={{flexDirection: 'row', alignItems: 'center'}}>
          {live && <Picture address={e.art} name={String(e.number ?? '')} contain style={{width: u(72), height: u(48), marginRight: u(14), borderRadius: u(6)}} />}
          <View style={{flex: 1}}>
            <T size={22} bold lines={1}>{e.title}</T>
            {live ? <>{on && <T size={15} lines={1}>{`${on.title}, ${until(on)}`}</T>}{next && <T size={13} color={C.quiet} lines={1}>{`${clock(next.start)} ${next.title}`}</T>}</> : ep && <T size={14} color={C.quiet} lines={1}>{`Season ${ep.season}, episode ${ep.number}: ${ep.title}`}</T>}
          </View>
          {live && <View style={{flexDirection: 'row', alignItems: 'center', gap: u(8)}}><View style={{width: u(9), height: u(9), borderRadius: u(5), backgroundColor: C.beak}} /><T bold>Live</T></View>}
        </View>
        {!live && <View style={{flexDirection: 'row', alignItems: 'center', gap: u(12)}}>
          <T size={14} color={goal === null ? C.white : C.lark}>{timer(here)}</T>
          <View style={{flex: 1, height: u(goal === null ? 5 : 8), borderRadius: u(4), backgroundColor: '#FFFFFF40', overflow: 'hidden'}}><View style={{height: '100%', width: `${length > 0 ? Math.min(100, (here / length) * 100) : 0}%`, backgroundColor: C.lark}} /></View>
          <T size={14}>{length > 0 ? '-' + timer(length - here) : ''}</T>
        </View>}
        {buttons && <View style={{flexDirection: 'row', gap: u(12), marginTop: u(2)}}>
          <Round first strong icon={running ? 'pause' : 'play'} name={running ? 'Pause' : 'Play'} tap={() => toggle()} />
          {live && x.channels.length > 1 && <><Round icon="previous" name="Previous channel" tap={() => m.zap(-1)} /><Round icon="next" name="Next channel" tap={() => m.zap(1)} /></>}
          {last && <Round icon="last" name="Last channel" tap={() => m.play(last)} />}
          {live && <Round icon={m.isFavourite(e) ? 'hearted' : 'heart'} name="Favourite" tap={() => m.favourite(e)} />}
          {!live && <><Round icon="back10" name="10 seconds back" tap={() => skip(-10)} /><Round icon="ahead10" name="10 seconds ahead" tap={() => skip(10)} />{x.queue.length > 0 && <Round icon="next" name="Next episode" tap={() => m.next()} />}</>}
          <Round icon="fill" name={fill ? 'Whole picture' : 'Fill the screen'} tap={() => setFill(!fill)} />
        </View>}
      </View>}
      {bad && <View style={{position: 'absolute', left: 0, right: 0, top: 0, bottom: 0, alignItems: 'center', justifyContent: 'center'}}><View style={{width: u(480), backgroundColor: C.panel, borderRadius: u(18), padding: u(26), gap: u(14), alignItems: 'center'}}>
        <T size={19} bold style={{textAlign: 'center'}}>{e.title}</T>
        <T color={C.quiet} style={{textAlign: 'center'}}>{/\.m3u8(\?|$)/.test(url ?? '') ? "This Fire TV can't play this kind of stream yet." : live ? "This channel isn't sending a picture right now, or this Fire TV can't play it." : "The server isn't sending this video, or this Fire TV can't play it."}</T>
        <View style={{flexDirection: 'row', gap: u(10)}}><Button first strong text="Try again" onPress={retry} />{live && x.channels.length > 1 && <Button text="Next channel" onPress={() => m.zap(1)} />}<Button text="Back" onPress={() => m.stop()} /></View>
      </View></View>}
    </View>
  );
}
const Round = ({icon, name, tap, strong, first}: {icon: IconName; name: string; tap: () => void; strong?: boolean; first?: boolean}) => (
  <Spot first={first} onPress={tap} label={name} radius={30}><View style={{width: u(48), height: u(48), margin: u(2), borderRadius: u(24), backgroundColor: strong ? C.lark : '#FFFFFF2A', alignItems: 'center', justifyContent: 'center'}}><Icon name={icon} color={strong ? C.night : C.white} /></View></Spot>
);
