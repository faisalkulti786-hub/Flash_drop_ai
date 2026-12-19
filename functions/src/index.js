'use strict';
const {initializeApp} = require('firebase-admin/app');
const {getFirestore, FieldValue, Timestamp} = require('firebase-admin/firestore');
const {getStorage} = require('firebase-admin/storage');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {onSchedule} = require('firebase-functions/v2/scheduler');
const {createHash} = require('node:crypto');
const policy = require('./group_policy');
const {expireOffer, expireDraft, processExpiryBatch} = require('./maintenance');
const {gatewayFromEnvironment, verifyCheckoutSignature} = require('./razorpay_gateway');
const {suggestWithGemini} = require('./gemini_copilot');
initializeApp();
const db = getFirestore();
const REGION = 'us-central1'; // Matches the existing nam5 database; configurable before production.
const CHECKOUT_WINDOW_MS = 24 * 60 * 60 * 1000;
function sandboxOnly() {
  if (process.env.FUNCTIONS_EMULATOR !== 'true' || process.env.GCLOUD_PROJECT !== 'demo-flashdrop') throw new HttpsError('failed-precondition', 'Delivery provider is not configured.');
}
function deliveryDetails(input) {
  const recipient = typeof input?.recipient === 'string' ? input.recipient.trim() : '';
  const phone = typeof input?.phone === 'string' ? input.phone.trim() : '';
  const address = typeof input?.address === 'string' ? input.address.trim() : '';
  const instructions = typeof input?.instructions === 'string' ? input.instructions.trim() : '';
  if (recipient.length < 2 || recipient.length > 100 || phone.replace(/\D/g, '').length < 10 || phone.length > 30 || address.length < 12 || address.length > 500) throw new HttpsError('invalid-argument', 'Enter valid delivery details.');
  if (instructions.length > 300) throw new HttpsError('invalid-argument', 'Delivery instructions are too long.');
  const location = {};
  if (input?.latitude != null || input?.longitude != null) {
    if (typeof input.latitude !== 'number' || typeof input.longitude !== 'number' || !Number.isFinite(input.latitude) || !Number.isFinite(input.longitude) || Math.abs(input.latitude) > 90 || Math.abs(input.longitude) > 180) throw new HttpsError('invalid-argument', 'Invalid delivery location.');
    location.latitude = input.latitude; location.longitude = input.longitude;
  }
  return {recipient, phone, address, instructions, ...location};
}
function uid(request) {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Please sign in.');
  return request.auth.uid;
}
function documentId(value) {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) throw new HttpsError('invalid-argument', 'Invalid identifier.');
  return value;
}
function notificationRef(userId, id) { return db.collection('users').doc(userId).collection('notifications').doc(id); }
function rateRef(kind, userId) { return db.collection('rate_limits').doc(`${kind}_${createHash('sha256').update(userId).digest('hex')}`); }
function notify(tx, userId, id, title, body) {
  tx.create(notificationRef(userId, id), {title, body, read: false, createdAt: FieldValue.serverTimestamp()});
}
exports.suggestSandboxProducts = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request), question = request.data?.question;
  if (typeof question !== 'string' || question.trim().length < 2 || question.length > 300) throw new HttpsError('invalid-argument', 'Enter a shopping question of 2 to 300 characters.');
  if (!process.env.GEMINI_API_KEY) throw new HttpsError('failed-precondition', 'Gemini is not configured yet.');
  const limitRef = rateRef('gemini', userId);
  await db.runTransaction(async (tx) => {
    const limit = await tx.get(limitRef);
    tx.set(limitRef, failPolicy(() => policy.rateLimit(limit.data(), Date.now(), 20)));
  });
  const products = await db.collection('products').where('status', '==', 'active').limit(100).get();
  const merchantIds = [...new Set(products.docs.map(doc => doc.get('merchantId')).filter(id => typeof id === 'string'))];
  const merchants = merchantIds.length ? await db.getAll(...merchantIds.map(id => db.collection('merchant_accounts').doc(id))) : [];
  const approved = new Set(merchants.filter(doc => doc.exists && doc.get('status') === 'approved').map(doc => doc.id));
  const catalogue = products.docs.map(doc => ({...doc.data(), id:doc.id, merchantApproved:approved.has(doc.get('merchantId'))}));
  try {
    return {products:await suggestWithGemini({question, catalogue, apiKey:process.env.GEMINI_API_KEY, model:process.env.GEMINI_MODEL || 'gemini-flash-lite-latest'})};
  } catch (_) { throw new HttpsError('unavailable', 'Gemini is unavailable. Please try again later.'); }
});
exports.markNotificationRead = onCall({region: REGION}, async (request) => {
  const userId = uid(request), notificationId = documentId(request.data?.notificationId), ref = notificationRef(userId, notificationId);
  await db.runTransaction(async (tx) => {
    const notification = await tx.get(ref);
    if (!notification.exists) throw new HttpsError('not-found', 'Notification unavailable.');
    if (notification.get('read') !== true) tx.update(ref, {read: true, readAt: FieldValue.serverTimestamp()});
  });
  return {read:true};
});
function failPolicy(callback) {
  try { return callback(); } catch (e) { throw new HttpsError('failed-precondition', e.message); }
}
function productInput(data) {
  const name = typeof data?.name === 'string' ? data.name.trim() : '';
  const unit = typeof data?.unit === 'string' ? data.unit.trim() : '';
  const category = typeof data?.category === 'string' ? data.category.trim() : '';
  const description = typeof data?.description === 'string' ? data.description.trim() : '';
  if (name.length < 2 || name.length > 100 || unit.length < 1 || unit.length > 50 || category.length < 2 || category.length > 60 || description.length > 1000) throw new HttpsError('invalid-argument', 'Check product name, category, unit and description.');
  if (!Number.isSafeInteger(data.pricePaise) || data.pricePaise < 1 || data.pricePaise > 10000000 || !Number.isInteger(data.availableStock) || data.availableStock < 0 || data.availableStock > 100000) throw new HttpsError('invalid-argument', 'Enter a valid price and available stock.');
  if (!['active', 'paused'].includes(data.status)) throw new HttpsError('invalid-argument', 'Invalid product status.');
  return {name, unit, category, description, pricePaise: data.pricePaise, availableStock: data.availableStock, status: data.status};
}
exports.requestAccountDeletion = onCall({region: REGION}, async (request) => {
  const userId = uid(request), ref = db.collection('deletion_requests').doc(userId);
  return db.runTransaction(async (tx) => {
    const existing = await tx.get(ref);
    if (existing.exists) return {status: existing.get('status')};
    tx.create(ref, {status:'pending',requestedAt:FieldValue.serverTimestamp()});
    return {status:'pending'};
  });
});
exports.submitSupportTicket = onCall({region: REGION}, async (request) => {
  const userId = uid(request), ticketId = documentId(request.data?.requestId);
  const subject = typeof request.data?.subject === 'string' ? request.data.subject.trim() : '';
  const message = typeof request.data?.message === 'string' ? request.data.message.trim() : '';
  const orderId = request.data?.orderId ? documentId(request.data.orderId) : null;
  if (subject.length < 3 || subject.length > 100 || message.length < 5 || message.length > 1000) throw new HttpsError('invalid-argument', 'Enter a subject and a message.');
  const ticketRef = db.collection('support_tickets').doc(ticketId), rateRef = db.collection('support_rate_limits').doc(userId);
  return db.runTransaction(async (tx) => {
    const reads = [tx.get(ticketRef), tx.get(rateRef)];
    if (orderId) reads.push(tx.get(db.collection('orders').doc(orderId)));
    const [existing, rate, order] = await Promise.all(reads);
    if (existing.exists) {
      if (existing.get('userId') !== userId || existing.get('subject') !== subject || existing.get('message') !== message || existing.get('orderId') !== orderId) throw new HttpsError('already-exists', 'This request identifier is already in use.');
      return {ticketId, status:existing.get('status')};
    }
    if (orderId && (!order.exists || order.get('customerId') !== userId)) throw new HttpsError('permission-denied', 'Order unavailable.');
    const now = Date.now(), windowStart = rate.exists ? rate.get('windowStart').toMillis() : 0;
    const used = now - windowStart < 3600000 ? rate.get('count') : 0;
    if (!Number.isInteger(used) || used >= 5) throw new HttpsError('resource-exhausted', 'Please wait before submitting another request.');
    tx.set(rateRef, {windowStart:Timestamp.fromMillis(used === 0 ? now : windowStart),count:used + 1});
    tx.create(ticketRef, {userId,subject,message,orderId,status:'open',createdAt:FieldValue.serverTimestamp()});
    return {ticketId,status:'open'};
  });
});
exports.closeSupportTicket = onCall({region: REGION}, async (request) => {
  const adminId = uid(request), ticketId = documentId(request.data?.ticketId);
  const ticketRef = db.collection('support_tickets').doc(ticketId);
  return db.runTransaction(async (tx) => {
    const [admin, ticket] = await Promise.all([tx.get(db.collection('admin_accounts').doc(adminId)), tx.get(ticketRef)]);
    if (!admin.exists || admin.get('status') !== 'active') throw new HttpsError('permission-denied', 'Administrator approval is required.');
    if (!ticket.exists) throw new HttpsError('not-found', 'Ticket unavailable.');
    if (ticket.get('status') === 'closed') return {status:'closed'};
    if (ticket.get('status') !== 'open') throw new HttpsError('failed-precondition', 'Ticket is not open.');
    tx.update(ticketRef, {status:'closed',closedBy:adminId,closedAt:FieldValue.serverTimestamp()});
    notify(tx, ticket.get('userId'), `support_${ticketId}_closed`, 'Support request closed', 'Your support request has been marked closed.');
    return {status:'closed'};
  });
});
exports.applyForMerchant = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const storeName = typeof request.data?.storeName === 'string' ? request.data.storeName.trim() : '';
  if (storeName.length < 2 || storeName.length > 100) throw new HttpsError('invalid-argument', 'Enter a valid store name.');
  const ref = db.collection('merchant_accounts').doc(userId);
  await db.runTransaction(async (tx) => {
    if ((await tx.get(ref)).exists) throw new HttpsError('already-exists', 'An application already exists for this account.');
    tx.create(ref, {storeName, status: 'pending', submittedAt: FieldValue.serverTimestamp()});
  });
  return {status: 'pending'};
});
exports.reviewMerchantApplication = onCall({region: REGION}, async (request) => {
  const adminId = uid(request), merchantId = documentId(request.data?.merchantId), decision = request.data?.decision;
  if (!['approved', 'rejected'].includes(decision)) throw new HttpsError('invalid-argument', 'Invalid decision.');
  if (adminId === merchantId) throw new HttpsError('permission-denied', 'You cannot review your own application.');
  const adminRef = db.collection('admin_accounts').doc(adminId), merchantRef = db.collection('merchant_accounts').doc(merchantId);
  await db.runTransaction(async (tx) => {
    const [admin, merchant] = await Promise.all([tx.get(adminRef), tx.get(merchantRef)]);
    if (!admin.exists || admin.get('status') !== 'active') throw new HttpsError('permission-denied', 'Administrator approval is required.');
    if (!merchant.exists || merchant.get('status') !== 'pending') throw new HttpsError('failed-precondition', 'Application is not pending.');
    tx.update(merchantRef, {status: decision, reviewedBy: adminId, reviewedAt: FieldValue.serverTimestamp()});
  });
  return {status: decision};
});
exports.saveMerchantProduct = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request);
  const fields = productInput(request.data);
  const productId = request.data?.productId ? documentId(request.data.productId) : null;
  const ref = productId ? db.collection('products').doc(productId) : db.collection('products').doc();
  await db.runTransaction(async (tx) => {
    const [merchant, existing] = await Promise.all([tx.get(db.collection('merchant_accounts').doc(merchantId)), tx.get(ref)]);
    if (!merchant.exists || merchant.get('status') !== 'approved') throw new HttpsError('permission-denied', 'Merchant approval is required.');
    if (productId && (!existing.exists || existing.get('merchantId') !== merchantId)) throw new HttpsError('permission-denied', 'This product does not belong to you.');
    if (existing.exists) {
      tx.update(ref, {...fields, updatedAt: FieldValue.serverTimestamp()});
    } else {
      tx.create(ref, {...fields, merchantId, reservedStock: 0, createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp()});
    }
  });
  return {productId: ref.id};
});
exports.setSandboxProductImage = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const merchantId = uid(request), productId = documentId(request.data?.productId), path = request.data?.imagePath;
  const prefix = `merchant_images/${merchantId}/`;
  if (typeof path !== 'string' || !path.startsWith(prefix) || !/^[A-Za-z0-9_-]+\.(jpg|png|webp)$/.test(path.slice(prefix.length))) throw new HttpsError('invalid-argument', 'Invalid image path.');
  let metadata;
  try { [metadata] = await getStorage().bucket('demo-flashdrop.appspot.com').file(path).getMetadata(); }
  catch (_) { throw new HttpsError('failed-precondition', 'Image upload was not found.'); }
  if (!/^image\/(jpeg|png|webp)$/.test(metadata.contentType || '') || Number(metadata.size) < 1 || Number(metadata.size) > 5 * 1024 * 1024) throw new HttpsError('invalid-argument', 'Image must be a JPEG, PNG or WebP under 5 MB.');
  const productRef = db.collection('products').doc(productId);
  await db.runTransaction(async (tx) => {
    const [merchant, product] = await Promise.all([tx.get(db.collection('merchant_accounts').doc(merchantId)), tx.get(productRef)]);
    if (!merchant.exists || merchant.get('status') !== 'approved' || !product.exists || product.get('merchantId') !== merchantId) throw new HttpsError('permission-denied', 'Product unavailable.');
    tx.update(productRef, {imagePath:path, updatedAt:FieldValue.serverTimestamp()});
  });
  return {updated:true};
});

