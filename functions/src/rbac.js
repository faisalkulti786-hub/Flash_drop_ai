'use strict';

const {createHash, randomInt, timingSafeEqual} = require('node:crypto');
const {FieldValue} = require('firebase-admin/firestore');
const {HttpsError} = require('firebase-functions/v2/https');
const policy = require('./group_policy');

const ROLES = Object.freeze({
  CUSTOMER: 'customer',
  MERCHANT: 'merchant',
  PICKER: 'picker',
  RIDER: 'rider',
  SUPPORT: 'support',
  ADMIN: 'admin',
});

const DOC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const KIND_RE = /^[A-Za-z0-9_-]{1,64}$/;
const HEX_SHA256_RE = /^[a-f0-9]{64}$/i;
const SAFE_META_KEYS = ['category', 'orderId', 'ticketId', 'offerId'];

function documentId(value) {
  if (typeof value !== 'string' || !DOC_ID_RE.test(value)) {
    throw new HttpsError('invalid-argument', 'Invalid identifier.');
  }
  return value;
}

function uid(request) {
  const value = request?.auth?.uid;
  if (typeof value !== 'string' || value.length === 0) {
    throw new HttpsError('unauthenticated', 'Sign in first.');
  }
  return value;
}

function safeInt(value, min, max, label = 'number') {
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    throw new HttpsError('invalid-argument', `Invalid ${label}.`);
  }
  return value;
}

function requiredText(value, minLen, maxLen, label = 'text') {
  if (typeof value !== 'string') {
    throw new HttpsError('invalid-argument', `Enter a valid ${label}.`);
  }
  const trimmed = value.trim();
  if (trimmed.length < minLen || trimmed.length > maxLen) {
    throw new HttpsError('invalid-argument', `Enter a valid ${label}.`);
  }
  return trimmed;
}

function optionalText(value, maxLen, label = 'text') {
  if (value === null || value === undefined || value === '') {
    return '';
  }
  if (typeof value !== 'string') {
    throw new HttpsError('invalid-argument', `Invalid ${label}.`);
  }
  const trimmed = value.trim();
  if (trimmed.length > maxLen) {
    throw new HttpsError('invalid-argument', `${label} is too long.`);
  }
  return trimmed;
}

function normalizePhone(value) {
  if (typeof value !== 'string') {
    throw new HttpsError('invalid-argument', 'Enter a valid phone number.');
  }
  const trimmed = value.trim();
  if (trimmed.length === 0 || trimmed.length > 30 || trimmed.replace(/\D/g, '').length < 10) {
    throw new HttpsError('invalid-argument', 'Enter a valid phone number.');
  }
  return trimmed;
}

function deliveryDetails(input) {
  if (!input || typeof input !== 'object') {
    throw new HttpsError('invalid-argument', 'Enter valid delivery details.');
  }
  const recipient = requiredText(input.recipient, 2, 100, 'recipient name');
  const phone = normalizePhone(input.phone);
  const address = requiredText(input.address, 12, 500, 'delivery address');
  const instructions = optionalText(input.instructions, 300, 'Delivery instructions');
  const location = {};
  if (input.latitude !== null && input.latitude !== undefined || input.longitude !== null && input.longitude !== undefined) {
    if (
      typeof input.latitude !== 'number' ||
      typeof input.longitude !== 'number' ||
      !Number.isFinite(input.latitude) ||
      !Number.isFinite(input.longitude) ||
      Math.abs(input.latitude) > 90 ||
      Math.abs(input.longitude) > 180
    ) {
      throw new HttpsError('invalid-argument', 'Invalid delivery location.');
    }
    location.latitude = input.latitude;
    location.longitude = input.longitude;
  }
  return {recipient, phone, address, instructions, ...location};
}

function rateRef(db, kind, userId) {
  if (typeof kind !== 'string' || !KIND_RE.test(kind) || typeof userId !== 'string' || userId.length === 0) {
    throw new HttpsError('invalid-argument', 'Invalid rate limit key.');
  }
  const hash = createHash('sha256').update(userId).digest('hex');
  return db.doc(`rate_limits/${kind}_${hash}`);
}

/**
 * Checks and increments a rate limit counter inside a Firestore transaction.
 * Because this calls tx.set(), callers should perform other tx.get() reads first.
 */
