import {useRef} from 'react';
// @ts-ignore the TV's own version of react-native has it
import {useTVEventHandler} from 'react-native';
import {Key} from './types';

const words: Record<string, Key> = {up: 'up', down: 'down', left: 'left', right: 'right', select: 'select', enter: 'select', playpause: 'playpause', play: 'play', pause: 'pause', forward: 'forward', skip_forward: 'forward', rewind: 'rewind', skip_backward: 'rewind', next: 'next', channel_up: 'channel_up', channel_down: 'channel_down', page_up: 'channel_up', page_down: 'channel_down', menu: 'menu'};
/** Every press on the remote, also while something has the focus. Back comes another way. */
export function useKeys(f: (k: Key) => void) {
  const now = useRef(f); now.current = f;
  useTVEventHandler((e: {eventType: string; eventKeyAction?: number}) => { const k = words[e.eventType]; if (k && e.eventKeyAction !== 1) now.current(k); });
}