// Merchants are approved by trusted admin tooling; a client-selected role grants nothing.
exports.createGroupOffer = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request);
  const productId = documentId(request.data?.productId);
  const groupPricePaise = request.data?.groupPricePaise;
  const target = request.data?.target;
  const deadlineMillis = request.data?.deadlineMillis;
  const terms = request.data?.terms;
  if (typeof terms !== 'string' || terms.trim().length < 5 || terms.length > 500) throw new HttpsError('invalid-argument', 'Enter offer terms.');
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.requestId));
  const merchantRef = db.collection('merchant_accounts').doc(merchantId);
  const productRef = db.collection('products').doc(productId);
  const limitRef = rateRef('offer', merchantId);
  await db.runTransaction(async (tx) => {
    const [merchant, product, existing, limit] = await Promise.all([tx.get(merchantRef), tx.get(productRef), tx.get(offerRef), tx.get(limitRef)]);
    if (!merchant.exists || merchant.get('status') !== 'approved') throw new HttpsError('permission-denied', 'Merchant approval is required.');
    if (existing.exists) {
      const previous = existing.data();
      if (previous.merchantId !== merchantId || previous.productId !== productId || previous.groupPricePaise !== groupPricePaise || previous.target !== target || previous.deadline.toMillis() !== deadlineMillis || previous.terms !== terms.trim()) throw new HttpsError('already-exists', 'This request identifier is already in use.');
      return;
    }
    if (!product.exists || product.get('merchantId') !== merchantId || product.get('status') !== 'active') throw new HttpsError('permission-denied', 'An active product owned by this merchant is required.');
    const p = product.data();
    failPolicy(() => policy.validateOffer({regularPricePaise: p.pricePaise, groupPricePaise, target, stock: p.availableStock, deadlineMillis}, Date.now()));
    const limitState = failPolicy(() => policy.rateLimit(limit.data(), Date.now(), 10));
    tx.update(productRef, {availableStock: p.availableStock - target, reservedStock: FieldValue.increment(target)});
    tx.create(offerRef, {merchantId, productId, productName: p.name, productUnit: p.unit, regularPricePaise: p.pricePaise, groupPricePaise, target, count: 0, deadline: Timestamp.fromMillis(deadlineMillis), terms: terms.trim(), status: 'open', createdAt: FieldValue.serverTimestamp()});
    tx.set(limitRef, limitState);
  });
  return {offerId: offerRef.id};
});

