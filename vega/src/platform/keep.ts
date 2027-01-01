import AsyncStorage from '@amazon-devices/react-native-async-storage__async-storage';
export const keep = {get: (k: string) => AsyncStorage.getItem(k) as Promise<string | null>, set: (k: string, v: string) => AsyncStorage.setItem(k, v) as Promise<void>};
