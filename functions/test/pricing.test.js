'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {
  DEFAULT_PLATFORM_CONFIG,
  sanitizePlatformConfig,
  distanceKm,
  estimateEtaMinutes,
  validateCoupon,
  calculateBillBreakdown,
} = require('../src/pricing');

const NOW = 1700000000000;

test('default pricing matches Rs 100 -> 13500 and Rs 80 -> 11500', () => {
  const bill100 = calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], nowMillis: NOW});
  assert.equal(bill100.subtotalPaise, 10000);
  assert.equal(bill100.deliveryFeePaise, 3500);
  assert.equal(bill100.totalPaise, 13500);
  assert.equal(bill100.freeDeliveryThresholdPaise, 49900);
  assert.equal(bill100.freeDeliveryGapPaise, 39900);
  assert.equal(bill100.taxesIncluded, true);

  const bill80 = calculateBillBreakdown({items: [{pricePaise: 8000, quantity: 1}], nowMillis: NOW});
  assert.equal(bill80.deliveryFeePaise, 3500);
  assert.equal(bill80.totalPaise, 11500);
});

test('free delivery threshold gap and unlock work accurately', () => {
  const below = calculateBillBreakdown({items: [{pricePaise: 49899, quantity: 1}], nowMillis: NOW});
  assert.equal(below.freeDeliveryGapPaise, 1);
  assert.equal(below.deliveryFeePaise, 3500);
  assert.equal(below.totalPaise, 53399);

  const exact = calculateBillBreakdown({items: [{pricePaise: 49900, quantity: 1}], nowMillis: NOW});
  assert.equal(exact.freeDeliveryGapPaise, 0);
  assert.equal(exact.deliveryFeePaise, 0);
  assert.equal(exact.totalPaise, 49900);

  const disabled = calculateBillBreakdown({
    items: [{pricePaise: 60000, quantity: 1}],
    config: {freeDeliveryThresholdPaise: 0},
    nowMillis: NOW,
  });
  assert.equal(disabled.freeDeliveryGapPaise, 0);
  assert.equal(disabled.deliveryFeePaise, 3500);
});

test('handling, small-cart, and surge fees apply under their respective rules', () => {
  const config = {
    defaultDeliveryFeePaise: 3000,
    freeDeliveryThresholdPaise: 50000,
    handlingFeePaise: 500,
    smallCartThresholdPaise: 15000,
    smallCartFeePaise: 1500,
    surgeFeePaise: 2000,
    surgeReason: 'Peak rain demand',
    basePrepMinutes: 6,
  };
  const small = calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], config, nowMillis: NOW});
  assert.equal(small.handlingFeePaise, 500);
  assert.equal(small.smallCartFeePaise, 1500);
  assert.equal(small.surgeFeePaise, 2000);
  assert.equal(small.surgeReason, 'Peak rain demand');
  assert.equal(small.totalPaise, 10000 + 3000 + 500 + 1500 + 2000);
  assert.equal(small.etaMinutes, 6 + 6 + 5);

  const atThreshold = calculateBillBreakdown({items: [{pricePaise: 15000, quantity: 1}], config, nowMillis: NOW});
  assert.equal(atThreshold.smallCartFeePaise, 0);
  assert.equal(atThreshold.totalPaise, 15000 + 3000 + 500 + 2000);

  const noSurge = calculateBillBreakdown({
    items: [{pricePaise: 15000, quantity: 1}],
    config: {...config, surgeFeePaise: 0},
    nowMillis: NOW,
  });
  assert.equal(noSurge.surgeReason, '');
});