exports.joinGroupOffer = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.offerId));
  const memberRef = offerRef.collection('members').doc(userId);
  const limitRef = rateRef('join', userId);
  return db.runTransaction(async (tx) => {
    const [offer, member, limit] = await Promise.all([tx.get(offerRef), tx.get(memberRef), tx.get(limitRef)]);
    if (!offer.exists) throw new HttpsError('not-found', 'Offer not found.');
    const g = offer.data();
    if (g.merchantId === userId) throw new HttpsError('permission-denied', 'A merchant cannot join their own offer.');
    const next = failPolicy(() => policy.joinTransition({status: g.status, count: g.count, target: g.target, deadlineMillis: g.deadline.toMillis()}, Date.now(), member.exists));
    const limitState = failPolicy(() => policy.rateLimit(limit.data(), Date.now(), 30));
    let members;
    if (next.status === 'succeeded') {
      members = await tx.get(offerRef.collection('members'));
      if (members.size !== g.count) throw new HttpsError('failed-precondition', 'Offer membership needs review.');
    }
    tx.create(memberRef, {userId, joinedAt: FieldValue.serverTimestamp()});
    tx.set(limitRef, limitState);
    tx.update(offerRef, {...next, ...(next.status === 'succeeded' ? {succeededAt: FieldValue.serverTimestamp()} : {})});
    if (members) {
      const checkoutDeadline = Timestamp.fromMillis(Date.now() + CHECKOUT_WINDOW_MS);
      const participants = [...members.docs.map((doc) => doc.id), userId];
      for (const participant of participants) {
        const draft = db.collection('users').doc(participant).collection('group_checkout_drafts').doc(offerRef.id);
        tx.create(draft, {offerId: offerRef.id, productId: g.productId, merchantId: g.merchantId, productName: g.productName, productUnit: g.productUnit, unitPricePaise: g.groupPricePaise, quantity: 1, status: 'awaiting_checkout', checkoutDeadline, createdAt: FieldValue.serverTimestamp()});
        notify(tx, participant, `group_${offerRef.id}_succeeded`, 'Your group succeeded', 'Your reserved item is ready for checkout for 24 hours.');
      }
    }
    return next;
  });
});

