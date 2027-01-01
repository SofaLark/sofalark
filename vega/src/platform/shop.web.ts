import {Shop} from './types';
let has = false;
export const shop: Shop = {price: async () => 'US$21.99', owned: async () => has, buy: async () => { has = true; return 'bought'; }};
