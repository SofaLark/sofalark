import {Entry} from '../core/models';
import {Programme} from '../core/models';
export type Page = {type: 'title'; entry: Entry} | {type: 'show'; entry: Entry; programme: Programme; channels: Entry[]} | {type: 'add'} | {type: 'pro'; why?: string} | {type: 'screens'} | {type: 'profiles'};
export type Tab = 'home' | 'live' | 'movie' | 'series' | 'search' | 'settings';
export interface Go { to(p: Page): void; back(): void }
