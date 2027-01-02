import test from 'node:test';
import assert from 'node:assert/strict';
import {baseOf, loginIn, Login} from '../src/core/login';
import {attributes, readPlaylist} from '../src/core/playlist';
import {cells, nextOn, nowOn} from '../src/core/guide';
import {platformOf} from '../src/core/platforms';
import {Shelves} from '../src/core/shelves';
import {code, FreeTitles} from '../src/core/free';
import {itemsFor, merge, noHistory, stopped, toggleFavourite, tunedIn} from '../src/core/history';
import {unpacked} from '../src/core/read';
import {Entry, SourceError, wrong} from '../src/core/models';

const film = (title: string, more: Partial<Entry> = {}): Entry => ({id: 'm:' + title, kind: 'movie', title, group: 'movie:1', ...more});

test('server addresses as people type them', () => {
  assert.equal(baseOf(' example.com:8080/ '), 'http://example.com:8080');
  assert.equal(baseOf('HTTPS://a.b/get.php?username=x&password=y'), 'https://a.b');
  assert.equal(baseOf('http://a.b/c/player_api.php'), 'http://a.b/c');
  assert.equal(baseOf('hello'), undefined); assert.equal(baseOf(''), undefined);
  assert.deepEqual(loginIn('http://a.b:80/get.php?username=me%40x&password=p%26w&type=m3u'), {server: 'http://a.b:80', user: 'me@x', password: 'p&w'});
  assert.equal(loginIn('http://a.b/list.m3u'), undefined);
});

test('playlists', () => {
  const c = readPlaylist(`\uFEFF#EXTM3U url-tvg="http://g/x.xml"\r\n#EXTINF:-1 tvg-id="one" tvg-logo="http://p/1.png" group-title="News",Harbour, One\nhttp://s/1\n\n#EXTINF:-1 group-title="Films",Paper Boats (2018)\nhttp://s/movie/a/b/2.mkv\n#EXTINF:-1 group-title="Shows",Night Train S02E03 - Fog\nhttp://s/series/a/b/3.mp4\n#EXTINF:-1 group-title="News",Harbour, One\nhttp://s/4`);
  assert.equal(c.guide, 'http://g/x.xml'); assert.deepEqual(c.entries.map(e => [e.id, e.kind]), [['l:News|Harbour, One', 'live'], ['m:Films|Paper Boats (2018)', 'movie'], ['s:Shows|Night Train', 'series'], ['l:News|Harbour, One#2', 'live']]);
  assert.equal(c.entries[1].year, '2018'); assert.equal(c.entries[1].title, 'Paper Boats'); assert.equal(c.entries[1].ending, 'mkv');
  assert.deepEqual(c.episodes['s:Shows|Night Train'].map(e => [e.season, e.number, e.title]), [[2, 3, 'Fog']]);
  assert.throws(() => readPlaylist('<html>'), (e: SourceError) => e.code === 'playlist');
  assert.throws(() => readPlaylist('#EXTM3U\n#EXT-X-TARGETDURATION:5'), (e: SourceError) => e.code === 'playlist');
  assert.deepEqual(attributes(' a="x,y" b=z,Title', 0), [{a: 'x,y', b: 'z'}, 'Title']);
});

const answers: Record<string, unknown> = {
  '': {user_info: {auth: 1, status: 'Active', exp_date: '4102444800', max_connections: '2'}},
  get_series_categories: [{category_id: '7', category_name: 'EN | NETFLIX'}], get_series: [{series_id: 5, name: 'Lighthouse Road (2020)', category_id: '7', cast: 'Ada Vane, Tom Reed', last_modified: '10'}, {series_id: '6', name: 'Stray', category_id: '99'}],
  get_series_info: {info: {plot: 'P'}, episodes: {'1': [{id: '11', episode_num: '2', title: 'Lighthouse Road - S01E02 - Fog', container_extension: 'MKV'}, {id: '10', episode_num: 1, title: ''}]}},
  get_simple_data_table: {epg_listings: []}, get_short_epg: {epg_listings: [{title: 'TmV3cw==', description: '', start_timestamp: '100', stop_timestamp: 200}]},
};
const service = (down: string[] = [], asked: string[] = []) => async (a: string) => { asked.push(a); if (down.some(d => a.startsWith(d))) throw wrong.offline(); return JSON.stringify(answers[/action=(\w+)/.exec(a)?.[1] ?? '']); };

test('a service', async () => {
  const l = new Login('http://s', 'a b', 'p/w', service());
  assert.equal((await l.check()).streams, 2);
  const s = await l.load('series');
  assert.deepEqual(s.entries.map(e => [e.id, e.title, e.year, e.group]), [['s:5', 'Lighthouse Road', '2020', 'series:7'], ['s:6', 'Stray', undefined, 'series:other']]); assert.equal(s.groups.length, 2);
  const d = await l.details(s.entries[0]);
  assert.deepEqual(d.episodes.map(e => [e.id, e.title, e.ending]), [['10', 'Episode 1', undefined], ['11', 'Fog', 'mkv']]);
  assert.deepEqual(l.addresses(s.entries[0], d.episodes[1]), ['http://s/series/a%20b/p%2Fw/11.mkv']);
  assert.deepEqual(await l.guide({id: 'l:1', kind: 'live', title: 'x', group: 'g'}), [{title: 'News', text: undefined, start: 100, end: 200}]);
});
test('the other server takes over', async () => {
  const turned: string[] = [], l = new Login('http://s', 'a', 'b', service(['http://s']), 'http://t', x => turned.push(x));
  await l.check(); assert.deepEqual(turned, ['http://t']);
  assert.deepEqual(l.addresses({id: 'l:1', kind: 'live', title: 'x', group: 'g'}), ['http://s/live/a/b/1.ts', 'http://t/live/a/b/1.ts']);
  await assert.rejects(new Login('http://s', 'a', 'b', service(['http://s'])).check(), (e: SourceError) => e.code === 'offline');
  await assert.rejects(new Login('http://s', 'a', 'b', async () => '{"user_info":{"auth":0}}').check(), (e: SourceError) => e.code === 'login');
  await assert.rejects(new Login('http://s', 'a', 'b', async () => '<html>').check(), (e: SourceError) => e.code === 'service');
});

