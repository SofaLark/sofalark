import React, {useMemo, useState} from 'react';
import {FlatList, View} from 'react-native';
import {Entry, Group, Kind} from '../core/models';
import {useModel} from '../model';
import {C, Poster, Spot, T, u} from './base';
import {Go} from './go';
import {Problem} from './Home';

const yearOf = (e: Entry): number | null => { const y = parseInt((e.year ?? '').slice(0, 4), 10); return Number.isFinite(y) ? y : null; };
/** Release-year buckets offered when browsing a platform. Raise the floor (2020) over time to drop old years;
 *  newer years appear on their own as the clock moves forward. */
const recentYears = (): number[] => { const now = new Date().getFullYear(), out: number[] = []; for (let y = now; y >= 2020; y--) out.push(y); return out; };

export function GroupList({groups, chosen, choose}: {groups: Group[]; chosen: string; choose: (id: string) => void}) {
  return (
    <FlatList style={{width: u(190), flexGrow: 0}} data={groups} keyExtractor={g => g.id} extraData={chosen} showsVerticalScrollIndicator={false} initialNumToRender={14} windowSize={5} contentContainerStyle={{paddingVertical: u(14), paddingRight: u(6)}}
      renderItem={({item: g}) => <Spot onPress={() => choose(g.id)} label={g.name}><View style={{paddingVertical: u(7), paddingHorizontal: u(11), borderRadius: u(8), backgroundColor: g.id === chosen ? C.velvet : 'transparent'}}><T size={14} bold={g.id === chosen} lines={1} color={g.id === chosen ? C.white : C.quiet}>{g.name}</T></View></Spot>} />
  );
}
/** Movies or series: the groups at the left, posters beside them. */
export function Posters({kind, go}: {kind: Kind; go: Go}) {
  const m = useModel(), s = m.shelves, [chosen, setChosen] = useState(''), [year, setYear] = useState<number | null>(null), fav = m.favourites(kind);
  const choose = (id: string) => { setChosen(id); setYear(null); };
  const groups = useMemo(() => [...(fav.length ? [{id: 'favourites', name: 'Favourites', kind}] : []), {id: '', name: kind === 'movie' ? 'All movies' : 'All series', kind}, ...s.platforms[kind], ...s.groups[kind]], [s, kind, fav.length]);
  const onPlatform = useMemo(() => s.platforms[kind].some(g => g.id === chosen), [s, kind, chosen]);
  const base: Entry[] = useMemo(() => (chosen === 'favourites' ? fav : chosen ? s.byGroup.get(chosen) ?? [] : s.all(kind)), [s, kind, chosen, fav.length]);
  const years = useMemo(() => { if (!onPlatform) return [] as number[]; const have = new Set<number>(); for (const e of base) { const y = yearOf(e); if (y !== null) have.add(y); } return recentYears().filter(y => have.has(y)); }, [onPlatform, base]);
  const list = useMemo(() => (year === null ? base : base.filter(e => yearOf(e) === year)), [base, year]);
  return (
    <View style={{flex: 1, flexDirection: 'row'}}>
      <GroupList groups={groups} chosen={chosen} choose={choose} />
      <View style={{flex: 1}}>
        <Problem />
        {onPlatform && years.length > 0 && (
          <FlatList horizontal data={[null, ...years] as (number | null)[]} keyExtractor={y => String(y)} extraData={year} showsHorizontalScrollIndicator={false} style={{flexGrow: 0}} contentContainerStyle={{paddingLeft: u(6), paddingVertical: u(8), gap: u(6)}}
            renderItem={({item: y}) => { const on = year === y, lbl = y === null ? 'All' : String(y); return (
              <Spot onPress={() => setYear(y)} label={lbl}><View style={{paddingVertical: u(6), paddingHorizontal: u(14), borderRadius: u(18), backgroundColor: on ? C.velvet : C.panel}}><T size={14} bold={on} color={on ? C.white : C.quiet}>{lbl}</T></View></Spot>
            ); }} />
        )}
        <FlatList key={chosen + ':' + String(year)} data={list} numColumns={5} keyExtractor={e => e.id} showsVerticalScrollIndicator={false} initialNumToRender={15} maxToRenderPerBatch={10} windowSize={5} removeClippedSubviews={false} contentContainerStyle={{paddingVertical: u(14), paddingLeft: u(6)}}
          renderItem={({item}) => <View style={{marginBottom: u(6)}}><Poster entry={item} onRest={() => m.expect(item)} onPress={() => go.to({type: 'title', entry: item})} /></View>} />
      </View>
    </View>
  );
}
