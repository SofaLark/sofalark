/** What the app needs of a player. Times in seconds. */
export interface Player {
  play(): void; pause(): void; seek(t: number): void;
  at(): number; /** 0 while it isn't known, and for channels. */ length(): number; running(): boolean;
  close(): void;
}
export interface Told { ready(): void; moving(): void; waiting(): void; ended(): void; failed(why: string): void }
export type Key = 'up' | 'down' | 'left' | 'right' | 'select' | 'playpause' | 'play' | 'pause' | 'forward' | 'rewind' | 'next' | 'channel_up' | 'channel_down' | 'menu';
export interface Shop { /** null: this device has no shop, or doesn't know the purchase. */ price(): Promise<string | null>; owned(): Promise<boolean | null>; buy(): Promise<'bought' | 'not' | 'failed'> }