exports.leaveGroupOffer = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.offerId));
  const memberRef = offerRef.collection('members').doc(userId);
  await db.runTransaction(async (tx) => {
    const [offer, member] = await Promise.all([tx.get(offerRef), tx.get(memberRef)]);
    if (!offer.exists) throw new HttpsError('not-found', 'Offer not found.');
    const g = offer.data();
    if (Date.now() >= g.deadline.toMillis()) throw new HttpsError('failed-precondition', 'Offer has expired.');
    const next = failPolicy(() => policy.leaveTransition(g, member.exists));
    tx.delete(memberRef); tx.update(offerRef, next);
  });
  return {left: true};
});

// This adapter is deliberately limited to the disposable local emulator.
// A real delivery partner must supply and sign quotes before pilot deployment.
exports.requestSandboxDeliveryQuote = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request), offerId = documentId(request.data?.offerId);
  const contact = deliveryDetails(request.data);
  const draft = await db.collection('users').doc(userId).collection('group_checkout_drafts').doc(offerId).get();
  if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('checkoutDeadline').toMillis() <= Date.now()) throw new HttpsError('failed-precondition', 'Your group checkout is unavailable.');
  const ref = db.collection('delivery_quotes').doc();
  const feePaise = 3500;
  await ref.create({userId, offerId, ...contact, providerId: 'sandbox-only', feePaise, status: 'available', expiresAt: Timestamp.fromMillis(Date.now() + 10 * 60 * 1000), createdAt: FieldValue.serverTimestamp()});
  return {quoteId: ref.id, feePaise, totalPaise: draft.get('unitPricePaise') + feePaise, isSandbox: true};
});

