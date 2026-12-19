'use strict';
const {FieldValue, Timestamp} = require('firebase-admin/firestore');
const policy = require('./group_policy');

const QUOTE_RETENTION_MS = 24 * 60 * 60 * 1000;

async function runTxWithRetry(db, fn, maxAttempts = 4) {
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      return await db.runTransaction(fn);
    } catch (err) {
      const retryable = err?.code === 3 && /Transaction is invalid or closed/i.test(String(err?.details || err?.message || ''));
      if (!retryable || attempt === maxAttempts) throw err;
      await new Promise((resolve) => setTimeout(resolve, 40 * attempt));
    }
  }
}

async function expireOffer(db, offerRef, nowMillis = Date.now()) {
  await runTxWithRetry(db, async (tx) => {
    const offer = await tx.get(offerRef);
    if (!offer.exists) return;
    const g = offer.data();
    if (g.expiryQuarantined === true) return;
    if (
      !g.deadline ||
      typeof g.deadline.toMillis !== 'function' ||
      !Number.isInteger(g.target) ||
      g.target < 2 ||
      typeof g.productId !== 'string' ||
      g.productId.length === 0
    ) {
      throw new Error('Offer record requires review.');
    }
    const transition = policy.expiryTransition({status: g.status, count: g.count, target: g.target, deadlineMillis: g.deadline.toMillis()}, nowMillis);
    if (!transition) return;
    const productRef = db.collection('products').doc(g.productId);
    const product = await tx.get(productRef);
    const reservedStock = product.exists ? product.get('reservedStock') : undefined;
    const availableStock = product.exists ? product.get('availableStock') : undefined;
    if (
      !product.exists ||
      !Number.isInteger(reservedStock) ||
      reservedStock < g.target ||
      !Number.isInteger(availableStock) ||
      availableStock < 0
    ) {
      throw new Error('Reserved stock requires review.');
    }
    const members = await tx.get(offerRef.collection('members'));
    tx.update(productRef, {availableStock: FieldValue.increment(g.target), reservedStock: FieldValue.increment(-g.target)});
    tx.update(offerRef, {...transition, expiredAt: FieldValue.serverTimestamp()});
    for (const member of members.docs) {
      tx.create(
        db.collection('users').doc(member.id).collection('notifications').doc(`group_${offerRef.id}_expired`),
        {title:'Group offer closed', body:'The group did not reach its target; no order was created.', read:false, createdAt:FieldValue.serverTimestamp()},
      );
    }
  });
}

async function expireDraft(db, draftRef, nowMillis = Date.now()) {
  await runTxWithRetry(db, async (tx) => {
    const draft = await tx.get(draftRef);
    if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('expiryQuarantined') === true) return;
    const checkoutDeadline = draft.get('checkoutDeadline');
    if (!checkoutDeadline || typeof checkoutDeadline.toMillis !== 'function') {
      throw new Error('Draft checkout deadline requires review.');
    }
    if (checkoutDeadline.toMillis() > nowMillis) return;
    const productId = draft.get('productId');
    if (typeof productId !== 'string' || productId.length === 0) {
      throw new Error('Draft product requires review.');
    }
    const productRef = db.collection('products').doc(productId);
    const product = await tx.get(productRef);
    const reservedStock = product.exists ? product.get('reservedStock') : undefined;
    const availableStock = product.exists ? product.get('availableStock') : undefined;
    if (
      !product.exists ||
      !Number.isInteger(reservedStock) ||
      reservedStock < 1 ||
      !Number.isInteger(availableStock) ||
      availableStock < 0
    ) {
      throw new Error('Reserved stock requires review.');
    }
    tx.update(productRef, {availableStock: FieldValue.increment(1), reservedStock: FieldValue.increment(-1)});
    tx.update(draftRef, {status: 'expired', expiredAt: FieldValue.serverTimestamp()});
    const userId = draftRef.parent.parent.id;
    tx.create(
      db.collection('users').doc(userId).collection('notifications').doc(`group_${draftRef.id}_checkout_expired`),
      {title:'Checkout window closed', body:'Your reserved item was released. Other shoppers are unaffected.', read:false, createdAt:FieldValue.serverTimestamp()},
    );
  });
}

async function processExpiryBatch(items, expire) {
  const failures = [];
  for (const item of items) {
    try {
      await expire(item.ref);
    } catch (error) {
      failures.push({path: item.ref.path, error});
    }
  }
  return failures;
}

async function markExpiryFailure(db, ref, maxAttempts = 5, errorMessage = '') {
  const cap = Number.isInteger(maxAttempts) && maxAttempts >= 1 ? maxAttempts : 5;
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return {quarantined: false, attempts: 0};
    const current = snap.get('expiryAttempts');
    const prevAttempts = Number.isInteger(current) && current >= 0 ? current : 0;
    const attempts = prevAttempts + 1;
    const quarantined = attempts >= cap;
    tx.update(ref, {
      expiryAttempts: attempts,
      expiryQuarantined: quarantined,
      lastExpiryError: typeof errorMessage === 'string' ? errorMessage.slice(0, 300) : '',
      lastExpiryAttemptAt: FieldValue.serverTimestamp(),
    });
    return {quarantined, attempts};
  });
}

async function cleanupExpiredQuotes(db, nowMillis = Date.now(), limit = 100) {
  const safeLimit = Number.isInteger(limit) && limit >= 1 ? Math.min(limit, 500) : 100;
  const cutoff = Timestamp.fromMillis(nowMillis - QUOTE_RETENTION_MS);
  const snapshot = await db
    .collection('delivery_quotes')
    .where('status', '==', 'available')
    .where('expiresAt', '<=', cutoff)
    .limit(safeLimit)
    .get();
  if (snapshot.empty) return {deleted: 0, skipped: 0};
  const batch = db.batch();
  let deleted = 0;
  let skipped = 0;
  for (const doc of snapshot.docs) {
    if (
      doc.get('razorpayVerified') === true ||
      doc.get('razorpayCreating') === true ||
      typeof doc.get('razorpayOrderId') === 'string'
    ) {
      skipped += 1;
      continue;
    }
    batch.delete(doc.ref);
    deleted += 1;
  }
  if (deleted > 0) {
    await batch.commit();
  }
  return {deleted, skipped};
}

module.exports = {
  expireOffer,
  expireDraft,
  processExpiryBatch,
  markExpiryFailure,
  cleanupExpiredQuotes,
};
