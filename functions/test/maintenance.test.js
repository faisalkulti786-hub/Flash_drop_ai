'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {Timestamp} = require('firebase-admin/firestore');
const {
  expireOffer,
  expireDraft,
  processExpiryBatch,
  markExpiryFailure,
  cleanupExpiredQuotes,
} = require('../src/maintenance');

function applyPatch(current, patch) {
  const next = {...current};
  for (const [key, value] of Object.entries(patch)) {
    if (value && typeof value === 'object' && value.constructor?.name === 'NumericIncrementTransform') {
      const base = typeof next[key] === 'number' ? next[key] : 0;
      next[key] = base + value.operand;
    } else {
      next[key] = value;
    }
  }
  return next;
}

function createMockDb(seed = {}) {
  const store = new Map(Object.entries(seed).map(([path, data]) => [path, {...data}]));

  function makeSnap(path) {
    const exists = store.has(path);
    const data = exists ? {...store.get(path)} : undefined;
    return {
      exists,
      id: path.split('/').pop(),
      ref: makeDocRef(path),
      data: () => (exists ? {...data} : undefined),
      get: (field) => (exists ? data[field] : undefined),
    };
  }

  function makeDocRef(path) {
    const parts = path.split('/');
    const parentCol = parts.length >= 2 ? parts.slice(0, -1).join('/') : '';
    const grandParent = parts.length >= 3 ? parts.slice(0, -2).join('/') : '';
    return {
      path,
      id: parts[parts.length - 1],
      parent: grandParent ? {parent: makeDocRef(grandParent), path: parentCol} : {path: parentCol},
      collection: (sub) => makeColRef(`${path}/${sub}`),
      get: async () => makeSnap(path),
    };
  }

  function makeQuery(prefix, filters = [], maxLimit = Infinity) {
    const query = {
      where: (field, op, value) => makeQuery(prefix, [...filters, {field, op, value}], maxLimit),
      limit: (n) => makeQuery(prefix, filters, n),
      get: async () => {
        const docs = [];
        for (const [path, data] of store.entries()) {
          if (!path.startsWith(`${prefix}/`)) continue;
          const rest = path.slice(prefix.length + 1);
          if (rest.includes('/')) continue;
          let match = true;
          for (const {field, op, value} of filters) {
            const actual = data[field];
            if (op === '==') {
              if (actual !== value) match = false;
            } else if (op === '<=') {
              const a = typeof actual?.toMillis === 'function' ? actual.toMillis() : actual;
              const v = typeof value?.toMillis === 'function' ? value.toMillis() : value;
              if (!(a <= v)) match = false;
            }
          }
          if (match) docs.push(makeSnap(path));
          if (docs.length >= maxLimit) break;
        }
        return {empty: docs.length === 0, size: docs.length, docs};
      },
    };
    return query;
  }

  function makeColRef(prefix) {
    return {
      ...makeQuery(prefix),
      doc: (id) => makeDocRef(`${prefix}/${id}`),
    };
  }

  return {
    store,
    doc: (path) => makeDocRef(path),
    collection: (name) => makeColRef(name),
    runTransaction: async (fn) => {
      const staged = [];
      const tx = {
        get: async (target) => {
          if (typeof target.where === 'function') return target.get();
          return makeSnap(target.path);
        },
        update: (ref, patch) => staged.push({op: 'update', path: ref.path, patch}),
        create: (ref, data) => staged.push({op: 'create', path: ref.path, data}),
      };
      const result = await fn(tx);
      for (const s of staged) {
        if (s.op === 'update') {
          store.set(s.path, applyPatch(store.get(s.path) || {}, s.patch));
        } else if (s.op === 'create') {
          if (store.has(s.path)) throw new Error(`Already exists: ${s.path}`);
          store.set(s.path, {...s.data});
        }
      }
      return result;
    },
    batch: () => {
      const deletes = [];
      return {
        delete: (ref) => deletes.push(ref.path),
        commit: async () => {
          for (const path of deletes) store.delete(path);
        },
      };
    },
  };
}