exports.requestSandboxCartQuote = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request), contact = deliveryDetails(request.data), rawItems = request.data?.items;
  if (!Array.isArray(rawItems) || rawItems.length < 1 || rawItems.length > 20) throw new HttpsError('invalid-argument', 'Choose 1 to 20 products.');
  const items = rawItems.map((item) => {
    const productId = documentId(item?.productId), quantity = item?.quantity;
    if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10) throw new HttpsError('invalid-argument', 'Choose 1 to 10 of each item.');
    return {productId, quantity};
  });
  if (new Set(items.map((item) => item.productId)).size !== items.length) throw new HttpsError('invalid-argument', 'Duplicate product.');
  const quoteRef = db.collection('delivery_quotes').doc();
  const productRefs = items.map((item) => db.collection('products').doc(item.productId));
  let totalPaise;
  await db.runTransaction(async (tx) => {
    const products = await tx.getAll(...productRefs);
    if (products.some((p) => !p.exists || p.get('status') !== 'active')) throw new HttpsError('failed-precondition', 'A product is no longer available.');
    const merchantId = products[0].get('merchantId');
    if (products.some((p) => p.get('merchantId') !== merchantId)) throw new HttpsError('failed-precondition', 'Please order from one merchant at a time.');
    const merchant = await tx.get(db.collection('merchant_accounts').doc(merchantId));
    if (!merchant.exists || merchant.get('status') !== 'approved') throw new HttpsError('failed-precondition', 'Merchant is unavailable.');
    const quotedItems = products.map((p, i) => {
      if (!Number.isSafeInteger(p.get('pricePaise')) || p.get('pricePaise') <= 0 || !Number.isInteger(p.get('availableStock')) || p.get('availableStock') < items[i].quantity) throw new HttpsError('failed-precondition', 'A product is out of stock.');
      return {...items[i], name: p.get('name'), unit: p.get('unit'), pricePaise: p.get('pricePaise')};
    });
    const subtotalPaise = quotedItems.reduce((subtotal, item) => subtotal + item.pricePaise * item.quantity, 0);
    const feePaise = 3500;
    totalPaise = subtotalPaise + feePaise;
    if (!Number.isSafeInteger(totalPaise) || totalPaise > 10000000) throw new HttpsError('failed-precondition', 'Basket total is too high.');
    tx.create(quoteRef, {...contact, userId, merchantId, items: quotedItems, subtotalPaise, feePaise, totalPaise, kind: 'sandbox_cart', providerId: 'sandbox-only', status: 'available', expiresAt: Timestamp.fromMillis(Date.now() + 10 * 60 * 1000), createdAt: FieldValue.serverTimestamp()});
  });
  return {quoteId:quoteRef.id, feePaise:3500, totalPaise, isSandbox:true};
});

