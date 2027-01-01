import React, {useMemo, useState} from 'react';
import {FlatList, View} from 'react-native';
import {Entry, Group, Kind} from '../core/models';
import {useModel} from '../model';
import {C, Poster, Spot, T, u} from './base';
import {Go} from './go';
import {Problem} from './Home';

export function GroupList({groups, chosen, choose}: {groups: Group[]; chosen: string; choose: (id: string) => void}) {
  return (
    <FlatList style={{width: u(190), flexGrow: 0}} data={groups} keyExtractor={g => g.id} extraData={chosen} showsVerticalScrollIndicator={false} initialNumToRender={14} windowSize={5} contentContainerStyle={{paddingVertical: u(14), paddingRight: u(6)}}
      renderItem={({item: g}) => <Spot onPress={() => choose(g.id)} label={g.name}><View style={{paddingVertical: u(7), paddingHorizontal: u(11), borderRadius: u(8), backgroundColor: g.id === chosen ? C.velvet : 'transparent'}}><T size={14} bold={g.id === chosen} lines={1} color={g.id === chosen ? C.white : C.quiet}>{g.name}</T></View></Spot>} />
  );
}
/** Movies or series: the groups at the left, posters beside them. */
export function Posters({kind, go}: {kind: Kind; go: Go}) {
  const m = useModel(), s = m.shelves, [chosen, choose] = useState(''), fav = m.favourites(kind);
  const groups = useMemo(() => [...(fav.length ? [{id: 'favourites', name: 'Favourites', kind}] : []), {id: '', name: kind === 'movie' ? 'All movies' : 'All series', kind}, ...s.platforms[kind], ...s.groups[kind]], [s, kind, fav.length]);
  const list: Entry[] = useMemo(() => (chosen === 'favourites' ? fav : chosen ? s.byGroup.get(chosen) ?? [] : s.all(kind)), [s, kind, chosen, fav.length]);
  return (
    <View style={{flex: 1, flexDirection: 'row'}}>
      <GroupList groups={groups} chosen={chosen} choose={choose} />
      <View style={{flex: 1}}>
        <Problem />
        <FlatList key={chosen} data={list} numColumns={5} keyExtractor={e => e.id} showsVerticalScrollIndicator={false} initialNumToRender={15} maxToRenderPerBatch={10} windowSize={5} removeClippedSubviews={false} contentContainerStyle={{paddingVertical: u(14), paddingLeft: u(6)}}
          renderItem={({item}) => <View style={{marginBottom: u(6)}}><Poster entry={item} onRest={() => m.expect(item)} onPress={() => go.to({type: 'title', entry: item})} /></View>} />
      </View>
    </View>
  );
}