async function checkAndConsumeRateLimit(tx, db, kind, userId, limit, windowMs, nowMillis = Date.now()) {
  const ref = rateRef(db, kind, userId);
  const snap = await tx.get(ref);
  let next;
  try {
    next = policy.rateLimit(snap.exists ? snap.data() : null, nowMillis, limit, windowMs);
  } catch (err) {
    if (err instanceof HttpsError) throw err;
    const message = err?.message || 'Rate limit check failed.';
    if (message.includes('Too many requests')) {
      throw new HttpsError('resource-exhausted', message);
    }
    throw new HttpsError('failed-precondition', message);
  }
  tx.set(ref, next);
  return next;
}

function notify(tx, db, userId, id, title, body, meta = {}) {
  const safeMeta = {};
  let overwrite = false;
  if (meta && typeof meta === 'object') {
    overwrite = meta.overwrite === true;
    for (const key of SAFE_META_KEYS) {
      const value = meta[key];
      if (typeof value === 'string') {
        const trimmed = value.trim();
        if (trimmed.length > 0 && trimmed.length <= 128) {
          safeMeta[key] = trimmed;
        }
      }
    }
  }
  const ref = db.collection('users').doc(userId).collection('notifications').doc(id);
  const payload = {
    title,
    body,
    read: false,
    createdAt: FieldValue.serverTimestamp(),
    ...safeMeta,
  };
  if (overwrite) {
    tx.set(ref, payload);
  } else {
    tx.create(ref, payload);
  }
}

function generateNumericCode(digits = 4) {
  if (!Number.isInteger(digits) || digits < 1 || digits > 12) {
    throw new RangeError('Code length must be an integer between 1 and 12.');
  }
  const max = 10 ** digits;
  return String(randomInt(0, max)).padStart(digits, '0');
}

function hashCodeValue(salt, code) {
  if (typeof salt !== 'string' || salt.length === 0 || typeof code !== 'string' || code.length === 0) {
    throw new TypeError('Salt and code must be non-empty strings.');
  }
  return createHash('sha256').update(`${salt}:${code}`).digest('hex');
}

