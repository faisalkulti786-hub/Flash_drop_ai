'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {createHash} = require('node:crypto');
const {HttpsError} = require('firebase-functions/v2/https');
const {
  ROLES,
  documentId,
  uid,
  safeInt,
  requiredText,
  optionalText,
  normalizePhone,
  deliveryDetails,
  rateRef,
  checkAndConsumeRateLimit,
  notify,
  generateNumericCode,
  hashCodeValue,
  verifyCodeValue,
  getRoleFlags,
  requireAdmin,
  requireSupportOrAdmin,
  requireApprovedMerchant,
  requireActivePicker,
  requireApprovedRider,
  writeAuditLog,
  failPolicy,
} = require('../src/rbac');

function createFakeDb(seed = {}) {
  const store = new Map(Object.entries(seed).map(([path, data]) => [path, {...data}]));
  let autoId = 0;

  function makeSnap(path) {
    const has = store.has(path);
    const data = has ? {...store.get(path)} : undefined;
    const parts = path.split('/');
    return {
      exists: has,
      id: parts[parts.length - 1],
      ref: makeDocRef(path),
      data: () => (has ? {...data} : undefined),
      get: (field) => (has ? data[field] : undefined),
    };
  }

  function makeDocRef(path) {
    return {
      path,
      id: path.split('/').pop(),
      collection: (sub) => makeColRef(`${path}/${sub}`),
      get: async () => makeSnap(path),
      set: async (data, options) => {
        if (options?.merge && store.has(path)) {
          store.set(path, {...store.get(path), ...data});
        } else {
          store.set(path, {...data});
        }
      },
      create: async (data) => {
        if (store.has(path)) throw new Error(`Document already exists: ${path}`);
        store.set(path, {...data});
      },
      update: async (data) => {
        if (!store.has(path)) throw new Error(`Document not found: ${path}`);
        store.set(path, {...store.get(path), ...data});
      },
    };
  }

  function makeColRef(prefix) {
    return {
      doc: (id) => {
        const docId = id ?? `auto_${++autoId}`;
        return makeDocRef(`${prefix}/${docId}`);
      },
    };
  }

  function makeTx() {
    const ops = [];
    return {
      ops,
      get: async (ref) => makeSnap(ref.path),
      set: (ref, data) => {
        ops.push({op: 'set', path: ref.path, data});
        store.set(ref.path, {...data});
      },
      create: (ref, data) => {
        if (store.has(ref.path)) throw new Error(`Document already exists: ${ref.path}`);
        ops.push({op: 'create', path: ref.path, data});
        store.set(ref.path, {...data});
      },
      update: (ref, data) => {
        ops.push({op: 'update', path: ref.path, data});
        store.set(ref.path, {...(store.get(ref.path) || {}), ...data});
      },
    };
  }

  return {
    store,
    doc: (path) => makeDocRef(path),
    collection: (name) => makeColRef(name),
    makeTx,
  };
}

function assertHttpsError(fn, code) {
  assert.throws(fn, (err) => err instanceof HttpsError && err.code === code);
}

async function assertRejectsHttpsError(promise, code) {
  await assert.rejects(promise, (err) => err instanceof HttpsError && err.code === code);
}

test('ROLES is frozen and defines all supported roles', () => {
  assert.equal(Object.isFrozen(ROLES), true);
  assert.deepEqual(ROLES, {
    CUSTOMER: 'customer',
    MERCHANT: 'merchant',
    PICKER: 'picker',
    RIDER: 'rider',
    SUPPORT: 'support',
    ADMIN: 'admin',
  });
});

test('documentId accepts safe identifiers and rejects unsafe values', () => {
  assert.equal(documentId('order_123-ABC'), 'order_123-ABC');
  assert.equal(documentId('a'), 'a');
  assert.equal(documentId('x'.repeat(128)), 'x'.repeat(128));
  for (const bad of ['', 'x'.repeat(129), 'a/b', 'a b', 'a.b', '../secret', null, undefined, 42]) {
    assertHttpsError(() => documentId(bad), 'invalid-argument');
  }
});