exports.placeSandboxCartCodOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const paymentMethod = request.data?.paymentMethod ?? 'cash_on_delivery';
  if (!['cash_on_delivery', 'demo_online', 'razorpay_test'].includes(paymentMethod)) throw new HttpsError('invalid-argument', 'Invalid demo payment method.');
  const userId = uid(request), quoteId = documentId(request.data?.quoteId);
  const quoteRef = db.collection('delivery_quotes').doc(quoteId), orderRef = db.collection('orders').doc(`cart_${quoteId}`);
  return db.runTransaction(async (tx) => {
    const [quote, existing] = await Promise.all([tx.get(quoteRef), tx.get(orderRef)]);
    if (existing.exists) {
      if (existing.get('customerId') !== userId) throw new HttpsError('permission-denied', 'Order unavailable.');
      return {orderId:orderRef.id, status:existing.get('status')};
    }
    if (!quote.exists || quote.get('kind') !== 'sandbox_cart' || quote.get('userId') !== userId || quote.get('status') !== 'available' || quote.get('expiresAt').toMillis() <= Date.now()) throw new HttpsError('failed-precondition', 'A current delivery quote is required.');
    if (paymentMethod === 'razorpay_test' && quote.get('razorpayVerified') !== true) throw new HttpsError('failed-precondition', 'A verified Razorpay test payment is required.');
    const q = quote.data(), productRefs = q.items.map((item) => db.collection('products').doc(item.productId));
    const [merchant, ...products] = await tx.getAll(db.collection('merchant_accounts').doc(q.merchantId), ...productRefs);
    if (!merchant.exists || merchant.get('status') !== 'approved') throw new HttpsError('failed-precondition', 'Merchant is unavailable.');
    for (let i = 0; i < products.length; i++) {
      const p = products[i], item = q.items[i];
      if (!p.exists || p.get('status') !== 'active' || p.get('merchantId') !== q.merchantId || p.get('pricePaise') !== item.pricePaise || p.get('availableStock') < item.quantity) throw new HttpsError('failed-precondition', 'Price or availability changed. Please request a new quote.');
    }
    for (let i = 0; i < products.length; i++) tx.update(productRefs[i], {availableStock:FieldValue.increment(-q.items[i].quantity)});
    tx.create(orderRef, {customerId:userId,merchantId:q.merchantId,items:q.items,productName:q.items.length === 1 ? q.items[0].name : `${q.items.length} items`,totalPaise:q.totalPaise,subtotalPaise:q.subtotalPaise,deliveryFeePaise:q.feePaise,taxesIncluded:true,paymentMethod,paymentStatus:paymentMethod === 'razorpay_test' ? 'test_captured' : paymentMethod === 'demo_online' ? 'simulated_paid' : 'uncollected',...(paymentMethod === 'razorpay_test' ? {razorpayPaymentId:q.razorpayPaymentId,razorpayOrderId:q.razorpayOrderId} : {}),status:'pending_merchant',deliveryProviderId:q.providerId,recipient:q.recipient,phone:q.phone,address:q.address,instructions:q.instructions,...(q.latitude != null ? {latitude:q.latitude,longitude:q.longitude} : {}),createdAt:FieldValue.serverTimestamp()});
    notify(tx, userId, `order_${orderRef.id}_placed`, 'Test order placed', 'The merchant has received your sandbox order.');
    tx.update(quoteRef, {status:'used',orderId:orderRef.id});
    return {orderId:orderRef.id,status:'pending_merchant'};
  });
});

// Test-mode only. A quote is locked before the external request to prevent
// concurrent order creation; ambiguous failures require manual reconciliation.
exports.createRazorpayTestOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request), quoteId = documentId(request.data?.quoteId);
  let gateway;
  try { gateway = gatewayFromEnvironment(); } catch (_) { throw new HttpsError('failed-precondition', 'Razorpay test credentials are not configured on the server.'); }
  const ref = db.collection('delivery_quotes').doc(quoteId);
  const result = await db.runTransaction(async (tx) => {
    const quote = await tx.get(ref);
    if (!quote.exists || quote.get('userId') !== userId || quote.get('kind') !== 'sandbox_cart' || quote.get('status') !== 'available' || quote.get('expiresAt').toMillis() <= Date.now()) throw new HttpsError('failed-precondition', 'A current demo cart quote is required.');
    if (quote.get('razorpayOrderId')) return {orderId:quote.get('razorpayOrderId'), amountPaise:quote.get('totalPaise')};
    if (quote.get('razorpayCreating')) throw new HttpsError('failed-precondition', 'Payment setup is pending review; use a new quote.');
    tx.update(ref, {razorpayCreating:true});
    return {amountPaise:quote.get('totalPaise')};
  });
  if (result.orderId) return {...result, keyId:gateway.keyId};
  try {
    const order = await gateway.createOrder({amountPaise:result.amountPaise, receipt:`fd_${quoteId}`});
    await ref.update({razorpayOrderId:order.id, razorpayCreating:false});
    return {orderId:order.id, amountPaise:order.amountPaise, keyId:gateway.keyId};
  } catch (_) {
    throw new HttpsError('unavailable', 'Could not start Razorpay test checkout. Please request a new quote.');
  }
});

