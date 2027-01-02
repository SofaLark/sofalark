import React, {useEffect} from 'react';
import {ActivityIndicator, FlatList, ScrollView, View} from 'react-native';
import {Entry, Kind} from '../core/models';
import {share} from '../core/history';
import {useModel} from '../model';
import {Button, C, Poster, T, u} from './base';
import {Go} from './go';

export function Row({title, entries, go, part, tap, first}: {title: string; entries: Entry[]; go: Go; part?: (e: Entry) => number | undefined; tap?: (e: Entry) => void; first?: boolean}) {
  const m = useModel();
  if (!entries.length) return null;
  return (
    <View style={{marginBottom: u(14)}}>
      <T size={18} bold style={{marginLeft: u(6), marginBottom: u(6)}}>{title}</T>
      <FlatList horizontal data={entries} keyExtractor={e => e.id} showsHorizontalScrollIndicator={false} initialNumToRender={8} windowSize={5}
        renderItem={({item, index}) => <Poster entry={item} first={first && index === 0} part={part?.(item)} onRest={item.kind === 'series' ? () => m.expect(item) : undefined} onPress={() => (tap ? tap(item) : open(item))} />} />
    </View>
  );
  function open(e: Entry) { if (e.kind === 'live') m.play(e, undefined, undefined, {channels: entries}); else go.to({type: 'title', entry: e}); }
}
export function Problem() {
  const m = useModel();
  if (m.problem) return <View style={{padding: u(24), gap: u(14), alignItems: 'flex-start'}}><T size={17} color={C.quiet} style={{maxWidth: u(560)}}>{m.problem}</T><Button text="Try again" icon="refresh" strong onPress={() => m.refresh()} /></View>;
  return m.loading && m.shelves.isEmpty ? <View style={{padding: u(40), alignItems: 'center', gap: u(12)}}><ActivityIndicator size="large" color={C.lark} /><T color={C.quiet}>Getting your list…</T></View> : null;
}
export function Home({go}: {go: Go}) {
  const m = useModel(), w = m.watching(), s = m.shelves, new_ = (k: Kind) => s.newest[k];
  useEffect(() => { if (!m.loading) for (const x of w.slice(0, 3)) m.expect(x.entry); }, [m.loading, w.slice(0, 3).map(x => x.entry.id).join()]);
  const rows: [string, Entry[]][] = [['Favourites', m.favourites()], ['Recent channels', m.recent()], ['New movies', new_('movie')], ['New series', new_('series')]];
  if (!rows.some(r => r[1].length) && !w.length) rows.push(['Movies', s.all('movie').slice(0, 20)], ['Series', s.all('series').slice(0, 20)], ['Channels', s.all('live').slice(0, 20)]);
  return (
    <ScrollView showsVerticalScrollIndicator={false} contentContainerStyle={{paddingTop: u(14), paddingBottom: u(30)}}>
      {!!m.activeProfileName && <T size={22} bold style={{marginLeft: u(6), marginBottom: u(10)}}>{`Welcome, ${m.activeProfileName}`}</T>}
      <Problem />
      <Row title="Continue watching" go={go} entries={w.map(x => x.entry)} part={e => { const x = w.find(y => y.entry.id === e.id); return x && share(x); }} tap={e => { const x = w.find(y => y.entry.id === e.id); if (x) void m.resume(x); }} />
      {rows.map(([t, l]) => <Row key={t} title={t} entries={l} go={go} />)}
    </ScrollView>
  );
}
