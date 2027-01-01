import {Catalogue, Entry, Episode, Group, Kind, wrong} from './models';
import {clean} from './read';

const films = new Set(['mp4', 'm4v', 'mov', 'mkv', 'avi', 'wmv', 'flv', 'mpg', 'mpeg', 'webm']);

/** Reads M3U playlists: channels, movies and episodes ("Show S01E02"), with the tags that are in common use. */
export function readPlaylist(text: string): Catalogue {
  const groups: Group[] = [], entries: Entry[] = [], episodes: Record<string, Episode[]> = {};
  const seen = new Set<string>(), ids = new Map<string, number>();
  let guide: string | undefined, info: [Record<string, string>, string] | undefined, groupLine: string | undefined, header = false, anything = false;
  const add = (name: string, kind: Kind) => { const id = `${kind}:${name}`; if (!seen.has(id)) { seen.add(id); groups.push({id, name, kind}); } return id; };

  for (let at = 0; at < text.length;) {
    let to = at;
    while (to < text.length && text[to] !== '\n' && text[to] !== '\r') to++;
    const line = text.slice(at, to).replace(/^\uFEFF/, '').trim();
    at = to + 1;
    if (!line) continue;
    if (line[0] === '#') {
      if (line.startsWith('#EXTM3U')) { header = true; const a = attributes(line, 7)[0]; guide = (a['url-tvg'] ?? a['x-tvg-url'] ?? a['tvg-url'])?.split(',')[0] ?? guide; }
      else if (line.startsWith('#EXTINF:')) { anything = true; let i = 8; while (i < line.length && /[-.0-9]/.test(line[i])) i++; info = attributes(line, i); }
      else if (line.startsWith('#EXTGRP:')) groupLine = line.slice(8).trim();
      // the address of one stream, not a list of them
      else if (line.startsWith('#EXT-X-STREAM-INF') || line.startsWith('#EXT-X-TARGETDURATION')) throw wrong.playlist();
      continue;
    }
    const i = info ?? (header ? ([{}, line.replace(/\/+$/, '').split('/').pop()!] as [Record<string, string>, string]) : undefined), myGroup = groupLine;
    info = undefined; groupLine = undefined;
    if (!i || !line.includes('://')) continue;
    const a = i[0], title = clean(i[1] || a['tvg-name'] || 'Untitled'), group = clean((a['group-title'] || myGroup || 'Other').split(';')[0]);
    const path = pathOf(line), ending = endingOf(path), art = a['tvg-logo']?.includes('://') ? a['tvg-logo'] : undefined;
    const film = path.includes('/movie/') || path.includes('/series/') || films.has(ending), e = film ? episode(title) : undefined;
    if (e) {
      const sid = `s:${group}|${e.show}`;
      if (!episodes[sid]) { episodes[sid] = []; entries.push({id: sid, kind: 'series', title: e.show, group: add(group, 'series'), art}); }
      episodes[sid].push({id: `${sid}|${e.season}|${e.number}|${episodes[sid].length}`, season: e.season, number: e.number, title: e.rest, ending, art, address: line});
      continue;
    }
    const kind: Kind = film ? 'movie' : 'live';
    let id = (film ? 'm:' : 'l:') + group + '|' + title;
    const n = (ids.get(id) ?? 0) + 1;
    ids.set(id, n);
    if (n > 1) id += '#' + n;
    const [name, y] = film ? year(title) : [title, undefined], chno = Number(a['tvg-chno']);
    entries.push({id, kind, title: name, group: add(group, kind), art, number: Number.isInteger(chno) && chno > 0 ? chno : undefined, guideId: a['tvg-id'] || undefined, ending: ending || undefined, year: y, address: line});
  }
  if (!header && !anything) throw wrong.playlist();
  if (!entries.length) throw wrong.empty();
  return {groups, entries, episodes, guide};
}

/** key="value" pairs and what follows the comma after them (the title may hold commas and quotes itself). */
export function attributes(s: string, from: number): [Record<string, string>, string] {
  const out: Record<string, string> = {}, n = s.length, space = (c: string) => c === ' ' || c === '\t';
  let i = from;
  while (i < n) {
    if (s[i] === ',') return [out, s.slice(i + 1).trim()];
    if (space(s[i])) { i++; continue; }
    const key = i;
    while (i < n && s[i] !== '=' && s[i] !== ',' && !space(s[i])) i++;
    const end = i;
    if (i >= n || s[i] !== '=') continue;
    i++;
    const quoted = s[i] === '"';
    if (quoted) i++;
    const v = i;
    while (i < n && (quoted ? s[i] !== '"' : s[i] !== ',' && !space(s[i]))) i++;
    if (i > v) out[s.slice(key, end).toLowerCase()] = s.slice(v, i);
    if (quoted && i < n) i++;
  }
  return [out, ''];
}
export const endingOf = (path: string) => /\.([^./]{1,5})$/.exec(path)?.[1].toLowerCase() ?? '';
export const pathOf = (address: string) => /^[^:]+:\/\/[^/]*(\/[^?#|]*)?/.exec(address)?.[1] ?? '';
export function episode(title: string): {show: string; season: number; number: number; rest: string} | undefined {
  const m = /^(.+?)[\s._-]*\b[sS](\d{1,3})[\s._-]*[eE][pP]?(\d{1,4})\b[\s._:-]*(.*)$/.exec(title);
  if (!m) return undefined;
  const show = clean(m[1]).replace(/^[ \-:|._]+|[ \-:|._]+$/g, '');
  return show ? {show, season: +m[2], number: +m[3], rest: clean(m[4]) || `Episode ${+m[3]}`} : undefined;
}
export function year(title: string): [string, string | undefined] {
  const m = /^(.+?)\s*[([]((?:19|20)\d{2})[)\]]\s*$/.exec(title);
  return m ? [m[1], m[2]] : [title, undefined];
}