function verifyCodeValue(salt, code, expectedHash) {
  if (
    typeof salt !== 'string' ||
    salt.length === 0 ||
    typeof code !== 'string' ||
    code.length === 0 ||
    typeof expectedHash !== 'string' ||
    !HEX_SHA256_RE.test(expectedHash)
  ) {
    return false;
  }
  const actual = Buffer.from(hashCodeValue(salt, code), 'hex');
  const expected = Buffer.from(expectedHash, 'hex');
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

async function readDoc(tx, ref) {
  return tx ? tx.get(ref) : ref.get();
}

async function getRoleFlags(db, userId) {
  if (typeof userId !== 'string' || userId.length === 0) {
    throw new HttpsError('unauthenticated', 'Sign in first.');
  }
  const [adminSnap, supportSnap, merchantSnap, pickerSnap, riderSnap] = await Promise.all([
    db.collection('admin_accounts').doc(userId).get(),
    db.collection('support_accounts').doc(userId).get(),
    db.collection('merchant_accounts').doc(userId).get(),
    db.collection('picker_accounts').doc(userId).get(),
    db.collection('rider_accounts').doc(userId).get(),
  ]);

  const isAdmin = adminSnap.exists && adminSnap.get('status') === 'active';
  const isSupport = supportSnap.exists && supportSnap.get('status') === 'active';

  const merchantStatus = merchantSnap.exists && typeof merchantSnap.get('status') === 'string'
    ? merchantSnap.get('status')
    : null;
  const merchantStoreName = merchantSnap.exists && typeof merchantSnap.get('storeName') === 'string'
    ? merchantSnap.get('storeName')
    : null;
  const isApprovedMerchant = merchantStatus === 'approved';

  const pickerStatus = pickerSnap.exists && typeof pickerSnap.get('status') === 'string'
    ? pickerSnap.get('status')
    : null;
  const pickerMerchantId = pickerSnap.exists && typeof pickerSnap.get('merchantId') === 'string' && pickerSnap.get('merchantId').length > 0
    ? pickerSnap.get('merchantId')
    : null;
  const isActivePicker = pickerStatus === 'active' && pickerMerchantId !== null;

  const riderStatus = riderSnap.exists && typeof riderSnap.get('status') === 'string'
    ? riderSnap.get('status')
    : null;
  const riderOnline = riderSnap.exists ? riderSnap.get('online') === true : false;
  const isApprovedRider = riderStatus === 'approved';

  const roles = [ROLES.CUSTOMER];
  if (isApprovedMerchant) roles.push(ROLES.MERCHANT);
  if (isActivePicker) roles.push(ROLES.PICKER);
  if (isApprovedRider) roles.push(ROLES.RIDER);
  if (isSupport) roles.push(ROLES.SUPPORT);
  if (isAdmin) roles.push(ROLES.ADMIN);

  return {
    isAdmin,
    isSupport,
    merchantStatus,
    merchantStoreName,
    isApprovedMerchant,
    pickerStatus,
    pickerMerchantId,
    isActivePicker,
    riderStatus,
    riderOnline,
    isApprovedRider,
    roles,
  };
}

async function requireAdmin(tx, db, userId) {
  const snap = await readDoc(tx, db.collection('admin_accounts').doc(userId));
  if (!snap.exists || snap.get('status') !== 'active') {
    throw new HttpsError('permission-denied', 'Administrator approval is required.');
  }
  return snap.data();
}

async function requireSupportOrAdmin(tx, db, userId) {
  const [adminSnap, supportSnap] = await Promise.all([
    readDoc(tx, db.collection('admin_accounts').doc(userId)),
    readDoc(tx, db.collection('support_accounts').doc(userId)),
  ]);
  if (adminSnap.exists && adminSnap.get('status') === 'active') {
    return ROLES.ADMIN;
  }
  if (supportSnap.exists && supportSnap.get('status') === 'active') {
    return ROLES.SUPPORT;
  }
  throw new HttpsError('permission-denied', 'Support or administrator access is required.');
}

async function requireApprovedMerchant(tx, db, userId) {
  const snap = await readDoc(tx, db.collection('merchant_accounts').doc(userId));
  if (!snap.exists || snap.get('status') !== 'approved') {
    throw new HttpsError('permission-denied', 'Merchant approval is required.');
  }
  return snap.data();
}

async function requireActivePicker(tx, db, userId) {
  const snap = await readDoc(tx, db.collection('picker_accounts').doc(userId));
  if (
    !snap.exists ||
    snap.get('status') !== 'active' ||
    typeof snap.get('merchantId') !== 'string' ||
    snap.get('merchantId').length === 0
  ) {
    throw new HttpsError('permission-denied', 'Active picker account is required.');
  }
  return snap.data();
}

async function requireApprovedRider(tx, db, userId) {
  const snap = await readDoc(tx, db.collection('rider_accounts').doc(userId));
  if (!snap.exists || snap.get('status') !== 'approved') {
    throw new HttpsError('permission-denied', 'Approved rider account is required.');
  }
  return snap.data();
}

function writeAuditLog(writer, db, {actorId, actorRole, action, targetType, targetId, details = {}} = {}) {
  const ref = db.collection('audit_logs').doc();
  const safeDetails = details && typeof details === 'object' && !Array.isArray(details) ? details : {};
  const payload = {
    actorId: typeof actorId === 'string' ? actorId : '',
    actorRole: typeof actorRole === 'string' ? actorRole : '',
    action: typeof action === 'string' ? action : '',
    targetType: typeof targetType === 'string' ? targetType : '',
    targetId: typeof targetId === 'string' ? targetId : '',
    details: safeDetails,
    createdAt: FieldValue.serverTimestamp(),
  };
  if (writer && writer !== db && typeof writer.set === 'function') {
    writer.set(ref, payload);
    return ref.id;
  }
  if (writer && writer !== db && typeof writer.create === 'function') {
    writer.create(ref, payload);
    return ref.id;
  }
  return ref.set(payload).then(() => ref.id);
}

function failPolicy(cb) {
  try {
    return cb();
  } catch (e) {
    if (e instanceof HttpsError) throw e;
    throw new HttpsError('failed-precondition', e?.message || 'Policy check failed.');
  }
}

module.exports = {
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
};
