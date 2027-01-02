import React, {useEffect, useRef, useState} from 'react';
import {ActivityIndicator, ScrollView, TextInput, View} from 'react-native';
import {EPISODES, MOVIES} from '../core/free';
import {Entry} from '../core/models';
import {useModel} from '../model';
import {Button, C, Spot, T, u} from './base';
import {Go} from './go';
import {Row} from './Home';
import {IconName} from './icons';
import {version} from '../../package.json';

export function Field({hint, value, change, secret, numbers, first}: {hint: string; value: string; change: (s: string) => void; secret?: boolean; numbers?: boolean; first?: boolean}) {
  const [on, setOn] = useState(false), box = useRef<TextInput>(null);
  return <TextInput ref={box} value={value} onChangeText={change} placeholder={hint} accessibilityLabel={hint} placeholderTextColor="#7FA59B" secureTextEntry={secret} keyboardType={numbers ? 'number-pad' : 'default'} autoCapitalize="none" autoCorrect={false} onFocus={() => setOn(true)} onBlur={() => setOn(false)} {...({hasTVPreferredFocus: first} as object)}
    style={{height: u(44), fontSize: u(16), color: C.white, backgroundColor: C.panel, borderRadius: u(10), borderWidth: u(2.5), borderColor: on ? C.lark : 'transparent', paddingHorizontal: u(14)}} />;
}
const Card = ({title, text, icon, on, tap, first}: {title: string; text?: string; icon?: IconName; on?: boolean; tap: () => void; first?: boolean}) => (
  <Spot first={first} onPress={tap} label={title}><View style={{backgroundColor: on ? C.velvet : C.panel, borderRadius: u(9), padding: u(13)}}><T size={16} bold lines={1}>{title}</T>{!!text && <T size={13} color={C.quiet} lines={3}>{text}</T>}</View></Spot>
);
const Head = ({children}: {children: string}) => <T size={14} bold color={C.quiet} style={{marginTop: u(16), marginBottom: u(4), marginLeft: u(6)}}>{children}</T>;

