'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {sanitizeAreaHint, computeRiderPayout} = require('../src/fulfillment');
const {generateCareCode} = require('../src/admin_ops');

const EXPECTED_EXPORTS = [
  'suggestSandboxProducts',
  'markNotificationRead',
  'markAllNotificationsRead',
  'requestAccountDeletion',
  'submitSupportTicket',
  'closeSupportTicket',
  'applyForMerchant',
  'reviewMerchantApplication',
  'saveMerchantProduct',
  'setSandboxProductImage',
  'createGroupOffer',
  'joinGroupOffer',
  'leaveGroupOffer',
  'requestSandboxDeliveryQuote',
  'requestSandboxCartQuote',
  'placeSandboxCartCodOrder',
  'createRazorpayTestOrder',
  'verifyRazorpayTestPayment',
  'placeGroupCodOrder',
  'merchantOrderAction',
  'cancelPendingCodOrder',
  'razorpayWebhook',
  'expirePendingGroups',
  'applyForRider',
  'setRiderAvailability',
  'updateRiderLocation',
  'pickerOrderAction',
  'riderAcceptDelivery',
  'riderUpdateDelivery',
  'submitOrderReview',
  'getMyRoleSummary',
  'reviewRiderApplication',
  'setStaffRole',
  'updatePlatformConfig',
  'upsertCoupon',
  'adminSetProductStatus',
  'cancelMerchantGroupOffer',
  'updateMerchantStoreSettings',
  'adjustMerchantProductStock',
  'replySupportTicket',
  'updateSupportTicketStatus',
  'issueSupportCredit',
  'processAccountDeletion',
  'adminProcessRefund',
  'getAdminOverview',
].sort();

test('sanitizeAreaHint strips street details, long digits, and falls back safely', () => {
  assert.equal(sanitizeAreaHint('12 MG Road, Flat 402, Indiranagar 560038'), 'Indiranagar');
  assert.equal(sanitizeAreaHint('42 Secret Lane, 3rd Cross, Koramangala 560034'), 'Koramangala');
  assert.equal(sanitizeAreaHint('123 Main Street'), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint('12 Main Street, 560001'), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint('12 Main Street, A'), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint(''), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint(null), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint(undefined), 'Nearby delivery zone');
  assert.equal(sanitizeAreaHint(`12 Street, ${'Area'.repeat(25)}`).length, 60);
});

test('computeRiderPayout enforces minimum 2500 floor, default 3500, and adds tip once', () => {
  assert.deepEqual(computeRiderPayout({}), {basePaise: 3500, tipPaise: 0, payoutPaise: 3500});
  assert.deepEqual(computeRiderPayout({deliveryFeePaise: 0, tipPaise: 500}), {
    basePaise: 3500,
    tipPaise: 500,
    payoutPaise: 4000,
  });
  assert.deepEqual(computeRiderPayout({deliveryFeePaise: 1000, tipPaise: 500}), {
    basePaise: 2500,
    tipPaise: 500,
    payoutPaise: 3000,
  });
  assert.deepEqual(computeRiderPayout({deliveryFeePaise: 2500, tipPaise: 0}), {
    basePaise: 2500,
    tipPaise: 0,
    payoutPaise: 2500,
  });
  assert.deepEqual(computeRiderPayout({deliveryFeePaise: 4500, tipPaise: 1000}), {
    basePaise: 4500,
    tipPaise: 1000,
    payoutPaise: 5500,
  });
  assert.deepEqual(computeRiderPayout({deliveryFeePaise: -100, tipPaise: -50}), {
    basePaise: 3500,
    tipPaise: 0,
    payoutPaise: 3500,
  });
});

test('generateCareCode emits CARE-prefixed 10-character unambiguous codes', () => {
  const seen = new Set();
  for (let i = 0; i < 50; i++) {
    const code = generateCareCode();
    assert.match(code, /^CARE[A-Z0-9]{6}$/);
    assert.doesNotMatch(code.slice(4), /[01IO]/);
    seen.add(code);
  }
  assert.ok(seen.size >= 45);
});

test('functions/src/index.js loads cleanly with all 45 expected exports', () => {
  const backend = require('../src/index');
  const actualExports = Object.keys(backend).sort();
  assert.equal(EXPECTED_EXPORTS.length, 45);
  assert.deepEqual(actualExports, EXPECTED_EXPORTS);
  for (const name of EXPECTED_EXPORTS) {
    assert.equal(typeof backend[name], 'function', `Expected export ${name} to be a function`);
  }
});
