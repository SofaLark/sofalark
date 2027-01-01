import {FulfillmentResult, ProductDataResponseCode, PurchaseResponseCode, PurchaseUpdatesResponseCode, PurchasingService} from '@amazon-devices/keplerscript-appstore-iap-lib';
import {Shop} from './types';

const SKU = 'sofalark_pro';
/** Amazon's shop. The same purchase as in the app for the other Fire TVs. */
export const shop: Shop = {
  async price() {
    try { const r = await PurchasingService.getProductData({skus: [SKU]}); return r.responseCode === ProductDataResponseCode.SUCCESSFUL ? r.productData.get(SKU)?.price?.priceStr ?? null : null; } catch { return null; }
  },
  async owned() {
    try {
      for (let reset = true, n = 0; n < 20; reset = false, n++) {
        const r = await PurchasingService.getPurchaseUpdates({reset});
        if (r.responseCode !== PurchaseUpdatesResponseCode.SUCCESSFUL) return null;
        const mine = r.receiptList.find(x => x.sku === SKU && !x.isCancelled);
        if (mine) { PurchasingService.notifyFulfillment({receiptId: mine.receiptId, fulfillmentResult: FulfillmentResult.FULFILLED}).catch(() => {}); return true; }
        if (!r.hasMore) return false;
      }
      return false;
    } catch { return null; }
  },
  async buy() {
    try {
      const r = await PurchasingService.purchase({sku: SKU});
      if (r.responseCode === PurchaseResponseCode.ALREADY_PURCHASED) return 'bought';
      if (r.responseCode !== PurchaseResponseCode.SUCCESSFUL || r.receipt?.isCancelled) return 'not';
      PurchasingService.notifyFulfillment({receiptId: r.receipt.receiptId, fulfillmentResult: FulfillmentResult.FULFILLED}).catch(() => {});
      return 'bought';
    } catch { return 'failed'; }
  },
};