test('one failed expiry does not prevent later records from being processed', async () => {
  const visited = [];
  const records = ['first', 'broken', 'last'].map((path) => ({ref: {path}}));
  const failures = await processExpiryBatch(records, async (ref) => {
    visited.push(ref.path);
    if (ref.path === 'broken') throw new Error('stock mismatch');
  });
  assert.deepEqual(visited, ['first', 'broken', 'last']);
  assert.equal(failures.length, 1);
  assert.equal(failures[0].path, 'broken');
});

test('expireOffer releases reserved stock and notifies members on expired open offer', async () => {
  const now = 1700000000000;
  const db = createMockDb({
    'products/p1': {availableStock: 1, reservedStock: 3},
    'group_offers/o1': {status: 'open', count: 1, target: 3, productId: 'p1', deadline: Timestamp.fromMillis(now - 1000)},
    'group_offers/o1/members/u1': {userId: 'u1'},
    'group_offers/o1/members/u2': {userId: 'u2'},
  });

  await expireOffer(db, db.doc('group_offers/o1'), now);
  assert.equal(db.store.get('products/p1').availableStock, 4);
  assert.equal(db.store.get('products/p1').reservedStock, 0);
  assert.equal(db.store.get('group_offers/o1').status, 'expired');
  assert.equal(db.store.has('users/u1/notifications/group_o1_expired'), true);
  assert.equal(db.store.has('users/u2/notifications/group_o1_expired'), true);
});

test('expireOffer rejects insufficient or undefined stock and skips quarantined or unexpired offers', async () => {
  const now = 1700000000000;

  const lowStockDb = createMockDb({
    'products/p1': {availableStock: 0, reservedStock: 2},
    'group_offers/o1': {status: 'open', count: 1, target: 3, productId: 'p1', deadline: Timestamp.fromMillis(now - 1)},
  });
  await assert.rejects(expireOffer(lowStockDb, lowStockDb.doc('group_offers/o1'), now), /Reserved stock requires review/);
  assert.equal(lowStockDb.store.get('group_offers/o1').status, 'open');

  const undefStockDb = createMockDb({
    'products/p1': {availableStock: 0},
    'group_offers/o1': {status: 'open', count: 1, target: 3, productId: 'p1', deadline: Timestamp.fromMillis(now - 1)},
  });
  await assert.rejects(expireOffer(undefStockDb, undefStockDb.doc('group_offers/o1'), now), /Reserved stock requires review/);

  const quarantinedDb = createMockDb({
    'products/p1': {availableStock: 0, reservedStock: 0},
    'group_offers/o1': {
      status: 'open',
      count: 1,
      target: 3,
      productId: 'p1',
      expiryQuarantined: true,
      deadline: Timestamp.fromMillis(now - 1),
    },
  });
  await expireOffer(quarantinedDb, quarantinedDb.doc('group_offers/o1'), now);
  assert.equal(quarantinedDb.store.get('group_offers/o1').status, 'open');

  const unexpiredDb = createMockDb({
    'products/p1': {availableStock: 0, reservedStock: 3},
    'group_offers/o1': {status: 'open', count: 1, target: 3, productId: 'p1', deadline: Timestamp.fromMillis(now + 5000)},
  });
  await expireOffer(unexpiredDb, unexpiredDb.doc('group_offers/o1'), now);
  assert.equal(unexpiredDb.store.get('group_offers/o1').status, 'open');
  assert.equal(unexpiredDb.store.get('products/p1').reservedStock, 3);

  const malformedDb = createMockDb({
    'group_offers/o1': {status: 'open', count: 0, target: 1, productId: 'p1'},
  });
  await assert.rejects(expireOffer(malformedDb, malformedDb.doc('group_offers/o1'), now), /Offer record requires review/);
});

