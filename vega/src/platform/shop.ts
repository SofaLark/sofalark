import {FulfillmentResult, ProductDataResponseCode, PurchaseResponseCode, PurchaseUpdatesResponseCode, PurchasingService} from '@amazon-devices/keplerscript-appstore-iap-lib';
import {Paid, Shop} from './types';

const SKU = 'sofalark_pro', PACK = 'sofalark_screens_', packs = [1, 2, 3, 4, 5];
const fulfil = (receiptId: string) => void PurchasingService.notifyFulfillment({receiptId, fulfillmentResult: FulfillmentResult.FULFILLED}).catch(() => {});
const paid = (userId: string, receiptId: string): Paid => ({proof: `${userId}|${receiptId}`, delivered: () => fulfil(receiptId)});
/** Amazon's shop. The same purchases as in the app for the other Fire TVs. */
export const shop: Shop = {
  async price() {
    try { const r = await PurchasingService.getProductData({skus: [SKU]}); return r.responseCode === ProductDataResponseCode.SUCCESSFUL ? r.productData.get(SKU)?.price?.priceStr ?? null : null; } catch { return null; }
  },
  async owned() {
    try {
      let proof: string | undefined; const screens: Paid[] = [];
      for (let reset = true, n = 0; n < 20; reset = false, n++) {
        const r = await PurchasingService.getPurchaseUpdates({reset});
        if (r.responseCode !== PurchaseUpdatesResponseCode.SUCCESSFUL) return null;
        for (const x of r.receiptList) {
          if (x.isCancelled) continue;
          if (x.sku === SKU) { proof = paid(r.userData.userId, x.receiptId).proof; fulfil(x.receiptId); } else if (x.sku.startsWith(PACK)) screens.push(paid(r.userData.userId, x.receiptId));
        }
        if (!r.hasMore) break;
      }
      return {pro: !!proof, proof, screens};
    } catch { return null; }
  },
  async buy() {
    try {
      const r = await PurchasingService.purchase({sku: SKU});
      if (r.responseCode === PurchaseResponseCode.ALREADY_PURCHASED) return 'bought';
      if (r.responseCode !== PurchaseResponseCode.SUCCESSFUL || r.receipt?.isCancelled) return 'not';
      fulfil(r.receipt.receiptId);
      return 'bought';
    } catch { return 'failed'; }
  },
  async screenPrices() {
    try {
      const r = await PurchasingService.getProductData({skus: packs.map(n => PACK + n)}), out: Record<number, string> = {};
      if (r.responseCode === ProductDataResponseCode.SUCCESSFUL) for (const n of packs) { const p = r.productData.get(PACK + n)?.price?.priceStr; if (p) out[n] = p; }
      return out;
    } catch { return {}; }
  },
  async buyScreens(n) {
    try {
      const r = await PurchasingService.purchase({sku: PACK + n});
      if (r.responseCode === PurchaseResponseCode.SUCCESSFUL && r.receipt && !r.receipt.isCancelled) return paid(r.userData.userId, r.receipt.receiptId);
      return r.responseCode === PurchaseResponseCode.ALREADY_PURCHASED ? 'later' : 'not'; // also when somebody changed their mind
    } catch { return 'failed'; }
  },
};