test('merchant overrides and serviceRadiusKm control fees, ETA, and serviceability', () => {
  const merchantConfig = {
    baseDeliveryFeePaise: 1500,
    freeDeliveryAbovePaise: 20000,
    handlingFeePaise: 200,
    prepTimeMinutes: 10,
    latitude: 12.9716,
    longitude: 77.5946,
    serviceRadiusKm: 3,
  };

  const nearby = calculateBillBreakdown({
    items: [{pricePaise: 10000, quantity: 1}],
    merchantConfig,
    customerLat: 12.9784,
    customerLng: 77.6000,
    nowMillis: NOW,
  });
  assert.equal(nearby.deliveryFeePaise, 1500);
  assert.equal(nearby.handlingFeePaise, 200);
  assert.equal(nearby.freeDeliveryThresholdPaise, 20000);
  assert.equal(nearby.freeDeliveryGapPaise, 10000);
  assert.equal(nearby.serviceable, true);
  assert.ok(nearby.distanceKm > 0 && nearby.distanceKm < 3);

  const far = calculateBillBreakdown({
    items: [{pricePaise: 10000, quantity: 1}],
    merchantConfig,
    customerLat: 12.9784,
    customerLng: 77.6408,
    nowMillis: NOW,
  });
  assert.equal(far.serviceable, false);
  assert.ok(far.distanceKm > 3);

  const noLocation = calculateBillBreakdown({
    items: [{pricePaise: 10000, quantity: 1}],
    merchantConfig,
    nowMillis: NOW,
  });
  assert.equal(noLocation.distanceKm, null);
  assert.equal(noLocation.serviceable, true);

  const zeroOverride = calculateBillBreakdown({
    items: [{pricePaise: 10000, quantity: 1}],
    merchantConfig: {baseDeliveryFeePaise: 0, freeDeliveryAbovePaise: 0, handlingFeePaise: 0, prepTimeMinutes: 999},
    config: {handlingFeePaise: 500, basePrepMinutes: 7},
    nowMillis: NOW,
  });
  assert.equal(zeroOverride.deliveryFeePaise, 0);
  assert.equal(zeroOverride.handlingFeePaise, 0);
  assert.equal(zeroOverride.etaMinutes, 7 + 6);
});

test('distanceKm computes Haversine distance and returns null for invalid coords', () => {
  assert.equal(distanceKm(12.9716, 77.5946, 12.9716, 77.5946), 0);
  const km = distanceKm(12.9716, 77.5946, 12.9784, 77.6408);
  assert.equal(km, 5.06);
  assert.equal(distanceKm(null, 77.5946, 12.9784, 77.6408), null);
  assert.equal(distanceKm(12.9716, undefined, 12.9784, 77.6408), null);
  assert.equal(distanceKm(91, 77.5946, 12.9784, 77.6408), null);
  assert.equal(distanceKm(12.9716, -181, 12.9784, 77.6408), null);
  assert.equal(distanceKm(NaN, 0, 0, 0), null);
  assert.equal(distanceKm(Infinity, 0, 0, 0), null);
});

test('estimateEtaMinutes clamps between 8 and 60 and handles missing distance', () => {
  assert.equal(estimateEtaMinutes({distanceKmVal: 0, basePrepMinutes: 1}), 8);
  assert.equal(estimateEtaMinutes({distanceKmVal: 30, basePrepMinutes: 30, isSurge: true}), 60);
  assert.equal(estimateEtaMinutes({distanceKmVal: null, basePrepMinutes: 6}), 12);
  assert.equal(estimateEtaMinutes({distanceKmVal: -2, basePrepMinutes: 6, isSurge: true}), 17);
  assert.equal(estimateEtaMinutes({distanceKmVal: 2, basePrepMinutes: 6}), 13);
});

test('validateCoupon supports flat, percent, free_delivery and rejects invalid cases', () => {
  assert.deepEqual(
    validateCoupon({
      coupon: {active: true, type: 'flat', value: 5000},
      code: '  save50 ',
      subtotalPaise: 20000,
      nowMillis: NOW,
    }),
    {applied: true, code: 'SAVE50', discountPaise: 5000, freeDelivery: false, reason: ''},
  );
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'flat', value: 5000},
      code: 'BIGFLAT',
      subtotalPaise: 3000,
      nowMillis: NOW,
    }).discountPaise,
    3000,
  );
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'flat', value: 5000, maxDiscountPaise: 2500},
      code: 'CAPPED',
      subtotalPaise: 20000,
      nowMillis: NOW,
    }).discountPaise,
    2500,
  );
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'percent', value: 15, maxDiscountPaise: 2000},
      code: 'PERC15',
      subtotalPaise: 10005,
      nowMillis: NOW,
    }).discountPaise,
    1500,
  );
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'percent', value: 50, maxDiscountPaise: 2000},
      code: 'PERCCAP',
      subtotalPaise: 10000,
      nowMillis: NOW,
    }).discountPaise,
    2000,
  );
  assert.deepEqual(
    validateCoupon({
      coupon: {active: true, type: 'free_delivery'},
      code: 'FREESHIP',
      subtotalPaise: 5000,
      nowMillis: NOW,
    }),
    {applied: true, code: 'FREESHIP', discountPaise: 0, freeDelivery: true, reason: ''},
  );

  // Rejections
  assert.equal(validateCoupon({coupon: null, code: 'MISS', subtotalPaise: 5000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: false, type: 'flat', value: 1000}, code: 'OFF', subtotalPaise: 5000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000}, code: 'EMPTY', subtotalPaise: 0, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, startsAtMillis: NOW + 1}, code: 'SOON', subtotalPaise: 5000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, expiresAtMillis: NOW}, code: 'EXPNUM', subtotalPaise: 5000, nowMillis: NOW}).applied, false);
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'flat', value: 1000, expiresAt: {toMillis: () => NOW - 1000}},
      code: 'EXPTS',
      subtotalPaise: 5000,
      nowMillis: NOW,
    }).applied,
    false,
  );
  assert.equal(
    validateCoupon({
      coupon: {active: true, type: 'flat', value: 1000, expiresAt: {toMillis: () => NOW + 1000}},
      code: 'VALIDTS',
      subtotalPaise: 5000,
      nowMillis: NOW,
    }).applied,
    true,
  );
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, minOrderPaise: 10000}, code: 'MIN', subtotalPaise: 9999, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, usageLimit: 3, usedCount: 3}, code: 'LIM', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, usageLimit: 0}, code: 'ZERO', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'flat', value: 1000, maxDiscountPaise: 0}, code: 'BADMAX', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'percent', value: 101}, code: 'OVER', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'percent', value: 0}, code: 'ZPERC', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
  assert.equal(validateCoupon({coupon: {active: true, type: 'bogo'}, code: 'UNKNOWN', subtotalPaise: 10000, nowMillis: NOW}).applied, false);
});