test('uid extracts authenticated user id and rejects unauthenticated requests', () => {
  assert.equal(uid({auth: {uid: 'user-1'}}), 'user-1');
  for (const bad of [undefined, null, {}, {auth: {}}, {auth: {uid: ''}}, {auth: {uid: 123}}]) {
    assertHttpsError(() => uid(bad), 'unauthenticated');
  }
});

test('safeInt enforces integer bounds and rejects non-safe values', () => {
  assert.equal(safeInt(0, 0, 10, 'count'), 0);
  assert.equal(safeInt(10, 0, 10, 'count'), 10);
  assert.equal(safeInt(5, 0, 10, 'count'), 5);
  for (const bad of [-1, 11, 1.5, NaN, Infinity, '5', null, Number.MAX_SAFE_INTEGER + 1]) {
    assert.throws(
      () => safeInt(bad, 0, 10, 'custom field'),
      (err) => err instanceof HttpsError && err.code === 'invalid-argument' && err.message.includes('custom field'),
    );
  }
});

test('requiredText trims and enforces min/max lengths', () => {
  assert.equal(requiredText('  hello  ', 3, 10, 'greeting'), 'hello');
  assert.equal(requiredText('abc', 3, 3, 'code'), 'abc');
  for (const bad of [null, undefined, 123, '   ', 'ab', '  ab  ', 'abcdefghijk']) {
    assertHttpsError(() => requiredText(bad, 3, 10, 'field'), 'invalid-argument');
  }
});

test('optionalText handles empty/null/undefined and enforces max length', () => {
  assert.equal(optionalText('', 10, 'note'), '');
  assert.equal(optionalText(null, 10, 'note'), '');
  assert.equal(optionalText(undefined, 10, 'note'), '');
  assert.equal(optionalText('   ', 10, 'note'), '');
  assert.equal(optionalText('  hi  ', 10, 'note'), 'hi');
  for (const bad of [123, {}, [], true, 'a'.repeat(11)]) {
    assertHttpsError(() => optionalText(bad, 10, 'note'), 'invalid-argument');
  }
});

test('normalizePhone trims valid numbers and rejects short/invalid inputs', () => {
  assert.equal(normalizePhone(' 9999999999 '), '9999999999');
  assert.equal(normalizePhone('+91 98765-43210'), '+91 98765-43210');
  for (const bad of [null, undefined, 9999999999, '', '   ', '123456789', '123-456-789', '1'.repeat(31)]) {
    assertHttpsError(() => normalizePhone(bad), 'invalid-argument');
  }
});

test('deliveryDetails validates contact info and paired lat/lng bounds', () => {
  const minimal = deliveryDetails({
    recipient: '  Asha Rao  ',
    phone: '9876543210',
    address: '12 MG Road, Bengaluru 560001',
    instructions: '',
  });
  assert.deepEqual(minimal, {
    recipient: 'Asha Rao',
    phone: '9876543210',
    address: '12 MG Road, Bengaluru 560001',
    instructions: '',
  });
  assert.equal('latitude' in minimal, false);
  assert.equal('longitude' in minimal, false);

  const withCoords = deliveryDetails({
    recipient: 'Asha Rao',
    phone: '+91 98765 43210',
    address: '12 MG Road, Bengaluru 560001',
    instructions: ' Leave at gate ',
    latitude: 12.9716,
    longitude: 77.5946,
  });
  assert.equal(withCoords.latitude, 12.9716);
  assert.equal(withCoords.longitude, 77.5946);
  assert.equal(withCoords.instructions, 'Leave at gate');

  const boundary = deliveryDetails({
    recipient: 'Edge User',
    phone: '9876543210',
    address: '12 Sample Street, Sample City',
    latitude: -90,
    longitude: 180,
  });
  assert.equal(boundary.latitude, -90);
  assert.equal(boundary.longitude, 180);

  const base = {recipient: 'Asha Rao', phone: '9876543210', address: '12 MG Road, Bengaluru 560001'};
  assertHttpsError(() => deliveryDetails(null), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: 12.9}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, longitude: 77.5}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: 90.01, longitude: 0}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: -91, longitude: 0}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: 0, longitude: 180.1}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: 0, longitude: -181}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: NaN, longitude: 77.5}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: Infinity, longitude: 77.5}), 'invalid-argument');
  assertHttpsError(() => deliveryDetails({...base, latitude: '12.9', longitude: 77.5}), 'invalid-argument');
});

