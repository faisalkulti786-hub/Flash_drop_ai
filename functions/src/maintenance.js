'use strict';
const {FieldValue} = require('firebase-admin/firestore');
const policy = require('./group_policy');

async function expireOffer(db, offerRef, nowMillis = Date.now()) {
  await db.runTransaction(async (tx) => {
    const offer = await tx.get(offerRef);
    if (!offer.exists) return;
    const g = offer.data();
    const transition = policy.expiryTransition({status: g.status, count: g.count, target: g.target, deadlineMillis: g.deadline.toMillis()}, nowMillis);
    if (!transition) return;
    const productRef = db.collection('products').doc(g.productId);
    const product = await tx.get(productRef);
    if (!product.exists || product.get('reservedStock') < g.target) throw new Error('Reserved stock requires review.');
    const members = await tx.get(offerRef.collection('members'));
    tx.update(productRef, {availableStock: FieldValue.increment(g.target), reservedStock: FieldValue.increment(-g.target)});
    tx.update(offerRef, {...transition, expiredAt: FieldValue.serverTimestamp()});
    for (const member of members.docs) tx.create(db.collection('users').doc(member.id).collection('notifications').doc(`group_${offerRef.id}_expired`), {title:'Group offer closed', body:'The group did not reach its target; no order was created.', read:false, createdAt:FieldValue.serverTimestamp()});
  });
}
async function expireDraft(db, draftRef, nowMillis = Date.now()) {
  await db.runTransaction(async (tx) => {
    const draft = await tx.get(draftRef);
    if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('checkoutDeadline').toMillis() > nowMillis) return;
    const productRef = db.collection('products').doc(draft.get('productId'));
    const product = await tx.get(productRef);
    if (!product.exists || product.get('reservedStock') < 1) throw new Error('Reserved stock requires review.');
    tx.update(productRef, {availableStock: FieldValue.increment(1), reservedStock: FieldValue.increment(-1)});
    tx.update(draftRef, {status: 'expired', expiredAt: FieldValue.serverTimestamp()});
    const userId = draftRef.parent.parent.id;
    tx.create(db.collection('users').doc(userId).collection('notifications').doc(`group_${draftRef.id}_checkout_expired`), {title:'Checkout window closed', body:'Your reserved item was released. Other shoppers are unaffected.', read:false, createdAt:FieldValue.serverTimestamp()});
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
module.exports = {expireOffer, expireDraft, processExpiryBatch};
