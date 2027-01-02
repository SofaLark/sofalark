import React, {useEffect, useMemo, useRef, useState} from 'react';
import {BackHandler, View} from 'react-native';
import {model, useModel} from './model';
import {C, Icon, Place, PlaceOf, Spot, T, u} from './ui/base';
import {Go, Page, Tab} from './ui/go';
import {Home} from './ui/Home';
import {Live} from './ui/Live';
import {PlayerScreen} from './ui/Player';
import {Posters} from './ui/Posters';
import {AddSource, Pro, Profiles, Screens, Search, Settings, Welcome} from './ui/Settings';
import {Show, Title} from './ui/Title';
import {UpdateRequired} from './ui/Update';
import {IconName} from './ui/icons';

const tabs: [Tab, string, IconName][] = [['home', 'Home', 'home'], ['live', 'Live', 'live'], ['movie', 'Movies', 'movie'], ['series', 'Series', 'series'], ['search', 'Search', 'search'], ['settings', 'Settings', 'settings']];

export function App() {
  const m = useModel(), [tab, setTab] = useState<Tab>('home'), [stack, setStack] = useState<{p: Page; place: Place}[]>([]), base = useRef(new Place()).current;
  const [skipWho, setSkipWho] = useState(false); // dismissed the launch "Who's watching?" until next launch
  const go: Go = useMemo(() => ({to: p => setStack(s => [...s, {p, place: new Place()}]), back: () => setStack(s => s.slice(0, -1))}), []);
  useEffect(() => { void model.start(); }, []);
  useEffect(() => { if (m.offer) { go.to({type: 'pro', why: m.offer}); m.offer = undefined; } });
  const top = stack[stack.length - 1], playing = !!m.playing, place = top?.place ?? base;
  // Coming back gives the focus to what had it.
  const depth = stack.length + (playing ? 1 : 0), before = useRef(0);
  useEffect(() => { if (depth < before.current) { const t = setTimeout(() => place.last?.focus(), 60); before.current = depth; return () => clearTimeout(t); } before.current = depth; return undefined; }, [depth]);
  useEffect(() => {
    if (playing) return undefined; // the player has its own
    const s = BackHandler.addEventListener('hardwareBackPress', () => { if (top) { go.back(); return true; } if (tab !== 'home' && m.sources.length) { setTab('home'); return true; } return false; });
    return () => s.remove();
  }, [playing, top, tab, m.sources.length]);
  if (!m.ready) return <View style={{flex: 1, backgroundColor: C.night}} />;
  if (m.update === 'required') return <UpdateRequired />;
  const hide = (on: boolean) => ({display: on ? ('none' as const) : ('flex' as const)});
  return (
    <View style={{flex: 1, backgroundColor: C.night}}>
      <PlaceOf.Provider value={base}>
        <View style={[{flex: 1}, hide(playing || !!top)]}>
          {!m.sources.length ? <Welcome go={go} /> : m.canSync && !m.profile && !skipWho ? <Profiles go={go} onSkip={() => setSkipWho(true)} /> : (
            <View style={{flex: 1, flexDirection: 'row'}}>
              <View style={{width: u(88), backgroundColor: C.menu, alignItems: 'center', paddingVertical: u(14), gap: u(4)}}>
                <Icon name="lark" size={54} />
                {tabs.map(([t, word, icon]) => <React.Fragment key={t}>{t === 'settings' && <View style={{flex: 1}} />}
                  <Spot first={t === 'home'} onPress={() => setTab(t)} label={word} radius={13}><View style={{width: u(74), alignItems: 'center', paddingVertical: u(7), borderRadius: u(11), backgroundColor: t === tab ? C.velvet : 'transparent'}}><Icon name={icon} color={t === tab ? C.lark : C.quiet} /><T size={12} bold color={t === tab ? C.white : C.quiet}>{word}</T></View></Spot></React.Fragment>)}
              </View>
              <View style={{flex: 1, paddingLeft: u(12)}}>
                {tab === 'home' && <Home go={go} />}{tab === 'live' && <Live go={go} />}{tab === 'movie' && <Posters key="m" kind="movie" go={go} />}{tab === 'series' && <Posters key="s" kind="series" go={go} />}{tab === 'search' && <Search go={go} />}{tab === 'settings' && <Settings go={go} />}
              </View>
            </View>
          )}
        </View>
      </PlaceOf.Provider>
      {stack.map(({p, place: q}, i) => <PlaceOf.Provider key={i} value={q}><View style={[{flex: 1}, hide(playing || i < stack.length - 1)]}>
        {p.type === 'title' ? <Title entry={p.entry} /> : p.type === 'show' ? <Show {...p} /> : p.type === 'add' ? <AddSource go={go} /> : p.type === 'screens' ? <Screens go={go} /> : p.type === 'profiles' ? <Profiles go={go} /> : <Pro go={go} why={p.why} />}
      </View></PlaceOf.Provider>)}
      {playing && <PlayerScreen />}
    </View>
  );
}