test('tipPaise capping, coupon integration, MRP savings, and invalid items', () => {
  const withTip = calculateBillBreakdown({
    items: [
      {pricePaise: 10000, mrpPaise: 12000, quantity: 2},
      {pricePaise: 5000, mrpPaise: 4000, quantity: 1},
    ],
    tipPaise: 50000,
    couponDoc: {active: true, type: 'free_delivery'},
    couponCode: 'FREEDEL',
    nowMillis: NOW,
  });
  assert.equal(withTip.subtotalPaise, 25000);
  assert.equal(withTip.mrpTotalPaise, 29000);
  assert.equal(withTip.mrpSavingsPaise, 4000);
  assert.equal(withTip.deliveryFeePaise, 0);
  assert.equal(withTip.couponFreeDelivery, true);
  assert.equal(withTip.tipPaise, 50000);
  assert.equal(withTip.totalPaise, 75000);

  const nullTip = calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], tipPaise: null, nowMillis: NOW});
  assert.equal(nullTip.tipPaise, 0);

  const badCoupon = calculateBillBreakdown({
    items: [{pricePaise: 10000, quantity: 1}],
    couponCode: 'MISSING',
    nowMillis: NOW,
  });
  assert.equal(badCoupon.couponCode, '');
  assert.equal(badCoupon.couponDiscountPaise, 0);
  assert.equal(badCoupon.couponReason, 'Coupon not found.');

  assert.throws(() => calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], tipPaise: -1}));
  assert.throws(() => calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], tipPaise: 50001}));
  assert.throws(() => calculateBillBreakdown({items: [{pricePaise: 10000, quantity: 1}], tipPaise: 10.5}));
  assert.throws(() => calculateBillBreakdown({items: []}));
  assert.throws(() => calculateBillBreakdown({items: [{pricePaise: 0, quantity: 1}]}));
  assert.throws(() => calculateBillBreakdown({items: [{pricePaise: 1000, quantity: 0}]}));
});

test('sanitizePlatformConfig clamps integers, truncates text, and returns a fresh default copy', () => {
  const def = sanitizePlatformConfig(null);
  assert.deepEqual(def, DEFAULT_PLATFORM_CONFIG);
  assert.notEqual(def, DEFAULT_PLATFORM_CONFIG);

  const sanitized = sanitizePlatformConfig({
    defaultDeliveryFeePaise: -50,
    freeDeliveryThresholdPaise: 999999999,
    handlingFeePaise: 'bad',
    smallCartThresholdPaise: 10000,
    smallCartFeePaise: 50001,
    surgeFeePaise: 1000,
    surgeReason: `  ${'r'.repeat(150)}  `,
    basePrepMinutes: 0,
    bannerMessage: `  ${'b'.repeat(250)}  `,
  });
  assert.equal(sanitized.defaultDeliveryFeePaise, 0);
  assert.equal(sanitized.freeDeliveryThresholdPaise, 10000000);
  assert.equal(sanitized.handlingFeePaise, DEFAULT_PLATFORM_CONFIG.handlingFeePaise);
  assert.equal(sanitized.smallCartThresholdPaise, 10000);
  assert.equal(sanitized.smallCartFeePaise, 50000);
  assert.equal(sanitized.surgeFeePaise, 1000);
  assert.equal(sanitized.surgeReason.length, 120);
  assert.equal(sanitized.basePrepMinutes, 1);
  assert.equal(sanitized.bannerMessage.length, 200);
});