test('platforms, shelves and search', () => {
  assert.equal(platformOf('EN | NETFLIX KIDS 4K'), 'Netflix'); assert.equal(platformOf('NF - Drama'), 'Netflix'); assert.equal(platformOf('Disney Plus'), 'Disney+'); assert.equal(platformOf('Max Movies'), 'HBO Max'); assert.equal(platformOf('Mad Max'), undefined); assert.equal(platformOf('Drama'), undefined);
  const e = [film('Café Nights', {cast: 'Ada Vane'}), film('The Night Shift', {added: 5, cast: 'Tom Reed, Ann Lee'}), film('Nightfall', {group: 'movie:2', added: 9})];
  const s = new Shelves({groups: [{id: 'movie:1', name: 'Netflix', kind: 'movie'}, {id: 'movie:2', name: 'Other', kind: 'movie'}, {id: 'movie:3', name: 'Empty', kind: 'movie'}], entries: e, episodes: {}});
  assert.deepEqual(s.groups.movie.map(g => g.name), ['Netflix', 'Other']); assert.equal(s.byGroup.get('movie:platform:Netflix')!.length, 2); assert.deepEqual(s.newest.movie.map(x => x.title), ['Nightfall', 'The Night Shift']);
  assert.deepEqual(s.find('night').titles.map(x => x.title), ['Nightfall', 'Café Nights', 'The Night Shift']); assert.equal(s.find('cafe').titles.length, 1); assert.deepEqual(s.find('tom reed').people.map(x => x.title), ['The Night Shift']); assert.equal(s.find('tom lee').people.length, 0);
});

test('the guide', () => {
  const l = [{title: 'A', start: 0, end: 100}, {title: 'B', start: 300, end: 900}];
  assert.equal(nowOn(l, 50)?.title, 'A'); assert.equal(nowOn(l, 200), undefined); assert.equal(nextOn(l, 200)?.title, 'B');
  assert.deepEqual(cells(l, 50, 1000).map(c => [c.p?.title, c.start, c.end]), [['A', 50, 100], [undefined, 100, 300], ['B', 300, 900], [undefined, 900, 1000]]); assert.equal(cells([], 0, 100).length, 1);
  assert.equal(unpacked('Q2Fmw6k='), 'Café'); assert.equal(unpacked('Plain words'), 'Plain words');
});

test('free titles and places', () => {
  const a = film('Paper Boats', {year: '2018'}), b = film('Low Tide'), c = film('Red Kite');
  let f = new FreeTitles(); f = f.watched(a, undefined, 100, 6000); assert.equal(f.used.length, 0);
  f = f.watched(a, undefined, 181, 6000).watched(a, undefined, 500, 6000).watched(b, undefined, 200, 6000);
  assert.equal(f.left('movie'), 0); assert.equal(f.allows(a), true); assert.equal(f.allows(c), false); assert.equal(f.left('series'), 3); assert.match(code(a)!, /^m[0-9a-z]+$/);
  let h = stopped(noHistory, 's', a, undefined, 30, 6000, 1); assert.equal(h, noHistory);
  h = stopped(h, 's', a, undefined, 300, 6000, 1); assert.equal(h.places['s/' + a.id], 300); assert.equal(h.watched.length, 1);
  h = stopped(h, 's', a, undefined, 5900, 6000, 2); assert.equal(h.watched.length, 0); assert.equal(h.places['s/' + a.id], undefined);
  assert.deepEqual(toggleFavourite(toggleFavourite(h, 's', a), 's', a).favourites, []);
});

test('sync stamps, export and merge', () => {
  const s = 'src1', f = film('1');
  let a = toggleFavourite(noHistory, s, f, 100);
  assert.equal(a.stamps['src1/m:1'], 100);
  a = stopped(a, s, f, undefined, 900, 5000, 2); // now seconds = 2 → stamp 2000 ms
  assert.equal(a.stamps['src1/m:1'], 2000);
  a = tunedIn(a, s, {id: 'l:9', kind: 'live', title: 'Ch', group: 'g'}, 300);
  assert.equal(a.stamps['src1/l:9'], 300);

  const items = itemsFor(a, s), mi = items.find(i => i.item === 'm:1')!;
  assert.equal(mi.place, 900); assert.equal(mi.fav, true); assert.equal(mi.at, 2000);
  assert.equal(items.find(i => i.item === 'l:9')!.kind, 'live');

  let b = merge(noHistory, items, s);
  assert.ok(b.favourites.includes('src1/m:1')); assert.equal(b.places['src1/m:1'], 900); assert.ok(b.channels.includes('src1/l:9'));
  b = merge(b, [{item: 'm:1', fav: false, place: 0, done: false, kind: '', seen: 0, at: 50}], s);
  assert.ok(b.favourites.includes('src1/m:1')); // older loses
  b = merge(b, [{item: 'm:1', fav: false, place: 0, done: false, kind: '', seen: 0, at: 9999}], s);
  assert.ok(!b.favourites.includes('src1/m:1')); // newer wins
});