test('generateNumericCode returns zero-padded digits and validates length', () => {
  for (let i = 0; i < 20; i++) {
    assert.match(generateNumericCode(), /^\d{4}$/);
  }
  assert.match(generateNumericCode(1), /^\d{1}$/);
  assert.match(generateNumericCode(6), /^\d{6}$/);
  assert.match(generateNumericCode(12), /^\d{12}$/);
  for (const bad of [0, -1, 13, 4.5, '4', null]) {
    assert.throws(() => generateNumericCode(bad), RangeError);
  }
});

test('hashCodeValue and verifyCodeValue perform timing-safe hash checks', () => {
  const hash = hashCodeValue('pickup:order_1', '0429');
  assert.match(hash, /^[a-f0-9]{64}$/);
  assert.equal(hash, hashCodeValue('pickup:order_1', '0429'));
  assert.notEqual(hash, hashCodeValue('pickup:order_2', '0429'));
  assert.notEqual(hash, hashCodeValue('pickup:order_1', '0428'));

  assert.equal(verifyCodeValue('pickup:order_1', '0429', hash), true);
  assert.equal(verifyCodeValue('pickup:order_1', '0429', hash.toUpperCase()), true);
  assert.equal(verifyCodeValue('pickup:order_1', '0428', hash), false);
  assert.equal(verifyCodeValue('pickup:order_2', '0429', hash), false);
  assert.equal(verifyCodeValue('pickup:order_1', '0429', 'not-a-hash'), false);
  assert.equal(verifyCodeValue('pickup:order_1', '0429', hash.slice(0, 62)), false);
  assert.equal(verifyCodeValue('', '0429', hash), false);
  assert.equal(verifyCodeValue('pickup:order_1', '', hash), false);
  assert.equal(verifyCodeValue('pickup:order_1', '0429', null), false);

  assert.throws(() => hashCodeValue('', '0429'), TypeError);
  assert.throws(() => hashCodeValue('salt', ''), TypeError);
  assert.throws(() => hashCodeValue(123, '0429'), TypeError);
});

test('getRoleFlags returns accurate role state across all account collections', async () => {
  const db = createFakeDb({
    'admin_accounts/super': {status: 'active'},
    'support_accounts/super': {status: 'active'},
    'merchant_accounts/super': {status: 'approved', storeName: 'Super Mart'},
    'picker_accounts/super': {status: 'active', merchantId: 'super'},
    'rider_accounts/super': {status: 'approved', online: true},

    'admin_accounts/inactive': {status: 'revoked'},
    'support_accounts/inactive': {status: 'revoked'},
    'merchant_accounts/inactive': {status: 'pending', storeName: 'Pending Shop'},
    'picker_accounts/inactive': {status: 'active'},
    'rider_accounts/inactive': {status: 'suspended', online: true},
  });

  await assertRejectsHttpsError(getRoleFlags(db, ''), 'unauthenticated');

  const customer = await getRoleFlags(db, 'plain');
  assert.deepEqual(customer, {
    isAdmin: false,
    isSupport: false,
    merchantStatus: null,
    merchantStoreName: null,
    isApprovedMerchant: false,
    pickerStatus: null,
    pickerMerchantId: null,
    isActivePicker: false,
    riderStatus: null,
    riderOnline: false,
    isApprovedRider: false,
    roles: ['customer'],
  });

  const superFlags = await getRoleFlags(db, 'super');
  assert.equal(superFlags.isAdmin, true);
  assert.equal(superFlags.isSupport, true);
  assert.equal(superFlags.isApprovedMerchant, true);
  assert.equal(superFlags.merchantStoreName, 'Super Mart');
  assert.equal(superFlags.isActivePicker, true);
  assert.equal(superFlags.pickerMerchantId, 'super');
  assert.equal(superFlags.isApprovedRider, true);
  assert.equal(superFlags.riderOnline, true);
  assert.deepEqual(superFlags.roles, ['customer', 'merchant', 'picker', 'rider', 'support', 'admin']);

  const inactive = await getRoleFlags(db, 'inactive');
  assert.equal(inactive.isAdmin, false);
  assert.equal(inactive.isSupport, false);
  assert.equal(inactive.isApprovedMerchant, false);
  assert.equal(inactive.merchantStatus, 'pending');
  assert.equal(inactive.isActivePicker, false);
  assert.equal(inactive.pickerStatus, 'active');
  assert.equal(inactive.pickerMerchantId, null);
  assert.equal(inactive.isApprovedRider, false);
  assert.equal(inactive.riderStatus, 'suspended');
  assert.deepEqual(inactive.roles, ['customer']);
});