test('expireDraft releases one reserved item, notifies shopper, and skips invalid states', async () => {
  const now = 1700000000000;
  const db = createMockDb({
    'products/p1': {availableStock: 2, reservedStock: 1},
    'users/u1/group_checkout_drafts/o1': {
      status: 'awaiting_checkout',
      productId: 'p1',
      checkoutDeadline: Timestamp.fromMillis(now),
    },
    'users/u2/group_checkout_drafts/o1': {
      status: 'awaiting_checkout',
      productId: 'p1',
      checkoutDeadline: Timestamp.fromMillis(now + 5000),
    },
    'users/u3/group_checkout_drafts/o1': {
      status: 'awaiting_checkout',
      productId: 'p1',
      expiryQuarantined: true,
      checkoutDeadline: Timestamp.fromMillis(now - 5000),
    },
  });

  await expireDraft(db, db.doc('users/u1/group_checkout_drafts/o1'), now);
  await expireDraft(db, db.doc('users/u2/group_checkout_drafts/o1'), now);
  await expireDraft(db, db.doc('users/u3/group_checkout_drafts/o1'), now);

  assert.equal(db.store.get('products/p1').availableStock, 3);
  assert.equal(db.store.get('products/p1').reservedStock, 0);
  assert.equal(db.store.get('users/u1/group_checkout_drafts/o1').status, 'expired');
  assert.equal(db.store.has('users/u1/notifications/group_o1_checkout_expired'), true);
  assert.equal(db.store.get('users/u2/group_checkout_drafts/o1').status, 'awaiting_checkout');
  assert.equal(db.store.get('users/u3/group_checkout_drafts/o1').status, 'awaiting_checkout');

  const badStockDb = createMockDb({
    'products/p1': {availableStock: 1, reservedStock: 0},
    'users/u1/group_checkout_drafts/o1': {
      status: 'awaiting_checkout',
      productId: 'p1',
      checkoutDeadline: Timestamp.fromMillis(now - 10),
    },
  });
  await assert.rejects(expireDraft(badStockDb, badStockDb.doc('users/u1/group_checkout_drafts/o1'), now), /Reserved stock requires review/);
});

test('markExpiryFailure quarantines after threshold and truncates error messages', async () => {
  const db = createMockDb({'group_offers/o1': {status: 'open', expiryAttempts: 1}});
  const ref = db.doc('group_offers/o1');

  const missing = await markExpiryFailure(db, db.doc('group_offers/missing'), 3, 'err');
  assert.deepEqual(missing, {quarantined: false, attempts: 0});

  const second = await markExpiryFailure(db, ref, 3, 'stock err');
  assert.deepEqual(second, {quarantined: false, attempts: 2});
  assert.equal(db.store.get('group_offers/o1').expiryQuarantined, false);

  const third = await markExpiryFailure(db, ref, 3, 'e'.repeat(400));
  assert.deepEqual(third, {quarantined: true, attempts: 3});
  assert.equal(db.store.get('group_offers/o1').expiryQuarantined, true);
  assert.equal(db.store.get('group_offers/o1').lastExpiryError.length, 300);
});

test('cleanupExpiredQuotes deletes stale plain quotes and skips Razorpay quotes', async () => {
  const now = 1700000000000;
  const oldTs = Timestamp.fromMillis(now - 25 * 60 * 60 * 1000);
  const recentTs = Timestamp.fromMillis(now - 60 * 60 * 1000);

  const db = createMockDb({
    'delivery_quotes/plain_old': {status: 'available', expiresAt: oldTs},
    'delivery_quotes/plain_recent': {status: 'available', expiresAt: recentTs},
    'delivery_quotes/used_old': {status: 'used', expiresAt: oldTs},
    'delivery_quotes/rzp_verified': {status: 'available', expiresAt: oldTs, razorpayVerified: true},
    'delivery_quotes/rzp_creating': {status: 'available', expiresAt: oldTs, razorpayCreating: true},
    'delivery_quotes/rzp_order': {status: 'available', expiresAt: oldTs, razorpayOrderId: 'order_abc123'},
  });

  const res = await cleanupExpiredQuotes(db, now, 100);
  assert.deepEqual(res, {deleted: 1, skipped: 3});
  assert.equal(db.store.has('delivery_quotes/plain_old'), false);
  assert.equal(db.store.has('delivery_quotes/plain_recent'), true);
  assert.equal(db.store.has('delivery_quotes/used_old'), true);
  assert.equal(db.store.has('delivery_quotes/rzp_verified'), true);
  assert.equal(db.store.has('delivery_quotes/rzp_creating'), true);
  assert.equal(db.store.has('delivery_quotes/rzp_order'), true);

  const emptyDb = createMockDb();
  assert.deepEqual(await cleanupExpiredQuotes(emptyDb, now, 100), {deleted: 0, skipped: 0});
});