exports.verifyRazorpayTestPayment = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request), quoteId = documentId(request.data?.quoteId);
  const paymentId = request.data?.paymentId, signature = request.data?.signature;
  const ref = db.collection('delivery_quotes').doc(quoteId), quote = await ref.get();
  if (!quote.exists || quote.get('userId') !== userId || quote.get('kind') !== 'sandbox_cart' || !quote.get('razorpayOrderId')) throw new HttpsError('permission-denied', 'Payment unavailable.');
  let gateway;
  try { gateway = gatewayFromEnvironment(); } catch (_) { throw new HttpsError('failed-precondition', 'Razorpay test credentials are not configured.'); }
  if (!verifyCheckoutSignature({storedOrderId:quote.get('razorpayOrderId'), paymentId, signature, keySecret:gateway.keySecret})) throw new HttpsError('permission-denied', 'Payment verification failed.');
  try { await gateway.verifyCapturedPayment({storedOrderId:quote.get('razorpayOrderId'), paymentId, expectedAmountPaise:quote.get('totalPaise')}); }
  catch (_) { throw new HttpsError('failed-precondition', 'Payment is not captured yet. Check the Razorpay test dashboard.'); }
  await db.runTransaction(async (tx) => {
    const current = await tx.get(ref);
    if (current.get('razorpayPaymentId') && current.get('razorpayPaymentId') !== paymentId) throw new HttpsError('already-exists', 'A different payment was already recorded.');
    tx.update(ref, {razorpayPaymentId:paymentId, razorpayVerified:true});
  });
  return {verified:true};
});

async function restoreOrderStock(tx, order) {
  const items = Array.isArray(order.get('items')) ? order.get('items') : [{productId:order.get('productId'),quantity:order.get('quantity')}];
  if (items.length < 1 || items.length > 20 || items.some((item) => !item.productId || !Number.isInteger(item.quantity) || item.quantity < 1)) throw new HttpsError('failed-precondition', 'Stock requires review.');
  const refs = items.map((item) => db.collection('products').doc(item.productId));
  const products = await tx.getAll(...refs);
  if (products.some((product) => !product.exists)) throw new HttpsError('failed-precondition', 'Stock requires review.');
  return () => refs.forEach((ref, index) => tx.update(ref, {availableStock:FieldValue.increment(items[index].quantity)}));
}

// A quote must be written by a trusted delivery adapter and bind the recipient,
// address, user and offer. The app cannot supply a price or edit an order.
exports.placeGroupCodOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly(); // Real fulfilment must be explicitly enabled only after provider integration and review.
  const paymentMethod = request.data?.paymentMethod ?? 'cash_on_delivery';
  if (!['cash_on_delivery', 'demo_online'].includes(paymentMethod)) throw new HttpsError('invalid-argument', 'Invalid demo payment method.');
  const userId = uid(request);
  const offerId = documentId(request.data?.offerId);
  const quoteId = documentId(request.data?.quoteId);
  const draftRef = db.collection('users').doc(userId).collection('group_checkout_drafts').doc(offerId);
  const quoteRef = db.collection('delivery_quotes').doc(quoteId);
  const orderRef = db.collection('orders').doc(`group_${createHash('sha256').update(JSON.stringify([offerId, userId])).digest('hex').slice(0, 48)}`);
  return db.runTransaction(async (tx) => {
    const [draft, quote, existing] = await Promise.all([tx.get(draftRef), tx.get(quoteRef), tx.get(orderRef)]);
    if (existing.exists) return {orderId: orderRef.id, status: existing.get('status')};
    if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('checkoutDeadline').toMillis() <= Date.now()) throw new HttpsError('failed-precondition', 'Your group checkout has expired or is unavailable.');
    if (!quote.exists || quote.get('status') !== 'available' || quote.get('userId') !== userId || quote.get('offerId') !== offerId || quote.get('expiresAt').toMillis() <= Date.now()) throw new HttpsError('failed-precondition', 'A current delivery quote is required.');
    const q = quote.data(), d = draft.data();
    if (!Number.isSafeInteger(q.feePaise) || q.feePaise < 0 || q.feePaise > 10000000 || typeof q.recipient !== 'string' || typeof q.phone !== 'string' || typeof q.address !== 'string' || typeof q.providerId !== 'string') throw new HttpsError('failed-precondition', 'Delivery quote is invalid.');
    const productRef = db.collection('products').doc(d.productId);
    const merchantRef = db.collection('merchant_accounts').doc(d.merchantId);
    const [product, merchant] = await Promise.all([tx.get(productRef), tx.get(merchantRef)]);
    if (!product.exists || product.get('reservedStock') < 1 || !merchant.exists || merchant.get('status') !== 'approved') throw new HttpsError('failed-precondition', 'This order is unavailable.');
    const total = d.unitPricePaise + q.feePaise;
    if (!Number.isSafeInteger(total) || total <= 0) throw new HttpsError('failed-precondition', 'Invalid order total.');
    tx.create(orderRef, {customerId: userId, merchantId: d.merchantId, offerId, productId: d.productId, productName: d.productName, productUnit: d.productUnit, quantity: 1, unitPricePaise: d.unitPricePaise, deliveryFeePaise: q.feePaise, totalPaise: total, taxesIncluded: true, paymentMethod, paymentStatus: paymentMethod === 'demo_online' ? 'simulated_paid' : 'uncollected', status: 'pending_merchant', deliveryProviderId: q.providerId, recipient: q.recipient, phone: q.phone, address: q.address, instructions:q.instructions, ...(q.latitude != null ? {latitude:q.latitude,longitude:q.longitude} : {}), createdAt: FieldValue.serverTimestamp()});
    notify(tx, userId, `order_${orderRef.id}_placed`, 'Test order placed', 'The merchant has received your sandbox order.');
    tx.update(draftRef, {status: 'ordered', orderId: orderRef.id, orderedAt: FieldValue.serverTimestamp()});
    tx.update(quoteRef, {status: 'used', orderId: orderRef.id});
    tx.update(productRef, {reservedStock: FieldValue.increment(-1)});
    return {orderId: orderRef.id, status: 'pending_merchant'};
  });
});

