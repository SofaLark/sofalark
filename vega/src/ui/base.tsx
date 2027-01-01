import React, {createContext, ReactNode, useContext, useEffect, useRef, useState} from 'react';
import {Dimensions, Image, Pressable, StyleProp, Text as RNText, TextStyle, View, ViewStyle} from 'react-native';
import {Entry, Programme} from '../core/models';
import {icons, IconName} from './icons';

/** Everything is measured for a screen 960 wide, whatever the TV says it is. */
const scale = Dimensions.get('window').width / 960;
export const u = (n: number) => Math.round(n * scale * 2) / 2;
export const C = {night: '#071A18', menu: '#061512', velvet: '#0F5F50', panel: '#0D302B', lark: '#FFC21F', beak: '#FF6A42', quiet: '#A6C8BE', white: '#FFFFFF'};

export function T({children, size = 16, bold, color = C.white, lines, style}: {children: ReactNode; size?: number; bold?: boolean; color?: string; lines?: number; style?: StyleProp<TextStyle>}) {
  return <RNText numberOfLines={lines} style={[{fontSize: u(size), lineHeight: u(size * 1.3), color, fontWeight: bold ? '700' : '400'}, style]}>{children}</RNText>;
}
export const Icon = ({name, size = 24, color = C.white}: {name: IconName; size?: number; color?: string}) => <Image source={icons[name]} style={{width: u(size), height: u(size)}} tintColor={name === 'lark' ? undefined : color} resizeMode="contain" />;

/** Remembers what had the focus on a page, to give it back when somebody returns. */
export class Place { last?: {focus(): void}; id?: string }
export const PlaceOf = createContext<Place | null>(null);

/** Something the remote can stand on: a gold ring shows where it is. */
export function Spot({children, onPress, onFocus, onLong, style, first, radius = 10, ring = true, label, testID}: {children: ReactNode | ((on: boolean) => ReactNode); onPress?: () => void; onFocus?: () => void; onLong?: () => void; style?: StyleProp<ViewStyle>; first?: boolean; radius?: number; ring?: boolean; label?: string; testID?: string}) {
  const [on, setOn] = useState(false), me = useRef<View>(null), place = useContext(PlaceOf);
  return (
    <Pressable ref={me} testID={testID} accessibilityRole="button" accessibilityLabel={label} onPress={onPress} onLongPress={onLong}
      onFocus={() => { setOn(true); if (place) place.last = me.current as unknown as {focus(): void}; onFocus?.(); }} onBlur={() => setOn(false)} {...({hasTVPreferredFocus: first} as object)}
      style={[{borderRadius: u(radius), borderWidth: u(2.5), borderColor: on && ring ? C.lark : 'transparent'}, style]}>
      {typeof children === 'function' ? children(on) : children}
    </Pressable>
  );
}
export function Button({text, icon, onPress, strong, first, style}: {text: string; icon?: IconName; onPress: () => void; strong?: boolean; first?: boolean; style?: StyleProp<ViewStyle>}) {
  return (
    <Spot onPress={onPress} first={first} radius={26} label={text} style={style}>
      {on => <View style={{flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: u(8), paddingVertical: u(9), paddingHorizontal: u(18), borderRadius: u(24), margin: u(2), backgroundColor: strong ? C.lark : on ? C.velvet : C.panel}}>
        {icon && <Icon name={icon} size={18} color={strong ? C.night : C.lark} />}<T size={15} bold color={strong ? C.night : C.white}>{text}</T>
      </View>}
    </Spot>
  );
}

/** Services send posters in a size for a big page. The same picture is there in a size that fits, a third as heavy. */
const lighter = (a: string) => (a.includes('image.tmdb.org/t/p/') ? a.replace('/w600_and_h900_bestv2/', '/w342/').replace('/original/', '/w780/') : a);
export function Picture({address, name, style, contain}: {address?: string; name: string; style: StyleProp<ViewStyle>; contain?: boolean}) {
  const [bad, setBad] = useState(false);
  useEffect(() => setBad(false), [address]);
  return (
    <View style={[{backgroundColor: C.panel, overflow: 'hidden', alignItems: 'center', justifyContent: 'center'}, style]}>
      {address && !bad ? <Image source={{uri: lighter(address)}} style={{width: contain ? '86%' : '100%', height: contain ? '80%' : '100%'}} resizeMode={contain ? 'contain' : 'cover'} onError={() => setBad(true)} />
        : <T size={13} bold color={C.quiet} lines={4} style={{textAlign: 'center', padding: u(8)}}>{name}</T>}
    </View>
  );
}
export function Poster({entry, onPress, onRest, part, width = 112, first}: {entry: Entry; onPress: () => void; onRest?: () => void; part?: number; width?: number; first?: boolean}) {
  const t = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  useEffect(() => () => clearTimeout(t.current), []);
  const live = entry.kind === 'live';
  return (
    <Spot first={first} onPress={onPress} label={entry.title} onFocus={onRest && (() => { clearTimeout(t.current); t.current = setTimeout(onRest, 500); })} style={{width: u(width + 8), marginRight: u(8), padding: u(2)}}>
      <Picture address={entry.art} name={entry.title} contain={live} style={{width: '100%', height: u(live ? width * 0.62 : width * 1.5), borderRadius: u(8)}} />
      {part !== undefined && <View style={{height: u(4), backgroundColor: '#FFFFFF40', marginTop: u(4), borderRadius: u(2)}}><View style={{height: '100%', width: `${part * 100}%`, backgroundColor: C.lark, borderRadius: u(2)}} /></View>}
      <T size={13} bold lines={1} style={{marginTop: u(4)}}>{entry.title}</T>
      {!live && <T size={11.5} color={C.quiet} lines={1}>{[entry.year, entry.rating ? entry.rating.toFixed(1) : ''].filter(Boolean).join('  ') || ' '}</T>}
    </Spot>
  );
}
export const clock = (t: number) => new Date(t * 1000).toLocaleTimeString([], {hour: 'numeric', minute: '2-digit'});
export const until = (p: Programme) => `until ${clock(p.end)}`;
export const timer = (s: number) => { const t = Math.max(0, Math.floor(s)), h = Math.floor(t / 3600), m = Math.floor(t / 60) % 60, x = String(t % 60).padStart(2, '0'); return h ? `${h}:${String(m).padStart(2, '0')}:${x}` : `${m}:${x}`; };
/** The time, looked at every half minute. */
export function useNow(): number { const [n, set] = useState(() => Math.floor(Date.now() / 1000)); useEffect(() => { const t = setInterval(() => set(Math.floor(Date.now() / 1000)), 30000); return () => clearInterval(t); }, []); return n; }
