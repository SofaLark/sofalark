import React, {memo, useEffect, useMemo, useState} from 'react';
import {FlatList, View} from 'react-native';
import {cells} from '../core/guide';
import {Entry, Programme} from '../core/models';
import {useModel} from '../model';
import {Button, C, clock, Picture, Spot, T, u, useNow} from './base';
import {Go} from './go';
import {GroupList} from './Posters';
import {Problem} from './Home';

const SPAN = 2 * 3600, HALF = 1800, NAME = 150, WIDE = 506;

/** Channels with what is on beside them. Without Pro: what is on now and next. */
export function Live({go}: {go: Go}) {
  const m = useModel(), s = m.shelves, now = useNow(), [chosen, choose] = useState(''), [later, setLater] = useState(0), fav = m.favourites('live');
  const groups = useMemo(() => [...(fav.length ? [{id: 'favourites', name: 'Favourites', kind: 'live' as const}] : []), {id: '', name: 'All channels', kind: 'live' as const}, ...s.groups.live], [s, fav.length]);
  const list = useMemo(() => (chosen === 'favourites' ? fav : chosen ? s.byGroup.get(chosen) ?? [] : s.all('live')), [s, chosen, fav.length]);
  const from = now - (now % HALF) + later * HALF, most = m.pro ? 46 : 0;
  return (
    <View style={{flex: 1, flexDirection: 'row'}}>
      <GroupList groups={groups} chosen={chosen} choose={id => { choose(id); setLater(0); }} />
      <View style={{flex: 1}}>
        <Problem />
        {list.length > 0 && <View style={{flexDirection: 'row', alignItems: 'center', height: u(44), marginTop: u(8)}}>
          <View style={{width: u(NAME + 6), flexDirection: 'row'}}>{later > 0 ? <Button text="Now" onPress={() => setLater(0)} /> : <T size={15} bold style={{paddingLeft: u(10)}}>{new Date(from * 1000).toLocaleDateString([], {weekday: 'short', day: 'numeric', month: 'short'})}</T>}</View>
          {[0, 1, 2, 3].map(i => <T key={i} size={13} color={C.quiet} style={{width: u(WIDE / 4)}}>{clock(from + i * HALF)}</T>)}
        </View>}
        <FlatList key={chosen} data={list} extraData={[now, later, m.stamp()]} keyExtractor={e => e.id} showsVerticalScrollIndicator={false} initialNumToRender={9} windowSize={4} removeClippedSubviews={false} getItemLayout={(_, i) => ({length: u(52), offset: u(52) * i, index: i})}
          renderItem={({item}) => <Line e={item} list={m.listed(item)} known={m.knows(item)} now={now} from={from} favourite={m.isFavourite(item)} want={() => m.want(item)} play={() => m.play(item, undefined, undefined, {channels: list})} open={p => go.to({type: 'show', entry: item, programme: p, channels: list})}
            edge={by => setLater(x => Math.min(most, Math.max(0, x + by)))} more={later < most} pro={m.pro} />} />
        {!m.pro && list.length > 0 && <View style={{position: 'absolute', right: u(20), bottom: u(14)}}><Button text="The whole TV guide, with Pro" icon="star" onPress={() => go.to({type: 'pro'})} /></View>}
      </View>
    </View>
  );
}
const Line = memo(function Line({e, list, known, now, from, favourite, want, play, open, edge, more, pro}: {e: Entry; list: Programme[]; known: boolean; now: number; from: number; favourite: boolean; want: () => void; play: () => void; open: (p: Programme) => void; edge: (by: number) => void; more: boolean; pro: boolean}) {
  useEffect(() => { const t = setTimeout(want, 350); return () => clearTimeout(t); }, [e.id]);
  const row = cells(pro ? list : list.filter(p => p.end > now).slice(0, 2), from, from + SPAN);
  return (
    <View style={{flexDirection: 'row', height: u(52)}}>
      <Spot onPress={play} label={e.title} style={{width: u(NAME)}} radius={8}>
        <View style={{flex: 1, flexDirection: 'row', alignItems: 'center', gap: u(8), paddingHorizontal: u(6), backgroundColor: C.panel, borderRadius: u(6)}}>
          <Picture address={e.art} name="" contain style={{width: u(38), height: u(28), borderRadius: u(4)}} />
          <T size={12.5} bold lines={2} color={favourite ? C.lark : C.white} style={{flex: 1, lineHeight: u(15)}}>{e.title}</T>
        </View>
      </Spot>
      {row.map((c, i) => {
        const on = !!c.p && c.start <= now && c.end > now, width = ((c.end - c.start) / SPAN) * WIDE;
        return (
          <Spot key={c.start} radius={8} style={{width: u(width)}} label={c.p?.title ?? 'No information'} onPress={() => (c.p ? open(c.p) : play())}
            onFocus={i === row.length - 1 && more && row.length > 1 ? () => edge(1) : undefined}>
            <View style={{flex: 1, justifyContent: 'center', paddingHorizontal: u(8), borderRadius: u(6), backgroundColor: on ? C.velvet : '#0A2521', overflow: 'hidden'}}>
              <T size={13} bold={on} lines={1} color={c.p ? C.white : C.quiet}>{c.p?.title ?? (!known ? 'Getting the guide…' : list.length ? '' : 'No channel information')}</T>
              {c.p && width > 60 && <T size={11} color={C.quiet} lines={1}>{clock(c.p.start)}</T>}
            </View>
          </Spot>
        );
      })}
    </View>
  );
}, (a, b) => a.e === b.e && a.list === b.list && a.known === b.known && a.now === b.now && a.from === b.from && a.favourite === b.favourite && a.more === b.more && a.pro === b.pro);