exports.merchantOrderAction = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request), orderRef = db.collection('orders').doc(documentId(request.data?.orderId));
  const action = request.data?.action;
  if (!['accept', 'reject', 'pack'].includes(action)) throw new HttpsError('invalid-argument', 'Invalid action.');
  return db.runTransaction(async (tx) => {
    const [order, merchant] = await Promise.all([tx.get(orderRef), tx.get(db.collection('merchant_accounts').doc(merchantId))]);
    if (!merchant.exists || merchant.get('status') !== 'approved' || !order.exists || order.get('merchantId') !== merchantId) throw new HttpsError('permission-denied', 'Order unavailable.');
    const current = order.get('status');
    if (action === 'reject' && order.get('paymentMethod') === 'razorpay_test') throw new HttpsError('failed-precondition', 'Test payment refund handling is not connected; reconcile this order in the Razorpay test dashboard.');
    if ((action === 'accept' || action === 'reject') && current !== 'pending_merchant') throw new HttpsError('failed-precondition', 'Order is no longer awaiting acceptance.');
    if (action === 'pack' && current !== 'accepted') throw new HttpsError('failed-precondition', 'Accept this order before packing.');
    const restore = action === 'reject' ? await restoreOrderStock(tx, order) : null;
    if (restore) restore();
    const next = {accept: 'accepted', reject: 'rejected', pack: 'ready_for_pickup'}[action];
    tx.update(orderRef, {status: next, ...(action === 'reject' && order.get('paymentMethod') === 'demo_online' ? {paymentStatus:'simulated_refund'} : {}), updatedAt: FieldValue.serverTimestamp()});
    notify(tx, order.get('customerId'), `order_${orderRef.id}_${next}`, 'Test order update', {accepted:'Merchant accepted your order.', rejected:'Merchant could not accept your order.', ready_for_pickup:'Your order is packed; delivery is not connected.'}[next]);
    return {status: next};
  });
});

exports.cancelPendingCodOrder = onCall({region: REGION}, async (request) => {
  const userId = uid(request), orderRef = db.collection('orders').doc(documentId(request.data?.orderId));
  return db.runTransaction(async (tx) => {
    const order = await tx.get(orderRef);
    if (!order.exists || order.get('customerId') !== userId) throw new HttpsError('permission-denied', 'Order unavailable.');
    if (order.get('status') === 'cancelled') return {status: 'cancelled'};
    if (order.get('status') !== 'pending_merchant' || !['cash_on_delivery', 'demo_online'].includes(order.get('paymentMethod')) || !['uncollected', 'simulated_paid'].includes(order.get('paymentStatus'))) throw new HttpsError('failed-precondition', 'This order can no longer be cancelled here.');
    const restore = await restoreOrderStock(tx, order);
    restore();
    tx.update(orderRef, {status: 'cancelled', ...(order.get('paymentMethod') === 'demo_online' ? {paymentStatus:'simulated_refund'} : {}), updatedAt: FieldValue.serverTimestamp()});
    notify(tx, userId, `order_${orderRef.id}_cancelled`, 'Test order cancelled', 'Your sandbox order was cancelled.');
    return {status: 'cancelled'};
  });
});

// Idempotent expiry jobs: no payments or orders are created for an unsuccessful group.
exports.expirePendingGroups = onSchedule({region: REGION, schedule: 'every 1 minutes'}, async () => {
  const now = Timestamp.now();
  const offers = await db.collection('group_offers').where('status', '==', 'open').where('deadline', '<=', now).limit(100).get();
  const failures = await processExpiryBatch(offers.docs, (ref) => expireOffer(db, ref));
  const drafts = await db.collectionGroup('group_checkout_drafts').where('status', '==', 'awaiting_checkout').where('checkoutDeadline', '<=', now).limit(100).get();
  failures.push(...await processExpiryBatch(drafts.docs, (ref) => expireDraft(db, ref)));
  for (const failure of failures) console.error('Expiry processing failed', {path: failure.path, message: failure.error.message});
  if (failures.length) throw new Error(`${failures.length} expiry records require retry or review.`);
});