export function Settings({go}: {go: Go}) {
  const m = useModel(), [sure, setSure] = useState<string>();
  return (
    <ScrollView showsVerticalScrollIndicator={false} contentContainerStyle={{width: u(600), paddingVertical: u(14), paddingLeft: u(10), paddingBottom: u(40)}}>
      <Head>Sofalark Pro</Head>
      <Card title={m.pro ? 'Sofalark Pro is on' : 'Get Sofalark Pro'} text={m.signIn ? `Signed in as ${m.signIn.email}` : m.pro ? 'Thank you!' : 'Every movie and series, and the whole TV guide. Bought it already? Sign in here.'} tap={() => go.to({type: 'pro'})} />
      {m.mayAddScreens && <View style={{marginTop: u(4)}}><Card title="Add additional screens" text={m.signIn ? `${m.signIn.used} of ${m.signIn.limit} devices in use` : 'Use Pro on more than 5 devices'} tap={() => go.to({type: 'screens'})} /></View>}
      {m.canSync && <><Head>Who's watching</Head><Card title={m.profile ? (m.profiles.find(p => p.id === m.profile)?.name ?? 'Profiles') : "Choose who's watching"} text="A profile keeps each person's favourites and place, synced across devices" tap={() => go.to({type: 'profiles'})} /></>}
      <Head>Sources</Head>
      {m.sources.map(s => (
        <View key={s.id} style={{flexDirection: 'row'}}>
          <View style={{flex: 1}}><Card title={s.name} text={s.id === m.current?.id ? 'In use' : 'OK: use this source'} on={s.id === m.current?.id} tap={() => m.choose(s)} /></View>
          <Button icon="trash" text={sure === s.id ? 'Really remove?' : 'Remove'} onPress={() => { if (sure === s.id) { m.remove(s); setSure(undefined); } else setSure(s.id); }} style={{alignSelf: 'center', marginLeft: u(6)}} />
        </View>
      ))}
      <Card title="Add a source" text="A playlist link, or a server with a username and password" tap={() => go.to({type: 'add'})} />
      <Card title="Load channels and movies again" text={m.loading ? 'Loading…' : undefined} tap={() => m.refresh()} />
      <Head>About</Head>
      <T size={13} color={C.quiet} style={{marginHorizontal: u(6), marginBottom: u(8)}}>{`Sofalark ${version} plays channels and videos from sources you add yourself. It comes with no channels, playlists or subscriptions. Help: support@sofalark.com. Privacy: sofalark.com/privacy`}</T>
      <T size={12} color={C.quiet} style={{marginHorizontal: u(6)}}>Which platform a title was made for comes from Wikidata. Sofalark isn't connected to these platforms. Big Buck Bunny, Sintel, Tears of Steel and Elephants Dream are open films by the Blender Foundation, under the Creative Commons Attribution licence.</T>
    </ScrollView>
  );
}
export function Profiles({onSkip}: {go: Go; onSkip?: () => void}) {
  const m = useModel(), [name, setName] = useState(''), [busy, setBusy] = useState(false);
  useEffect(() => { void m.loadProfiles(); }, []);
  const add = async () => { const n = name.trim(); if (!n || busy) return; setBusy(true); await m.createProfile(n); setName(''); setBusy(false); };
  return (
    <ScrollView contentContainerStyle={{width: u(600), alignSelf: 'center', paddingVertical: u(24), gap: u(9)}} showsVerticalScrollIndicator={false}>
      <T size={26} bold>Who's watching</T>
      {!!onSkip && <Button text="Not now" onPress={onSkip} style={{alignSelf: 'flex-start'}} />}
      <T size={14} color={C.quiet} style={{marginBottom: u(8)}}>Each profile keeps its own favourites and place in what you're watching, synced across your devices. Pick yours, so no one writes over anyone else.</T>
      {m.profiles.map((p, i) => (
        <View key={p.id} style={{flexDirection: 'row'}}>
          <View style={{flex: 1}}><Card first={i === 0} title={p.name} text={p.id === m.profile ? 'Chosen' : 'Use this profile'} on={p.id === m.profile} tap={() => m.chooseProfile(p.id)} /></View>
          <Button icon="trash" text="Remove" onPress={() => void m.removeProfile(p.id)} style={{alignSelf: 'center', marginLeft: u(6)}} />
        </View>
      ))}
      {m.profiles.length === 0 && <T size={14} color={C.quiet}>No profiles yet.</T>}
      {m.profiles.length < 8 && (
        <View style={{flexDirection: 'row', gap: u(8), marginTop: u(8)}}>
          <View style={{flex: 1}}><Field hint="New profile name" value={name} change={setName} first={m.profiles.length === 0} /></View>
          <Button icon="add" text="Add" onPress={add} />
        </View>
      )}
    </ScrollView>
  );
}
export function Welcome({go}: {go: Go}) {
  const m = useModel();
  return (
    <View style={{flex: 1, justifyContent: 'center', paddingHorizontal: u(90)}}>
      <T size={38} bold>Welcome to Sofalark</T>
      <T size={18} color={C.quiet} style={{marginVertical: u(14), maxWidth: u(620)}}>Your own channels, movies and series on the big screen. Add the playlist or server you already have, or try the app with a few free films.</T>
      <View style={{flexDirection: 'row', gap: u(10)}}><Button first strong icon="add" text="Add a source" onPress={() => go.to({type: 'add'})} /><Button icon="play" text="Try the free films" onPress={() => m.addDemo()} /></View>
    </View>
  );
}
export function AddSource({go}: {go: Go}) {
  const m = useModel(), [service, setService] = useState(true), [name, setName] = useState(''), [address, setAddress] = useState(''), [user, setUser] = useState(''), [password, setPassword] = useState(''), [busy, setBusy] = useState(false), [bad, setBad] = useState<string>();
  const add = async () => { if (busy) return; setBusy(true); setBad(undefined); try { await m.add(name, address, service ? user : '', service ? password : ''); go.back(); } catch (e) { setBad((e as Error).message); setBusy(false); } };
  return (
    <ScrollView contentContainerStyle={{width: u(560), alignSelf: 'center', paddingVertical: u(24), gap: u(9)}} showsVerticalScrollIndicator={false}>
      <T size={26} bold>Add a source</T>
      <View style={{flexDirection: 'row', gap: u(8)}}>{[true, false].map(s => <Spot key={String(s)} first={s} radius={22} onPress={() => setService(s)} label={s ? 'Server and login' : 'Playlist link'}><View style={{paddingVertical: u(8), paddingHorizontal: u(18), borderRadius: u(20), backgroundColor: s === service ? C.velvet : C.panel}}><T size={15} bold>{s ? 'Server and login' : 'Playlist link'}</T></View></Spot>)}</View>
      <Field hint={service ? 'Server address' : 'Playlist address (M3U)'} value={address} change={setAddress} />
      {service && <><Field hint="Username" value={user} change={setUser} /><Field hint="Password" value={password} change={setPassword} secret /></>}
      <Field hint="Name (optional)" value={name} change={setName} />
      {!!bad && <T color={C.beak} size={15}>{bad}</T>}
      <View style={{flexDirection: 'row', gap: u(8), alignItems: 'center'}}><Button strong text={busy ? 'Checking…' : 'Add'} onPress={() => void add()} style={{flex: 1}} /><Button text="Cancel" onPress={() => go.back()} />{busy && <ActivityIndicator color={C.lark} />}</View>
      <T size={13} color={C.quiet}>What you type stays on this Fire TV and is sent only to the address you type.</T>
    </ScrollView>
  );
}
export function Pro({go, why}: {go: Go; why?: string}) {
  const m = useModel(), i = m.signIn, [step, setStep] = useState<'offer' | 'email' | 'code'>('offer'), [email, setEmail] = useState(''), [code, setCode] = useState(''), [bad, setBad] = useState<string>();
  const run = async (f: Parameters<typeof m.withAccount>[0], then?: () => void) => { setBad(undefined); const e = await m.withAccount(f); if (e) setBad(e); else then?.(); };
  const what: [string, string][] = [['Every movie and series', `Without Pro: ${MOVIES} movies and ${EPISODES} episodes. Live channels are always free.`], ['The whole TV guide', 'All channels side by side, for the next day.']];
  return (
    <ScrollView contentContainerStyle={{paddingHorizontal: u(70), paddingVertical: u(30), gap: u(12)}} showsVerticalScrollIndicator={false}>
      <T size={30} bold>{m.pro ? 'Sofalark Pro is on' : 'Sofalark Pro'}</T>
      {!!why && !m.pro && <T size={17} color={C.lark}>{why}</T>}
      {step === 'offer' && <>
        {!m.pro && <T size={16} color={C.quiet} style={{maxWidth: u(700)}}>Pay once and keep it. No subscription. Use it on up to 5 devices at a time, and add more later if you need them.</T>}
        {/* made anew when things change, so that the remote always has a button to stand on */}
        <View key={`${m.pro} ${!!i} ${!!m.price}`} style={{flexDirection: 'row', flexWrap: 'wrap', gap: u(8)}}>
          {!m.pro && m.price && <Button first strong icon="star" text={`Get Pro for ${m.price}`} onPress={() => void m.buy()} />}
          {!i && <Button first={m.pro || !m.price} text={m.pro ? 'Sign in' : 'I have Pro: sign in'} onPress={() => setStep('email')} />}
          {i?.invite && <Button strong text={`Join ${i.invite}'s Pro`} onPress={() => void run(a => a.join())} />}
          {i && (i.standing === 'removed' || i.standing === 'full') && <Button strong text="Use Pro on this TV" onPress={() => void run(a => a.useHere())} />}
          {i && <Button first={m.pro || !m.price} text="Sign out" onPress={() => void run(a => a.signOut())} />}
          <Button text="Back" onPress={() => go.back()} />{m.busy && <ActivityIndicator color={C.lark} />}
        </View>
        {i && <T size={15}>{i.standing === 'nopro' ? `You're signed in as ${i.email}, and there is no Pro with this email yet. You can get it here, or ask someone who has it to add your email.` : i.standing === 'full' ? `All ${i.limit} places are in use. Take a device off the list in Sofalark on your phone, then try again here.` : `Signed in as ${i.email}. ${i.used} of ${i.limit} places in use.`}</T>}
        {what.map(([a, b]) => <View key={a} style={{backgroundColor: C.panel, borderRadius: u(12), padding: u(14), width: u(620)}}><T size={17} bold>{a}</T><T size={14} color={C.quiet}>{b}</T></View>)}
      </>}
      {step === 'email' && <View style={{width: u(520), gap: u(10)}}>
        <T size={15} color={C.quiet}>Type the email you use for Sofalark Pro on your phone, or the one somebody shares Pro with. A code comes by email. This TV takes one of the places.</T>
        <Field first hint="Email" value={email} change={setEmail} />
        <View style={{flexDirection: 'row', gap: u(8)}}><Button strong text={m.busy ? 'Sending…' : 'Send me a code'} onPress={() => void run(a => a.sendCode(email), () => setStep('code'))} style={{flex: 1}} /><Button text="Back" onPress={() => setStep('offer')} /></View>
      </View>}
      {step === 'code' && <View style={{width: u(520), gap: u(10)}}>
        <T size={15} color={C.quiet}>{`Type the code from the email to ${email.trim()}.`}</T>
        <Field first numbers hint="Code" value={code} change={setCode} />
        <View style={{flexDirection: 'row', gap: u(8)}}><Button strong text={m.busy ? 'Checking…' : 'Sign in'} onPress={() => void run(a => a.signIn(email, code), () => { setStep('offer'); setCode(''); void m.lookAtShop(); })} style={{flex: 1}} /><Button text="Another email" onPress={() => setStep('email')} /></View>
      </View>}
      {!!bad && <T color={C.beak} size={15}>{bad}</T>}
    </ScrollView>
  );
}
/** More devices than the first five: choose how many, see what it costs, pay once. */
export function Screens({go}: {go: Go}) {
  const m = useModel(), i = m.signIn, left = i?.screens ?? 0, [count, setCount] = useState(1), [before, setBefore] = useState<number>(), [bad, setBad] = useState<string>();
  const prices = m.screenPrices, offered = [1, 2, 3, 4, 5].filter(n => n <= left && prices?.[n]), n = offered.includes(count) ? count : 1, added = before !== undefined && i ? i.limit - before : 0;
  useEffect(() => { void m.loadScreens(); void m.withAccount(a => a.refresh()); }, []);
  const line = (a: string, b: string) => <View key={a} style={{flexDirection: 'row', width: u(440)}}><T size={16} style={{flex: 1}}>{a}</T><T size={16} bold>{b}</T></View>;
  const note = (s: string) => <T size={16} style={{maxWidth: u(680)}}>{s}</T>, back = <Button first text="Back" onPress={() => go.back()} />;
  return (
    <View style={{flex: 1, paddingHorizontal: u(70), paddingVertical: u(34), gap: u(14), alignItems: 'flex-start'}}>
      {added > 0 ? <><T size={30} bold>{added === 1 ? '1 screen added' : `${added} screens added`}</T>
        {note(`Sofalark Pro now works on up to ${i!.limit} devices at a time. Sign in on the new ones with your email, or add the email of someone you share with in Sofalark on your phone.`)}
        <Button first strong text="Done" onPress={() => go.back()} /></> : <>
        <T size={30} bold>Add additional screens</T>
        <T size={16} color={C.quiet} style={{maxWidth: u(680)}}>Each one lets Sofalark Pro run on one more phone, tablet or TV at a time. You pay once and keep them.</T>
        {!i ? <>{note('Extra screens are kept with your email, so they work on every kind of device. Sign in first.')}<Button first strong text="Sign in" onPress={() => { go.back(); go.to({type: 'pro'}); }} /></>
          : i.screens === undefined ? <>{note("To add screens here, sign out on this TV and sign in again with the buyer's email.")}{back}</>
          : left === 0 ? <>{note(`You have ${i.limit} screens, the most one account can have.`)}{back}</>
          : !offered.length ? <>{note(prices ? "Amazon didn't answer with a price. Check your connection, or add screens in Sofalark on your other device with the same email." : 'Asking Amazon for the price…')}{back}</>
          : <>
            <View style={{flexDirection: 'row', gap: u(6)}}>{offered.map(x => <Spot key={x} first={x === 1} radius={30} onPress={() => setCount(x)} label={x === 1 ? '1 screen' : `${x} screens`}><View style={{width: u(50), height: u(50), margin: u(2), borderRadius: u(25), alignItems: 'center', justifyContent: 'center', backgroundColor: x === n ? C.lark : C.velvet}}><T size={19} bold color={x === n ? C.night : C.white}>{String(x)}</T></View></Spot>)}</View>
            <View style={{gap: u(5)}}>{line('Screens now', String(i.limit))}{line('After this', String(i.limit + n))}{line(n === 1 ? '1 screen' : `${n} screens${prices![1] ? `, ${prices![1]} each` : ''}`, prices![n])}</View>
            <View style={{flexDirection: 'row', gap: u(8), alignItems: 'center', width: u(440)}}><Button strong text={m.busy ? 'One moment…' : `Pay ${prices![n]}`} onPress={() => { if (m.busy) return; setBad(undefined); setBefore(i.limit); void m.buyScreens(n).then(setBad); }} style={{flex: 1}} /><Button text="Back" onPress={() => go.back()} /></View>
            <T size={13} color={C.quiet}>If the Sofalark sign-in is deleted, the extra screens go with it.</T>
          </>}
      </>}
      {!!bad && <T color={C.lark} size={15} style={{maxWidth: u(680)}}>{bad}</T>}
    </View>
  );
}
export function Search({go}: {go: Go}) {
  const m = useModel(), [typed, setTyped] = useState(''), f = typed.trim().length > 1 ? m.shelves.find(typed) : undefined, of = (k: Entry['kind']) => f?.titles.filter(e => e.kind === k) ?? [];
  return (
    <ScrollView contentContainerStyle={{paddingTop: u(18), paddingBottom: u(30)}} showsVerticalScrollIndicator={false}>
      <View style={{width: u(560), marginBottom: u(14), marginLeft: u(6)}}><Field hint="Channels, movies, series or actors" value={typed} change={setTyped} /></View>
      {f && !f.titles.length && !f.people.length && <T color={C.quiet} style={{marginLeft: u(6)}}>{`Nothing found for “${typed.trim()}”.`}</T>}
      <Row title="Channels" entries={of('live')} go={go} /><Row title="Movies" entries={of('movie')} go={go} /><Row title="Series" entries={of('series')} go={go} /><Row title={`With “${typed.trim()}”`} entries={f?.people ?? []} go={go} />
    </ScrollView>
  );
}
