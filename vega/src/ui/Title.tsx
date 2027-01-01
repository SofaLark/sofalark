import React, {useEffect, useState} from 'react';
import {ActivityIndicator, FlatList, Image, ScrollView, View} from 'react-native';
import {Details, Entry, Episode, Programme, seasons} from '../core/models';
import {keyOf} from '../core/history';
import {useModel} from '../model';
import {Button, C, clock, Picture, Spot, T, timer, u} from './base';

const mins = (s?: number) => (s ? (s >= 3600 ? `${Math.floor(s / 3600)} h ${Math.round((s % 3600) / 60)} min` : `${Math.round(s / 60)} min`) : '');
export function Title({entry: e}: {entry: Entry}) {
  const m = useModel(), [d, setD] = useState<Details | null | undefined>(null), [season, setSeason] = useState<number>(), source = m.current?.id ?? '';
  const ask = () => { let on = true; setD(null); void m.details(e).then(x => { if (on) setD(x); }); return () => { on = false; }; };
  useEffect(ask, [e.id]);
  const series = e.kind === 'series', all = d ? seasons(d) : [], w = m.history.watched.find(x => x.source === source && x.entry.id === e.id);
  const s = season ?? w?.episode?.season ?? all[0], list = d?.episodes.filter(x => x.season === s).sort((a, b) => a.number - b.number) ?? [], at = m.history.places[keyOf(source, e.id)] ?? 0;
  const facts = [d?.year ?? e.year, mins(d?.seconds), (d?.rating ?? e.rating) ? `${(d?.rating ?? e.rating)!.toFixed(1)} of 10` : '', d?.genre].filter(Boolean).join('   ');
  const first = list[0];
  return (
    <View style={{flex: 1}}>
      {!!(d?.backdrop) && <Image source={{uri: d.backdrop.replace('/original/', '/w1280/')}} style={{position: 'absolute', right: 0, top: 0, width: '70%', height: '70%', opacity: 0.28}} resizeMode="cover" />}
      <View style={{flexDirection: 'row', padding: u(34), gap: u(26), flex: 1}}>
        {!series && <Picture address={e.art} name={e.title} style={{width: u(210), height: u(315), borderRadius: u(12)}} />}
        <View style={{width: series ? u(390) : undefined, flex: series ? undefined : 1}}>
          <T size={28} bold lines={2}>{e.title}</T>
          {!!facts && <T size={14} color={C.quiet} lines={2} style={{marginTop: u(6)}}>{facts}</T>}
          <View style={{flexDirection: 'row', flexWrap: 'wrap', marginVertical: u(14), gap: u(8)}}>
            {series ? (w ? <Button first strong icon="play" text="Continue" onPress={() => void m.resume(w)} /> : first && d ? <Button first strong icon="play" text="Play" onPress={() => m.play(e, first, d)} /> : null)
              : <Button first strong icon="play" text={at > 60 ? `Resume at ${timer(at)}` : 'Play'} onPress={() => m.play(e)} />}
            {!series && at > 60 && <Button icon="refresh" text="From the start" onPress={() => m.play(e, undefined, undefined, {fromStart: true})} />}
            <Button icon={m.isFavourite(e) ? 'hearted' : 'heart'} text={m.isFavourite(e) ? 'Favourite' : 'Add to favourites'} onPress={() => m.favourite(e)} first={series && !w && !first} />
          </View>
          <ScrollView showsVerticalScrollIndicator={false} style={{flex: 1}}>
            {!!d?.plot && <T size={15} lines={series ? 9 : 7}>{d.plot}</T>}
            {!!(d?.cast ?? e.cast) && <T size={13} color={C.quiet} lines={3} style={{marginTop: u(10)}}>With {d?.cast ?? e.cast}</T>}
            {!!d?.director && <T size={13} color={C.quiet} lines={1} style={{marginTop: u(4)}}>Directed by {d.director}</T>}
          </ScrollView>
        </View>
        {series && <View style={{flex: 1}}>
          {d === null && <View style={{padding: u(40), alignItems: 'center'}}><ActivityIndicator size="large" color={C.lark} /></View>}
          {d === undefined && <View style={{gap: u(12), alignItems: 'flex-start'}}><T color={C.quiet}>The server didn't answer. Its episodes can't be shown right now.</T><Button text="Try again" icon="refresh" strong first onPress={() => void ask()} /></View>}
          {d && !d.episodes.length && <T color={C.quiet}>This series has no episodes yet.</T>}
          {all.length > 1 && <FlatList horizontal data={all} style={{flexGrow: 0, marginBottom: u(8)}} keyExtractor={String} showsHorizontalScrollIndicator={false} renderItem={({item}) => <Spot onPress={() => setSeason(item)} radius={20} label={`Season ${item}`}><View style={{paddingVertical: u(6), paddingHorizontal: u(14), borderRadius: u(18), backgroundColor: item === s ? C.velvet : C.panel}}><T size={14} bold>{item ? `Season ${item}` : 'Specials'}</T></View></Spot>} />}
          <FlatList key={s} data={list} keyExtractor={x => x.id} showsVerticalScrollIndicator={false} initialNumToRender={8} renderItem={({item}) => <Line x={item} at={m.history.places[keyOf(source, item.id)] ?? 0} play={() => m.play(e, item, d!)} />} />
        </View>}
      </View>
    </View>
  );
}
function Line({x, at, play}: {x: Episode; at: number; play: () => void}) {
  return (
    <Spot onPress={play} label={x.title}>
      <View style={{flexDirection: 'row', gap: u(12), padding: u(7), alignItems: 'center'}}>
        <Picture address={x.art} name={String(x.number)} style={{width: u(104), height: u(58), borderRadius: u(7)}} />
        <View style={{flex: 1}}>
          <T size={14.5} bold lines={1}>{`${x.number}. ${x.title}`}</T>
          {!!x.plot && <T size={12} color={C.quiet} lines={2}>{x.plot}</T>}
          {at > 60 && x.seconds ? <View style={{height: u(4), marginTop: u(4), backgroundColor: '#FFFFFF40', borderRadius: 2}}><View style={{height: '100%', width: `${Math.min(100, (at / x.seconds) * 100)}%`, backgroundColor: C.lark}} /></View> : <T size={12} color={C.quiet}>{at > 60 ? `Stopped at ${timer(at)}` : mins(x.seconds)}</T>}
        </View>
      </View>
    </Spot>
  );
}
/** A programme of the guide. */
export function Show({entry, programme: p, channels}: {entry: Entry; programme: Programme; channels: Entry[]}) {
  const m = useModel();
  return (
    <View style={{flex: 1, padding: u(50), justifyContent: 'center'}}>
      <View style={{flexDirection: 'row', alignItems: 'center', gap: u(12)}}><Picture address={entry.art} name="" contain style={{width: u(70), height: u(46), borderRadius: u(6)}} /><T size={17} bold color={C.quiet}>{entry.title}</T></View>
      <T size={30} bold lines={2} style={{marginTop: u(12)}}>{p.title}</T>
      <T size={15} color={C.quiet} style={{marginTop: u(4)}}>{`${new Date(p.start * 1000).toLocaleDateString([], {weekday: 'long'})}, ${clock(p.start)} to ${clock(p.end)}`}</T>
      {!!p.text && <T size={16} lines={7} style={{marginTop: u(12), maxWidth: u(700)}}>{p.text}</T>}
      <View style={{flexDirection: 'row', gap: u(8), marginTop: u(20)}}><Button first strong icon="play" text="Watch this channel" onPress={() => m.play(entry, undefined, undefined, {channels})} /><Button icon={m.isFavourite(entry) ? 'hearted' : 'heart'} text={m.isFavourite(entry) ? 'Favourite' : 'Add to favourites'} onPress={() => m.favourite(entry)} /></View>
    </View>
  );
}
