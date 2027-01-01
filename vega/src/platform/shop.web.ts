import {Shop} from './types';
let has = false, n = 0;
const id = () => String(++n).padStart(12, '0') + Date.now(), proof = (what: string) => `buyer1234=|${what}.${id()}`;
export const shop: Shop = {
  price: async () => 'US$21.99', owned: async () => ({pro: has, proof: has ? proof('good') : undefined, screens: []}), buy: async () => { has = true; return 'bought'; },
  screenPrices: async () => Object.fromEntries([1, 2, 3, 4, 5].map(x => [x, `CA$${x * 5}.00`])), buyScreens: async x => ({proof: proof(`screens${x}`), delivered: () => console.log('delivered')}),
};