test('role guards allow authorized accounts and reject missing or inactive accounts', async () => {
  const db = createFakeDb({
    'admin_accounts/admin1': {status: 'active'},
    'support_accounts/admin1': {status: 'active'},
    'support_accounts/sup1': {status: 'active'},
    'admin_accounts/revokedAdmin': {status: 'revoked'},
    'merchant_accounts/m1': {status: 'approved', storeName: 'Fresh'},
    'merchant_accounts/mPending': {status: 'pending'},
    'picker_accounts/p1': {status: 'active', merchantId: 'm1'},
    'picker_accounts/pNoMerchant': {status: 'active', merchantId: ''},
    'rider_accounts/r1': {status: 'approved', fullName: 'Rider One'},
    'rider_accounts/rPending': {status: 'pending'},
  });
  const tx = db.makeTx();

  assert.equal((await requireAdmin(tx, db, 'admin1')).status, 'active');
  assert.equal((await requireAdmin(null, db, 'admin1')).status, 'active');
  await assertRejectsHttpsError(requireAdmin(tx, db, 'revokedAdmin'), 'permission-denied');
  await assertRejectsHttpsError(requireAdmin(null, db, 'missing'), 'permission-denied');

  assert.equal(await requireSupportOrAdmin(tx, db, 'admin1'), ROLES.ADMIN);
  assert.equal(await requireSupportOrAdmin(null, db, 'sup1'), ROLES.SUPPORT);
  await assertRejectsHttpsError(requireSupportOrAdmin(tx, db, 'missing'), 'permission-denied');

  assert.equal((await requireApprovedMerchant(tx, db, 'm1')).storeName, 'Fresh');
  await assertRejectsHttpsError(requireApprovedMerchant(null, db, 'mPending'), 'permission-denied');

  assert.equal((await requireActivePicker(tx, db, 'p1')).merchantId, 'm1');
  await assertRejectsHttpsError(requireActivePicker(null, db, 'pNoMerchant'), 'permission-denied');
  await assertRejectsHttpsError(requireActivePicker(tx, db, 'missing'), 'permission-denied');

  assert.equal((await requireApprovedRider(tx, db, 'r1')).fullName, 'Rider One');
  await assertRejectsHttpsError(requireApprovedRider(null, db, 'rPending'), 'permission-denied');
});

