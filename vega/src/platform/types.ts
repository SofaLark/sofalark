/** What the app needs of a player. Times in seconds. */
export interface Player {
  play(): void; pause(): void; seek(t: number): void;
  at(): number; /** 0 while it isn't known, and for channels. */ length(): number; running(): boolean;
  close(): void;
}
export interface Told { ready(): void; moving(): void; waiting(): void; ended(): void; failed(why: string): void }
export type Key = 'up' | 'down' | 'left' | 'right' | 'select' | 'playpause' | 'play' | 'pause' | 'forward' | 'rewind' | 'next' | 'channel_up' | 'channel_down' | 'menu';
/** Something paid for that the server has to hear of. [delivered] lets the shop forget about it: only once the server has it. */
export interface Paid { proof: string; delivered(): void }
export interface Shop {
  /** null: this device has no shop, or it didn't answer. */
  price(): Promise<string | null>;
  owned(): Promise<{pro: boolean; /** What the server can ask the shop about. */ proof?: string; /** Extra screens that aren't delivered yet. */ screens: Paid[]} | null>;
  buy(): Promise<'bought' | 'not' | 'failed'>;
  /** What one, two, three… screens cost. Empty: no answer. */
  screenPrices(): Promise<Record<number, string>>;
  buyScreens(n: number): Promise<Paid | 'not' | 'later' | 'failed'>;
}