test('rateRef hashes userId and checkAndConsumeRateLimit handles limit and clock skew', async () => {
  const db = createFakeDb();
  const expectedHash = createHash('sha256').update('secret-user-id').digest('hex');
  const ref = rateRef(db, 'support', 'secret-user-id');
  assert.equal(ref.path, `rate_limits/support_${expectedHash}`);
  assertHttpsError(() => rateRef(db, 'bad/kind', 'u1'), 'invalid-argument');
  assertHttpsError(() => rateRef(db, 'support', ''), 'invalid-argument');

  const now = 1700000000000;
  const tx = db.makeTx();
  assert.deepEqual(await checkAndConsumeRateLimit(tx, db, 'support', 'u1', 2, 60000, now), {
    windowStartMillis: now,
    count: 1,
  });
  // Backwards clock skew inside the active window preserves windowStartMillis and still counts.
  assert.deepEqual(await checkAndConsumeRateLimit(tx, db, 'support', 'u1', 2, 60000, now - 10000), {
    windowStartMillis: now,
    count: 2,
  });
  await assertRejectsHttpsError(
    checkAndConsumeRateLimit(tx, db, 'support', 'u1', 2, 60000, now - 5000),
    'resource-exhausted',
  );
  // After the window advances, counter resets.
  assert.deepEqual(await checkAndConsumeRateLimit(tx, db, 'support', 'u1', 2, 60000, now + 60000), {
    windowStartMillis: now + 60000,
    count: 1,
  });
  await assertRejectsHttpsError(
    checkAndConsumeRateLimit(tx, db, 'support', 'u1', 0, 60000, now),
    'failed-precondition',
  );
});

test('notify uses create vs overwrite set and allowlists metadata keys', () => {
  const db = createFakeDb();
  const tx = db.makeTx();

  notify(tx, db, 'u1', 'n1', 'Hello', 'World', {
    category: '  order  ',
    orderId: 'ord_1',
    ticketId: '',
    offerId: 'x'.repeat(129),
    dangerousKey: 'blocked',
  });
  assert.equal(tx.ops[0].op, 'create');
  assert.equal(tx.ops[0].path, 'users/u1/notifications/n1');
  assert.equal(tx.ops[0].data.read, false);
  assert.equal(tx.ops[0].data.category, 'order');
  assert.equal(tx.ops[0].data.orderId, 'ord_1');
  assert.equal('ticketId' in tx.ops[0].data, false);
  assert.equal('offerId' in tx.ops[0].data, false);
  assert.equal('dangerousKey' in tx.ops[0].data, false);

  notify(tx, db, 'u1', 'n1', 'Updated', 'Body', {
    overwrite: true,
    ticketId: 't_1',
  });
  assert.equal(tx.ops[1].op, 'set');
  assert.equal(tx.ops[1].data.title, 'Updated');
  assert.equal(tx.ops[1].data.ticketId, 't_1');
  assert.equal('overwrite' in tx.ops[1].data, false);
});

test('writeAuditLog supports tx set, create-only writer, and direct db write', async () => {
  const db = createFakeDb();
  const tx = db.makeTx();

  const id1 = writeAuditLog(tx, db, {
    actorId: 'admin1',
    actorRole: 'admin',
    action: 'update_config',
    targetType: 'platform_config',
    targetId: 'default',
    details: {fee: 2500},
  });
  assert.equal(typeof id1, 'string');
  assert.equal(db.store.get(`audit_logs/${id1}`).action, 'update_config');
  assert.deepEqual(db.store.get(`audit_logs/${id1}`).details, {fee: 2500});

  const created = [];
  const createOnlyWriter = {create: (ref, payload) => created.push({path: ref.path, payload})};
  const id2 = writeAuditLog(createOnlyWriter, db, {
    actorId: 123,
    details: ['not-an-object'],
  });
  assert.equal(created.length, 1);
  assert.equal(created[0].path, `audit_logs/${id2}`);
  assert.equal(created[0].payload.actorId, '');
  assert.deepEqual(created[0].payload.details, {});

  const id3 = await writeAuditLog(db, db, {
    actorId: 'sup1',
    actorRole: 'support',
    action: 'close_ticket',
    targetType: 'support_ticket',
    targetId: 't1',
  });
  assert.equal(db.store.get(`audit_logs/${id3}`).targetId, 't1');
});

test('failPolicy passes through HttpsError and wraps plain Error', () => {
  assert.equal(failPolicy(() => 42), 42);
  const original = new HttpsError('already-exists', 'Duplicate');
  assert.throws(
    () => failPolicy(() => {
      throw original;
    }),
    (err) => err === original,
  );
  assert.throws(
    () => failPolicy(() => {
      throw new Error('Bad policy');
    }),
    (err) => err instanceof HttpsError && err.code === 'failed-precondition' && err.message === 'Bad policy',
  );
});
