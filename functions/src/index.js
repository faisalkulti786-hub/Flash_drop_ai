'use strict';

const {createHash} = require('node:crypto');
const {initializeApp, getApp} = require('firebase-admin/app');
const {getFirestore, FieldValue, Timestamp} = require('firebase-admin/firestore');
const {getStorage} = require('firebase-admin/storage');
const {onCall, onRequest, HttpsError} = require('firebase-functions/v2/https');
const {onSchedule} = require('firebase-functions/v2/scheduler');
const policy = require('./group_policy');
const {
  expireOffer,
  expireDraft,
  processExpiryBatch,
  markExpiryFailure,
  cleanupExpiredQuotes,
} = require('./maintenance');
const {
  gatewayFromEnvironment,
  verifyCheckoutSignature,
  verifyWebhookSignature,
} = require('./razorpay_gateway');
const {suggestWithGemini} = require('./gemini_copilot');
const {
  calculateBillBreakdown,
  validateCoupon,
} = require('./pricing');
const {
  documentId,
  uid,
  safeInt,
  optionalText,
  deliveryDetails,
  rateRef,
  checkAndConsumeRateLimit,
  notify,
  requireSupportOrAdmin,
  writeAuditLog,
  failPolicy,
} = require('./rbac');
const {createFulfillmentHandlers} = require('./fulfillment');
const {createAdminOpsHandlers} = require('./admin_ops');

initializeApp();
const db = getFirestore();
const REGION = 'us-central1'; // Matches the existing nam5 database; configurable before production.
const CHECKOUT_WINDOW_MS = 24 * 60 * 60 * 1000;
const QUOTE_WINDOW_MS = 10 * 60 * 1000;
const COUPON_CODE_RE = /^[A-Z0-9_-]{3,24}$/;
const SUBSTITUTION_PREFS = ['call_me', 'replace_similar', 'refund_item'];
const EVENT_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

function sandboxOnly() {
  if (process.env.FUNCTIONS_EMULATOR !== 'true' || process.env.GCLOUD_PROJECT !== 'demo-flashdrop') {
    throw new HttpsError('failed-precondition', 'Delivery provider is not configured.');
  }
}

function resolveStorageBucket() {
  if (process.env.STORAGE_BUCKET) return process.env.STORAGE_BUCKET;
  try {
    const configured = getApp().options.storageBucket;
    if (typeof configured === 'string' && configured.length > 0) return configured;
  } catch (_) {
    // Fall back to default local demo bucket.
  }
  return 'demo-flashdrop.appspot.com';
}

function validLatLng(lat, lng) {
  return (
    typeof lat === 'number' &&
    typeof lng === 'number' &&
    Number.isFinite(lat) &&
    Number.isFinite(lng) &&
    Math.abs(lat) <= 90 &&
    Math.abs(lng) <= 180
  );
}

function parseTipPaise(raw) {
  if (raw === undefined || raw === null) return 0;
  return safeInt(raw, 0, 50000, 'tip amount');
}

function parseSubstitutionPref(raw) {
  if (raw === undefined || raw === null || raw === '') return 'call_me';
  if (!SUBSTITUTION_PREFS.includes(raw)) {
    throw new HttpsError('invalid-argument', 'Invalid substitution preference.');
  }
  return raw;
}

function parseCouponCode(raw) {
  if (raw === undefined || raw === null || raw === '') return '';
  if (typeof raw !== 'string') {
    throw new HttpsError('invalid-argument', 'Invalid coupon code.');
  }
  return raw.trim().toUpperCase();
}

function notifyUser(tx, userId, id, title, body, meta = {}) {
  notify(tx, db, userId, id, title, body, meta);
}

function productInput(data, {isUpdate = false} = {}) {
  const name = typeof data?.name === 'string' ? data.name.trim() : '';
  const unit = typeof data?.unit === 'string' ? data.unit.trim() : '';
  const category = typeof data?.category === 'string' ? data.category.trim() : '';
  const description = typeof data?.description === 'string' ? data.description.trim() : '';
  if (name.length < 2 || name.length > 100 || unit.length < 1 || unit.length > 50 || category.length < 2 || category.length > 60 || description.length > 1000) {
    throw new HttpsError('invalid-argument', 'Check product name, category, unit and description.');
  }
  if (!Number.isSafeInteger(data?.pricePaise) || data.pricePaise < 1 || data.pricePaise > 10000000 || !Number.isInteger(data?.availableStock) || data.availableStock < 0 || data.availableStock > 100000) {
    throw new HttpsError('invalid-argument', 'Enter a valid price and available stock.');
  }
  if (!['active', 'paused'].includes(data?.status)) {
    throw new HttpsError('invalid-argument', 'Invalid product status.');
  }

  const extras = {};
  if (data.mrpPaise !== undefined) {
    if (data.mrpPaise === null) {
      extras.mrpPaise = data.pricePaise;
    } else {
      extras.mrpPaise = safeInt(data.mrpPaise, data.pricePaise, 10000000, 'MRP');
    }
  } else if (!isUpdate) {
    extras.mrpPaise = data.pricePaise;
  }
  if (data.brand !== undefined) extras.brand = optionalText(data.brand, 60, 'brand');
  if (data.aisle !== undefined) extras.aisle = optionalText(data.aisle, 40, 'aisle');
  if (data.bin !== undefined) extras.bin = optionalText(data.bin, 40, 'bin');
  if (data.lowStockThreshold !== undefined) {
    extras.lowStockThreshold = data.lowStockThreshold === null
      ? 5
      : safeInt(data.lowStockThreshold, 0, 1000, 'low stock threshold');
  } else if (!isUpdate) {
    extras.lowStockThreshold = 5;
  }
  if (data.isVeg !== undefined) {
    if (typeof data.isVeg !== 'boolean') {
      throw new HttpsError('invalid-argument', 'Invalid dietary flag.');
    }
    extras.isVeg = data.isVeg;
  }

  return {
    name,
    unit,
    category,
    description,
    pricePaise: data.pricePaise,
    availableStock: data.availableStock,
    status: data.status,
    ...extras,
  };
}

async function restoreOrderStock(tx, order) {
  const items = Array.isArray(order.get('items'))
    ? order.get('items')
    : [{productId: order.get('productId'), quantity: order.get('quantity')}];
  if (items.length < 1 || items.length > 20 || items.some((item) => !item?.productId || !Number.isInteger(item?.quantity) || item.quantity < 1)) {
    throw new HttpsError('failed-precondition', 'Stock requires review.');
  }
  const refs = items.map((item) => db.collection('products').doc(item.productId));
  const products = await tx.getAll(...refs);
  if (products.some((product) => !product.exists)) {
    throw new HttpsError('failed-precondition', 'Stock requires review.');
  }
  return () => refs.forEach((ref, index) => tx.update(ref, {availableStock: FieldValue.increment(items[index].quantity)}));
}

async function syncMerchantProductsApproval(merchantId, approved) {
  const snapshot = await db.collection('products').where('merchantId', '==', merchantId).get();
  if (snapshot.empty) return 0;
  const CHUNK_SIZE = 400;
  for (let i = 0; i < snapshot.docs.length; i += CHUNK_SIZE) {
    const batch = db.batch();
    for (const doc of snapshot.docs.slice(i, i + CHUNK_SIZE)) {
      batch.update(doc.ref, {
        merchantApproved: approved,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }
  return snapshot.size;
}

const fulfillment = createFulfillmentHandlers({
  db,
  REGION,
  onCall,
  HttpsError,
  FieldValue,
  Timestamp,
  sandboxOnly,
});

const adminOps = createAdminOpsHandlers({
  db,
  REGION,
  onCall,
  HttpsError,
  FieldValue,
  Timestamp,
  sandboxOnly,
  ensureOrderHandoff: fulfillment.ensureOrderHandoff,
});

exports.suggestSandboxProducts = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request);
  const question = request.data?.question;
  if (typeof question !== 'string' || question.trim().length < 2 || question.length > 300) {
    throw new HttpsError('invalid-argument', 'Enter a shopping question of 2 to 300 characters.');
  }
  if (!process.env.GEMINI_API_KEY) {
    throw new HttpsError('failed-precondition', 'Gemini is not configured yet.');
  }
  await db.runTransaction(async (tx) => {
    await checkAndConsumeRateLimit(tx, db, 'gemini', userId, 20, 3600000, Date.now());
  });
  const products = await db.collection('products').where('status', '==', 'active').limit(100).get();
  const merchantIds = [...new Set(products.docs.map((doc) => doc.get('merchantId')).filter((id) => typeof id === 'string' && id.length > 0))];
  const merchants = merchantIds.length ? await db.getAll(...merchantIds.map((id) => db.collection('merchant_accounts').doc(id))) : [];
  const approved = new Set(merchants.filter((doc) => doc.exists && doc.get('status') === 'approved').map((doc) => doc.id));
  const catalogue = products.docs
    .filter((doc) => Number.isInteger(doc.get('availableStock')) && doc.get('availableStock') > 0 && approved.has(doc.get('merchantId')))
    .map((doc) => ({...doc.data(), id: doc.id, merchantApproved: true}));
  try {
    return {
      products: await suggestWithGemini({
        question,
        catalogue,
        apiKey: process.env.GEMINI_API_KEY,
        model: process.env.GEMINI_MODEL || 'gemini-flash-lite-latest',
        enrich: true,
      }),
    };
  } catch (err) {
    console.error('Gemini suggestion failed', {message: err?.message || 'unknown_error'});
    throw new HttpsError('unavailable', 'Gemini is unavailable. Please try again later.');
  }
});

exports.markNotificationRead = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const notificationId = documentId(request.data?.notificationId);
  const ref = db.collection('users').doc(userId).collection('notifications').doc(notificationId);
  await db.runTransaction(async (tx) => {
    const notification = await tx.get(ref);
    if (!notification.exists) throw new HttpsError('not-found', 'Notification unavailable.');
    if (notification.get('read') !== true) {
      tx.update(ref, {read: true, readAt: FieldValue.serverTimestamp()});
    }
  });
  return {read: true};
});

exports.markAllNotificationsRead = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const unreadSnap = await db
    .collection('users')
    .doc(userId)
    .collection('notifications')
    .where('read', '==', false)
    .limit(100)
    .get();
  if (unreadSnap.empty) return {updated: 0};
  const batch = db.batch();
  for (const doc of unreadSnap.docs) {
    batch.update(doc.ref, {read: true, readAt: FieldValue.serverTimestamp()});
  }
  await batch.commit();
  return {updated: unreadSnap.size};
});

exports.requestAccountDeletion = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const ref = db.collection('deletion_requests').doc(userId);
  return db.runTransaction(async (tx) => {
    const existing = await tx.get(ref);
    if (existing.exists) return {status: existing.get('status')};
    tx.create(ref, {status: 'pending', requestedAt: FieldValue.serverTimestamp()});
    return {status: 'pending'};
  });
});

exports.submitSupportTicket = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const ticketId = documentId(request.data?.requestId);
  const subject = typeof request.data?.subject === 'string' ? request.data.subject.trim() : '';
  const message = typeof request.data?.message === 'string' ? request.data.message.trim() : '';
  const orderId = request.data?.orderId ? documentId(request.data.orderId) : null;
  if (subject.length < 3 || subject.length > 100 || message.length < 5 || message.length > 1000) {
    throw new HttpsError('invalid-argument', 'Enter a subject and a message.');
  }
  const ticketRef = db.collection('support_tickets').doc(ticketId);
  const limitRef = rateRef(db, 'support', userId);
  const orderRef = orderId ? db.collection('orders').doc(orderId) : null;
  return db.runTransaction(async (tx) => {
    const refs = orderRef ? [ticketRef, limitRef, orderRef] : [ticketRef, limitRef];
    const [existing, limitSnap, order] = await tx.getAll(...refs);
    if (existing.exists) {
      if (
        existing.get('userId') !== userId ||
        existing.get('subject') !== subject ||
        existing.get('message') !== message ||
        existing.get('orderId') !== orderId
      ) {
        throw new HttpsError('already-exists', 'This request identifier is already in use.');
      }
      return {ticketId, status: existing.get('status')};
    }
    if (orderId && (!order.exists || order.get('customerId') !== userId)) {
      throw new HttpsError('permission-denied', 'Order unavailable.');
    }
    let nextLimit;
    try {
      nextLimit = policy.rateLimit(limitSnap.exists ? limitSnap.data() : null, Date.now(), 5, 3600000);
    } catch (err) {
      throw new HttpsError('resource-exhausted', err?.message || 'Too many requests.');
    }
    tx.set(limitRef, nextLimit);
    tx.create(ticketRef, {
      userId,
      subject,
      message,
      orderId,
      status: 'open',
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    return {ticketId, status: 'open'};
  });
});

exports.closeSupportTicket = onCall({region: REGION}, async (request) => {
  const actorId = uid(request);
  const ticketId = documentId(request.data?.ticketId);
  const resolutionNote = optionalText(request.data?.resolutionNote, 300, 'resolution note');
  const ticketRef = db.collection('support_tickets').doc(ticketId);
  return db.runTransaction(async (tx) => {
    const [actorRole, ticket] = await Promise.all([
      requireSupportOrAdmin(tx, db, actorId),
      tx.get(ticketRef),
    ]);
    if (!ticket.exists) throw new HttpsError('not-found', 'Ticket unavailable.');
    if (ticket.get('status') === 'closed') return {status: 'closed'};
    if (!['open', 'in_progress', 'escalated'].includes(ticket.get('status'))) {
      throw new HttpsError('failed-precondition', 'Ticket is not open.');
    }
    tx.update(ticketRef, {
      status: 'closed',
      closedBy: actorId,
      closedByRole: actorRole,
      closedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      ...(resolutionNote ? {resolutionNote} : {}),
    });
    notifyUser(
      tx,
      ticket.get('userId'),
      `support_${ticketId}_closed`,
      'Support request closed',
      resolutionNote || 'Your support request has been marked closed.',
      {ticketId, category: 'support', overwrite: true},
    );
    writeAuditLog(tx, db, {
      actorId,
      actorRole,
      action: 'close_support_ticket',
      targetType: 'support_ticket',
      targetId: ticketId,
      details: {resolutionNote},
    });
    return {status: 'closed'};
  });
});

exports.applyForMerchant = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const storeName = typeof request.data?.storeName === 'string' ? request.data.storeName.trim() : '';
  if (storeName.length < 2 || storeName.length > 100) {
    throw new HttpsError('invalid-argument', 'Enter a valid store name.');
  }
  const optional = {};
  const hasLat = request.data?.latitude !== undefined && request.data?.latitude !== null;
  const hasLng = request.data?.longitude !== undefined && request.data?.longitude !== null;
  if (hasLat !== hasLng || (hasLat && !validLatLng(request.data.latitude, request.data.longitude))) {
    throw new HttpsError('invalid-argument', 'Invalid store location coordinates.');
  }
  if (hasLat) {
    optional.latitude = request.data.latitude;
    optional.longitude = request.data.longitude;
  }
  if (request.data?.serviceRadiusKm !== undefined && request.data?.serviceRadiusKm !== null) {
    const r = request.data.serviceRadiusKm;
    if (typeof r !== 'number' || !Number.isFinite(r) || r < 0.5 || r > 50) {
      throw new HttpsError('invalid-argument', 'Service radius must be between 0.5 and 50 km.');
    }
    optional.serviceRadiusKm = Math.round(r * 100) / 100;
  }
  if (request.data?.openingHours !== undefined && request.data?.openingHours !== null) {
    optional.openingHours = optionalText(request.data.openingHours, 120, 'opening hours');
  }
  if (request.data?.prepTimeMinutes !== undefined && request.data?.prepTimeMinutes !== null) {
    optional.prepTimeMinutes = safeInt(request.data.prepTimeMinutes, 1, 45, 'prep time');
  }

  const ref = db.collection('merchant_accounts').doc(userId);
  await db.runTransaction(async (tx) => {
    const existing = await tx.get(ref);
    if (existing.exists && existing.get('status') !== 'rejected') {
      throw new HttpsError('already-exists', 'An application already exists for this account.');
    }
    tx.set(ref, {
      storeName,
      status: 'pending',
      isOpen: true,
      ...optional,
      submittedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
  });
  return {status: 'pending'};
});

exports.reviewMerchantApplication = onCall({region: REGION}, async (request) => {
  const adminId = uid(request);
  const merchantId = documentId(request.data?.merchantId);
  const decision = request.data?.decision;
  if (!['approved', 'rejected', 'suspended'].includes(decision)) {
    throw new HttpsError('invalid-argument', 'Invalid decision.');
  }
  const reason = optionalText(request.data?.reason, 300, 'reason');
  if (adminId === merchantId) {
    throw new HttpsError('permission-denied', 'You cannot review your own application.');
  }
  const adminRef = db.collection('admin_accounts').doc(adminId);
  const merchantRef = db.collection('merchant_accounts').doc(merchantId);
  const storeDirRef = db.collection('store_directory').doc(merchantId);

  await db.runTransaction(async (tx) => {
    const [admin, merchant, storeDir] = await Promise.all([
      tx.get(adminRef),
      tx.get(merchantRef),
      tx.get(storeDirRef),
    ]);
    if (!admin.exists || admin.get('status') !== 'active') {
      throw new HttpsError('permission-denied', 'Administrator approval is required.');
    }
    if (!merchant.exists) {
      throw new HttpsError('not-found', 'Merchant application not found.');
    }
    const current = merchant.get('status');
    if (current === decision) return;
    const allowed = (current === 'pending' && ['approved', 'rejected'].includes(decision)) ||
      (current === 'approved' && decision === 'suspended') ||
      (current === 'suspended' && ['approved', 'rejected'].includes(decision));
    if (!allowed) {
      throw new HttpsError('failed-precondition', `Cannot transition merchant from ${current} to ${decision}.`);
    }
    const m = merchant.data();
    tx.update(merchantRef, {
      status: decision,
      reviewedBy: adminId,
      reviewedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      ...(reason ? {reviewReason: reason} : {}),
    });
    const baseDir = storeDir.exists ? storeDir.data() : {};
    tx.set(
      storeDirRef,
      {
        merchantId,
        status: decision,
        storeName: typeof m.storeName === 'string' && m.storeName.trim()
          ? m.storeName.trim()
          : (baseDir.storeName || 'Partner Store'),
        isOpen: decision === 'approved' ? (m.isOpen ?? baseDir.isOpen ?? true) : false,
        prepTimeMinutes: m.prepTimeMinutes ?? baseDir.prepTimeMinutes ?? 8,
        baseDeliveryFeePaise: m.baseDeliveryFeePaise ?? baseDir.baseDeliveryFeePaise ?? null,
        freeDeliveryAbovePaise: m.freeDeliveryAbovePaise ?? baseDir.freeDeliveryAbovePaise ?? null,
        handlingFeePaise: m.handlingFeePaise ?? baseDir.handlingFeePaise ?? null,
        serviceRadiusKm: m.serviceRadiusKm ?? baseDir.serviceRadiusKm ?? 8,
        openingHours: m.openingHours ?? baseDir.openingHours ?? '',
        ...(validLatLng(m.latitude, m.longitude) ? {latitude: m.latitude, longitude: m.longitude} : {}),
        updatedAt: FieldValue.serverTimestamp(),
      },
      {merge: true},
    );
    const titles = {
      approved: 'Merchant account approved',
      rejected: 'Merchant application rejected',
      suspended: 'Merchant account suspended',
    };
    const bodies = {
      approved: 'Your store is now live. You can manage products, offers, and orders.',
      rejected: reason || 'Your merchant application was not approved at this time.',
      suspended: reason || 'Your merchant store has been temporarily suspended.',
    };
    notifyUser(tx, merchantId, `merchant_${merchantId}_${decision}`, titles[decision], bodies[decision], {
      category: 'account',
      overwrite: true,
    });
    writeAuditLog(tx, db, {
      actorId: adminId,
      actorRole: 'admin',
      action: 'review_merchant_application',
      targetType: 'merchant_account',
      targetId: merchantId,
      details: {fromStatus: current, decision, reason},
    });
  });

  // Sync merchantApproved onto all products owned by this merchant outside the tx in bounded batches.
  await syncMerchantProductsApproval(merchantId, decision === 'approved');
  return {status: decision};
});

exports.saveMerchantProduct = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request);
  const productId = request.data?.productId ? documentId(request.data.productId) : null;
  const fields = productInput(request.data, {isUpdate: Boolean(productId)});
  const ref = productId ? db.collection('products').doc(productId) : db.collection('products').doc();
  await db.runTransaction(async (tx) => {
    const [merchant, existing] = await Promise.all([
      tx.get(db.collection('merchant_accounts').doc(merchantId)),
      tx.get(ref),
    ]);
    if (!merchant.exists || merchant.get('status') !== 'approved') {
      throw new HttpsError('permission-denied', 'Merchant approval is required.');
    }
    if (productId && (!existing.exists || existing.get('merchantId') !== merchantId)) {
      throw new HttpsError('permission-denied', 'This product does not belong to you.');
    }
    if (existing.exists) {
      tx.update(ref, {...fields, merchantApproved: true, updatedAt: FieldValue.serverTimestamp()});
    } else {
      tx.create(ref, {
        ...fields,
        merchantId,
        merchantApproved: true,
        reservedStock: 0,
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
  });
  return {productId: ref.id};
});

exports.setSandboxProductImage = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const merchantId = uid(request);
  const productId = documentId(request.data?.productId);
  const path = request.data?.imagePath;
  const prefix = `merchant_images/${merchantId}/`;
  if (typeof path !== 'string' || !path.startsWith(prefix) || !/^[A-Za-z0-9_-]+\.(jpg|png|webp)$/.test(path.slice(prefix.length))) {
    throw new HttpsError('invalid-argument', 'Invalid image path.');
  }

  const productRef = db.collection('products').doc(productId);
  // Verify merchant approval and product ownership BEFORE fetching Storage metadata.
  const [preMerchant, preProduct] = await Promise.all([
    db.collection('merchant_accounts').doc(merchantId).get(),
    productRef.get(),
  ]);
  if (!preMerchant.exists || preMerchant.get('status') !== 'approved' || !preProduct.exists || preProduct.get('merchantId') !== merchantId) {
    throw new HttpsError('permission-denied', 'Product unavailable.');
  }

  let metadata;
  try {
    [metadata] = await getStorage().bucket(resolveStorageBucket()).file(path).getMetadata();
  } catch (_) {
    throw new HttpsError('failed-precondition', 'Image upload was not found.');
  }
  if (!/^image\/(jpeg|png|webp)$/.test(metadata.contentType || '') || Number(metadata.size) < 1 || Number(metadata.size) > 5 * 1024 * 1024) {
    throw new HttpsError('invalid-argument', 'Image must be a JPEG, PNG or WebP under 5 MB.');
  }

  await db.runTransaction(async (tx) => {
    const [merchant, product] = await Promise.all([
      tx.get(db.collection('merchant_accounts').doc(merchantId)),
      tx.get(productRef),
    ]);
    if (!merchant.exists || merchant.get('status') !== 'approved' || !product.exists || product.get('merchantId') !== merchantId) {
      throw new HttpsError('permission-denied', 'Product unavailable.');
    }
    tx.update(productRef, {imagePath: path, updatedAt: FieldValue.serverTimestamp()});
  });
  return {updated: true};
});

// Merchants are approved by trusted admin tooling; a client-selected role grants nothing.
exports.createGroupOffer = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request);
  const productId = documentId(request.data?.productId);
  const groupPricePaise = request.data?.groupPricePaise;
  const target = request.data?.target;
  const deadlineMillis = request.data?.deadlineMillis;
  const terms = request.data?.terms;
  if (typeof terms !== 'string' || terms.trim().length < 5 || terms.length > 500) {
    throw new HttpsError('invalid-argument', 'Enter offer terms.');
  }
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.requestId));
  const merchantRef = db.collection('merchant_accounts').doc(merchantId);
  const productRef = db.collection('products').doc(productId);
  const limitRef = rateRef(db, 'offer', merchantId);
  const nowMillis = Date.now();
  await db.runTransaction(async (tx) => {
    const [merchant, product, existing, limit] = await Promise.all([
      tx.get(merchantRef),
      tx.get(productRef),
      tx.get(offerRef),
      tx.get(limitRef),
    ]);
    if (!merchant.exists || merchant.get('status') !== 'approved') {
      throw new HttpsError('permission-denied', 'Merchant approval is required.');
    }
    if (existing.exists) {
      const previous = existing.data();
      if (
        previous.merchantId !== merchantId ||
        previous.productId !== productId ||
        previous.groupPricePaise !== groupPricePaise ||
        previous.target !== target ||
        previous.deadline.toMillis() !== deadlineMillis ||
        previous.terms !== terms.trim()
      ) {
        throw new HttpsError('already-exists', 'This request identifier is already in use.');
      }
      return;
    }
    if (!product.exists || product.get('merchantId') !== merchantId || product.get('status') !== 'active') {
      throw new HttpsError('permission-denied', 'An active product owned by this merchant is required.');
    }
    const p = product.data();
    failPolicy(() => policy.validateOffer({
      regularPricePaise: p.pricePaise,
      groupPricePaise,
      target,
      stock: p.availableStock,
      deadlineMillis,
    }, nowMillis));
    const limitState = failPolicy(() => policy.rateLimit(limit.data(), nowMillis, 10));
    tx.update(productRef, {availableStock: p.availableStock - target, reservedStock: FieldValue.increment(target)});
    tx.create(offerRef, {
      merchantId,
      productId,
      productName: p.name,
      productUnit: p.unit,
      category: typeof p.category === 'string' ? p.category : '',
      imagePath: typeof p.imagePath === 'string' ? p.imagePath : null,
      sampleAsset: typeof p.sampleAsset === 'string' ? p.sampleAsset : null,
      sampleIcon: typeof p.sampleIcon === 'string' ? p.sampleIcon : null,
      regularPricePaise: p.pricePaise,
      groupPricePaise,
      target,
      count: 0,
      deadline: Timestamp.fromMillis(deadlineMillis),
      terms: terms.trim(),
      status: 'open',
      createdAt: FieldValue.serverTimestamp(),
    });
    tx.set(limitRef, limitState);
  });
  return {offerId: offerRef.id};
});

exports.joinGroupOffer = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.offerId));
  const memberRef = offerRef.collection('members').doc(userId);
  const limitRef = rateRef(db, 'join', userId);
  const nowMillis = Date.now();
  return db.runTransaction(async (tx) => {
    const [offer, member, limit] = await Promise.all([
      tx.get(offerRef),
      tx.get(memberRef),
      tx.get(limitRef),
    ]);
    if (!offer.exists) throw new HttpsError('not-found', 'Offer not found.');
    const g = offer.data();
    if (g.merchantId === userId) {
      throw new HttpsError('permission-denied', 'A merchant cannot join their own offer.');
    }
    const next = failPolicy(() => policy.joinTransition({
      status: g.status,
      count: g.count,
      target: g.target,
      deadlineMillis: g.deadline.toMillis(),
    }, nowMillis, member.exists));
    const limitState = failPolicy(() => policy.rateLimit(limit.data(), nowMillis, 30));

    // Read product, merchant, and (if succeeding) members BEFORE any writes.
    const extraReads = [
      tx.get(db.collection('products').doc(g.productId)),
      tx.get(db.collection('merchant_accounts').doc(g.merchantId)),
    ];
    if (next.status === 'succeeded') {
      extraReads.push(tx.get(offerRef.collection('members')));
    }
    const [product, merchant, members] = await Promise.all(extraReads);
    if (!product.exists || product.get('status') !== 'active') {
      throw new HttpsError('failed-precondition', 'Product is no longer active.');
    }
    if (!merchant.exists || merchant.get('status') !== 'approved') {
      throw new HttpsError('failed-precondition', 'Merchant is unavailable.');
    }
    if (members && members.size !== g.count) {
      throw new HttpsError('failed-precondition', 'Offer membership needs review.');
    }

    tx.create(memberRef, {userId, joinedAt: FieldValue.serverTimestamp()});
    tx.set(limitRef, limitState);
    tx.update(offerRef, {...next, ...(next.status === 'succeeded' ? {succeededAt: FieldValue.serverTimestamp()} : {})});
    if (members) {
      const checkoutDeadline = Timestamp.fromMillis(nowMillis + CHECKOUT_WINDOW_MS);
      const participants = [...members.docs.map((doc) => doc.id), userId];
      for (const participant of participants) {
        const draft = db.collection('users').doc(participant).collection('group_checkout_drafts').doc(offerRef.id);
        tx.create(draft, {
          offerId: offerRef.id,
          productId: g.productId,
          merchantId: g.merchantId,
          productName: g.productName,
          productUnit: g.productUnit,
          unitPricePaise: g.groupPricePaise,
          quantity: 1,
          status: 'awaiting_checkout',
          checkoutDeadline,
          createdAt: FieldValue.serverTimestamp(),
        });
        notifyUser(
          tx,
          participant,
          `group_${offerRef.id}_succeeded`,
          'Your group succeeded',
          'Your reserved item is ready for checkout for 24 hours.',
          {offerId: offerRef.id, category: 'group'},
        );
      }
    }
    return next;
  });
});

exports.leaveGroupOffer = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const offerRef = db.collection('group_offers').doc(documentId(request.data?.offerId));
  const memberRef = offerRef.collection('members').doc(userId);
  const limitRef = rateRef(db, 'leave', userId);
  const nowMillis = Date.now();
  await db.runTransaction(async (tx) => {
    const [offer, member, limit] = await Promise.all([
      tx.get(offerRef),
      tx.get(memberRef),
      tx.get(limitRef),
    ]);
    if (!offer.exists) throw new HttpsError('not-found', 'Offer not found.');
    const g = offer.data();
    if (nowMillis >= g.deadline.toMillis()) throw new HttpsError('failed-precondition', 'Offer has expired.');
    const next = failPolicy(() => policy.leaveTransition(g, member.exists));
    const limitState = failPolicy(() => policy.rateLimit(limit.data(), nowMillis, 30));
    tx.delete(memberRef);
    tx.update(offerRef, next);
    tx.set(limitRef, limitState);
  });
  return {left: true};
});

// This adapter is deliberately limited to the disposable local emulator.
// A real delivery partner must supply and sign quotes before pilot deployment.
exports.requestSandboxDeliveryQuote = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request);
  const offerId = documentId(request.data?.offerId);
  const contact = deliveryDetails(request.data);
  const tipPaise = parseTipPaise(request.data?.tipPaise);
  const substitutionPref = parseSubstitutionPref(request.data?.substitutionPref);
  const nowMillis = Date.now();

  const draftSnap = await db.collection('users').doc(userId).collection('group_checkout_drafts').doc(offerId).get();
  if (!draftSnap.exists || draftSnap.get('status') !== 'awaiting_checkout' || draftSnap.get('checkoutDeadline').toMillis() <= nowMillis) {
    throw new HttpsError('failed-precondition', 'Your group checkout is unavailable.');
  }
  const merchantId = draftSnap.get('merchantId');
  const unitPricePaise = draftSnap.get('unitPricePaise');
  const [configSnap, storeDirSnap] = await Promise.all([
    db.collection('platform_config').doc('default').get(),
    typeof merchantId === 'string' && merchantId.length > 0
      ? db.collection('store_directory').doc(merchantId).get()
      : Promise.resolve(null),
  ]);
  if (storeDirSnap?.exists && storeDirSnap.get('isOpen') === false) {
    throw new HttpsError('failed-precondition', 'Store is currently closed.');
  }
  const merchantConfig = storeDirSnap?.exists ? storeDirSnap.data() : {};
  const breakdown = failPolicy(() => calculateBillBreakdown({
    items: [{pricePaise: unitPricePaise, quantity: 1}],
    config: configSnap.exists ? configSnap.data() : null,
    merchantConfig,
    customerLat: contact.latitude,
    customerLng: contact.longitude,
    tipPaise,
    nowMillis,
  }));
  if (breakdown.serviceable === false) {
    throw new HttpsError('failed-precondition', 'Delivery address is outside this store\'s delivery radius.');
  }

  const ref = db.collection('delivery_quotes').doc();
  const storeName = typeof merchantConfig.storeName === 'string' && merchantConfig.storeName.trim()
    ? merchantConfig.storeName.trim()
    : 'Partner Store';
  await ref.create({
    userId,
    offerId,
    merchantId: merchantId || null,
    storeName,
    ...contact,
    providerId: 'sandbox-only',
    feePaise: breakdown.deliveryFeePaise,
    tipPaise: breakdown.tipPaise,
    totalPaise: breakdown.totalPaise,
    distanceKm: breakdown.distanceKm,
    etaMinutes: breakdown.etaMinutes,
    substitutionPref,
    billBreakdown: breakdown,
    status: 'available',
    expiresAt: Timestamp.fromMillis(nowMillis + QUOTE_WINDOW_MS),
    createdAt: FieldValue.serverTimestamp(),
  });
  return {
    quoteId: ref.id,
    feePaise: breakdown.deliveryFeePaise,
    totalPaise: breakdown.totalPaise,
    isSandbox: true,
    breakdown,
  };
});

exports.requestSandboxCartQuote = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request);
  const contact = deliveryDetails(request.data);
  const rawItems = request.data?.items;
  const tipPaise = parseTipPaise(request.data?.tipPaise);
  const substitutionPref = parseSubstitutionPref(request.data?.substitutionPref);
  const rawCouponCode = parseCouponCode(request.data?.couponCode);
  const couponRef = rawCouponCode && COUPON_CODE_RE.test(rawCouponCode)
    ? db.collection('coupons').doc(rawCouponCode)
    : null;

  if (!Array.isArray(rawItems) || rawItems.length < 1 || rawItems.length > 20) {
    throw new HttpsError('invalid-argument', 'Choose 1 to 20 products.');
  }
  const items = rawItems.map((item) => {
    const productId = documentId(item?.productId);
    const quantity = item?.quantity;
    if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10) {
      throw new HttpsError('invalid-argument', 'Choose 1 to 10 of each item.');
    }
    return {productId, quantity};
  });
  if (new Set(items.map((item) => item.productId)).size !== items.length) {
    throw new HttpsError('invalid-argument', 'Duplicate product.');
  }

  const quoteRef = db.collection('delivery_quotes').doc();
  const productRefs = items.map((item) => db.collection('products').doc(item.productId));
  const nowMillis = Date.now();
  let breakdown;

  await db.runTransaction(async (tx) => {
    const products = await tx.getAll(...productRefs);
    if (products.some((p) => !p.exists || p.get('status') !== 'active')) {
      throw new HttpsError('failed-precondition', 'A product is no longer available.');
    }
    const merchantId = products[0].get('merchantId');
    if (products.some((p) => p.get('merchantId') !== merchantId)) {
      throw new HttpsError('failed-precondition', 'Please order from one merchant at a time.');
    }
    const metaRefs = [
      db.collection('merchant_accounts').doc(merchantId),
      db.collection('platform_config').doc('default'),
      db.collection('store_directory').doc(merchantId),
    ];
    if (couponRef) metaRefs.push(couponRef);
    const [merchant, configSnap, storeDirSnap, couponSnap] = await tx.getAll(...metaRefs);
    if (!merchant.exists || merchant.get('status') !== 'approved') {
      throw new HttpsError('failed-precondition', 'Merchant is unavailable.');
    }
    if (storeDirSnap?.exists && storeDirSnap.get('isOpen') === false) {
      throw new HttpsError('failed-precondition', 'Store is currently closed.');
    }
    const quotedItems = products.map((p, i) => {
      const pricePaise = p.get('pricePaise');
      const stock = p.get('availableStock');
      const mrpPaise = p.get('mrpPaise');
      if (!Number.isSafeInteger(pricePaise) || pricePaise <= 0 || !Number.isInteger(stock) || stock < items[i].quantity) {
        throw new HttpsError('failed-precondition', 'A product is out of stock.');
      }
      return {
        ...items[i],
        name: p.get('name'),
        unit: p.get('unit'),
        pricePaise,
        ...(Number.isSafeInteger(mrpPaise) && mrpPaise >= pricePaise ? {mrpPaise} : {}),
      };
    });

    let couponDoc = couponSnap?.exists ? couponSnap.data() : null;
    let couponCodeForCalc = rawCouponCode;
    let overrideCouponReason = '';
    if (couponDoc && typeof couponDoc.assignedUserId === 'string' && couponDoc.assignedUserId.length > 0 && couponDoc.assignedUserId !== userId) {
      couponDoc = null;
      couponCodeForCalc = '';
      overrideCouponReason = 'This coupon is assigned to another account.';
    } else if (rawCouponCode && !couponRef) {
      overrideCouponReason = 'Invalid coupon code.';
      couponCodeForCalc = '';
    }

    const merchantConfig = storeDirSnap?.exists ? storeDirSnap.data() : {};
    breakdown = failPolicy(() => calculateBillBreakdown({
      items: quotedItems,
      config: configSnap.exists ? configSnap.data() : null,
      merchantConfig,
      customerLat: contact.latitude,
      customerLng: contact.longitude,
      couponDoc,
      couponCode: couponCodeForCalc,
      tipPaise,
      nowMillis,
    }));
    if (overrideCouponReason) {
      breakdown = {...breakdown, couponReason: overrideCouponReason};
    }
    if (breakdown.serviceable === false) {
      throw new HttpsError('failed-precondition', 'Delivery address is outside this store\'s delivery radius.');
    }
    if (!Number.isSafeInteger(breakdown.totalPaise) || breakdown.totalPaise > 10000000) {
      throw new HttpsError('failed-precondition', 'Basket total is too high.');
    }

    const storeName = typeof merchantConfig.storeName === 'string' && merchantConfig.storeName.trim()
      ? merchantConfig.storeName.trim()
      : (typeof merchant.get('storeName') === 'string' && merchant.get('storeName').trim()
        ? merchant.get('storeName').trim()
        : 'Partner Store');

    tx.create(quoteRef, {
      ...contact,
      userId,
      merchantId,
      storeName,
      items: quotedItems,
      subtotalPaise: breakdown.subtotalPaise,
      feePaise: breakdown.deliveryFeePaise,
      tipPaise: breakdown.tipPaise,
      couponCode: breakdown.couponCode,
      couponDiscountPaise: breakdown.couponDiscountPaise,
      totalPaise: breakdown.totalPaise,
      distanceKm: breakdown.distanceKm,
      etaMinutes: breakdown.etaMinutes,
      substitutionPref,
      billBreakdown: breakdown,
      kind: 'sandbox_cart',
      providerId: 'sandbox-only',
      status: 'available',
      expiresAt: Timestamp.fromMillis(nowMillis + QUOTE_WINDOW_MS),
      createdAt: FieldValue.serverTimestamp(),
    });
  });

  return {
    quoteId: quoteRef.id,
    feePaise: breakdown.deliveryFeePaise,
    totalPaise: breakdown.totalPaise,
    isSandbox: true,
    breakdown,
  };
});

exports.placeSandboxCartCodOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const paymentMethod = request.data?.paymentMethod ?? 'cash_on_delivery';
  if (!['cash_on_delivery', 'demo_online', 'razorpay_test'].includes(paymentMethod)) {
    throw new HttpsError('invalid-argument', 'Invalid demo payment method.');
  }
  const userId = uid(request);
  const quoteId = documentId(request.data?.quoteId);
  const quoteRef = db.collection('delivery_quotes').doc(quoteId);
  const orderRef = db.collection('orders').doc(`cart_${quoteId}`);
  const nowMillis = Date.now();

  return db.runTransaction(async (tx) => {
    const [quote, existing] = await Promise.all([tx.get(quoteRef), tx.get(orderRef)]);
    if (existing.exists) {
      if (existing.get('customerId') !== userId) {
        throw new HttpsError('permission-denied', 'Order unavailable.');
      }
      return {orderId: orderRef.id, status: existing.get('status')};
    }
    if (
      !quote.exists ||
      quote.get('kind') !== 'sandbox_cart' ||
      quote.get('userId') !== userId ||
      quote.get('status') !== 'available' ||
      quote.get('expiresAt').toMillis() <= nowMillis
    ) {
      throw new HttpsError('failed-precondition', 'A current delivery quote is required.');
    }
    if (quote.get('razorpayVerified') === true && paymentMethod !== 'razorpay_test') {
      throw new HttpsError('failed-precondition', 'This quote already has a verified Razorpay test payment.');
    }
    if (paymentMethod === 'razorpay_test' && quote.get('razorpayVerified') !== true) {
      throw new HttpsError('failed-precondition', 'A verified Razorpay test payment is required.');
    }

    const q = quote.data();
    const productRefs = q.items.map((item) => db.collection('products').doc(item.productId));
    const appliedCouponCode = typeof q.couponCode === 'string' && q.couponCode.length > 0 ? q.couponCode : '';
    const couponRef = appliedCouponCode ? db.collection('coupons').doc(appliedCouponCode) : null;
    const readRefs = [db.collection('merchant_accounts').doc(q.merchantId), ...productRefs];
    if (couponRef) readRefs.push(couponRef);
    const readSnaps = await tx.getAll(...readRefs);
    const merchant = readSnaps[0];
    const products = readSnaps.slice(1, 1 + productRefs.length);
    const couponSnap = couponRef ? readSnaps[readSnaps.length - 1] : null;

    if (!merchant.exists || merchant.get('status') !== 'approved') {
      throw new HttpsError('failed-precondition', 'Merchant is unavailable.');
    }
    if (couponRef) {
      const cData = couponSnap?.exists ? couponSnap.data() : null;
      if (cData && typeof cData.assignedUserId === 'string' && cData.assignedUserId.length > 0 && cData.assignedUserId !== userId) {
        throw new HttpsError('failed-precondition', 'Coupon is no longer available. Please request a new quote.');
      }
      const check = validateCoupon({
        coupon: cData,
        code: appliedCouponCode,
        subtotalPaise: q.subtotalPaise,
        nowMillis,
      });
      if (!check.applied) {
        throw new HttpsError('failed-precondition', 'Coupon is no longer available. Please request a new quote.');
      }
    }
    for (let i = 0; i < products.length; i++) {
      const p = products[i];
      const item = q.items[i];
      const stock = p.exists ? p.get('availableStock') : undefined;
      if (
        !p.exists ||
        p.get('status') !== 'active' ||
        p.get('merchantId') !== q.merchantId ||
        p.get('pricePaise') !== item.pricePaise ||
        !Number.isInteger(stock) ||
        stock < item.quantity
      ) {
        throw new HttpsError('failed-precondition', 'Price or availability changed. Please request a new quote.');
      }
    }

    for (let i = 0; i < products.length; i++) {
      tx.update(productRefs[i], {availableStock: FieldValue.increment(-q.items[i].quantity)});
    }
    if (couponRef) {
      tx.update(couponRef, {usedCount: FieldValue.increment(1), updatedAt: FieldValue.serverTimestamp()});
    }

    const orderDoc = {
      customerId: userId,
      merchantId: q.merchantId,
      storeName: q.storeName || (typeof merchant.get('storeName') === 'string' ? merchant.get('storeName') : 'Partner Store'),
      items: q.items,
      productName: q.items.length === 1 ? q.items[0].name : `${q.items.length} items`,
      totalPaise: q.totalPaise,
      subtotalPaise: q.subtotalPaise,
      deliveryFeePaise: q.feePaise,
      tipPaise: Number.isSafeInteger(q.tipPaise) ? q.tipPaise : 0,
      couponCode: appliedCouponCode,
      billBreakdown: q.billBreakdown || null,
      distanceKm: q.distanceKm ?? null,
      etaMinutes: q.etaMinutes ?? 15,
      substitutionPref: q.substitutionPref || 'call_me',
      taxesIncluded: true,
      paymentMethod,
      paymentStatus: paymentMethod === 'razorpay_test'
        ? 'test_captured'
        : paymentMethod === 'demo_online'
          ? 'simulated_paid'
          : 'uncollected',
      ...(paymentMethod === 'razorpay_test'
        ? {razorpayPaymentId: q.razorpayPaymentId, razorpayOrderId: q.razorpayOrderId}
        : {}),
      status: 'pending_merchant',
      deliveryProviderId: q.providerId,
      recipient: q.recipient,
      phone: q.phone,
      address: q.address,
      instructions: q.instructions,
      ...(q.latitude != null ? {latitude: q.latitude, longitude: q.longitude} : {}),
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    };

    tx.create(orderRef, orderDoc);
    notifyUser(tx, userId, `order_${orderRef.id}_placed`, 'Test order placed', 'The merchant has received your sandbox order.', {
      orderId: orderRef.id,
      category: 'order',
    });
    notifyUser(tx, q.merchantId, `order_${orderRef.id}_new_m`, 'New order received', `Order for ${orderDoc.productName} is awaiting acceptance.`, {
      orderId: orderRef.id,
      category: 'order',
    });
    tx.update(quoteRef, {status: 'used', orderId: orderRef.id});
    return {orderId: orderRef.id, status: 'pending_merchant'};
  });
});

// Test-mode only. A quote is locked before the external request to prevent
// concurrent order creation; ambiguous failures require manual reconciliation.
exports.createRazorpayTestOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request);
  const quoteId = documentId(request.data?.quoteId);
  if (quoteId.length > 37) {
    throw new HttpsError('invalid-argument', 'Quote identifier is too long for payment receipt.');
  }
  let gateway;
  try {
    gateway = gatewayFromEnvironment();
  } catch (_) {
    throw new HttpsError('failed-precondition', 'Razorpay test credentials are not configured on the server.');
  }
  const ref = db.collection('delivery_quotes').doc(quoteId);
  const result = await db.runTransaction(async (tx) => {
    const quote = await tx.get(ref);
    if (
      !quote.exists ||
      quote.get('userId') !== userId ||
      quote.get('kind') !== 'sandbox_cart' ||
      quote.get('status') !== 'available' ||
      quote.get('expiresAt').toMillis() <= Date.now()
    ) {
      throw new HttpsError('failed-precondition', 'A current demo cart quote is required.');
    }
    if (quote.get('razorpayOrderId')) {
      return {orderId: quote.get('razorpayOrderId'), amountPaise: quote.get('totalPaise')};
    }
    if (quote.get('razorpayCreating')) {
      throw new HttpsError('failed-precondition', 'Payment setup is pending review; use a new quote.');
    }
    tx.update(ref, {razorpayCreating: true});
    return {amountPaise: quote.get('totalPaise')};
  });
  if (result.orderId) return {...result, keyId: gateway.keyId};
  try {
    const order = await gateway.createOrder({amountPaise: result.amountPaise, receipt: `fd_${quoteId}`});
    await ref.update({razorpayOrderId: order.id, razorpayCreating: false});
    return {orderId: order.id, amountPaise: order.amountPaise, keyId: gateway.keyId};
  } catch (_) {
    await ref.update({razorpayCreating: false, lastRazorpayError: 'create_failed'}).catch(() => {});
    throw new HttpsError('unavailable', 'Could not start Razorpay test checkout. Please request a new quote.');
  }
});

exports.verifyRazorpayTestPayment = onCall({region: REGION}, async (request) => {
  sandboxOnly();
  const userId = uid(request);
  const quoteId = documentId(request.data?.quoteId);
  const paymentId = request.data?.paymentId;
  const signature = request.data?.signature;
  const ref = db.collection('delivery_quotes').doc(quoteId);
  const quote = await ref.get();
  if (!quote.exists || quote.get('userId') !== userId || quote.get('kind') !== 'sandbox_cart' || !quote.get('razorpayOrderId')) {
    throw new HttpsError('permission-denied', 'Payment unavailable.');
  }
  let gateway;
  try {
    gateway = gatewayFromEnvironment();
  } catch (_) {
    throw new HttpsError('failed-precondition', 'Razorpay test credentials are not configured.');
  }
  if (!verifyCheckoutSignature({storedOrderId: quote.get('razorpayOrderId'), paymentId, signature, keySecret: gateway.keySecret})) {
    throw new HttpsError('permission-denied', 'Payment verification failed.');
  }
  try {
    await gateway.verifyCapturedPayment({
      storedOrderId: quote.get('razorpayOrderId'),
      paymentId,
      expectedAmountPaise: quote.get('totalPaise'),
    });
  } catch (_) {
    throw new HttpsError('failed-precondition', 'Payment is not captured yet. Check the Razorpay test dashboard.');
  }
  const reconciliationNeeded = await db.runTransaction(async (tx) => {
    const current = await tx.get(ref);
    if (current.get('razorpayPaymentId') && current.get('razorpayPaymentId') !== paymentId) {
      throw new HttpsError('already-exists', 'A different payment was already recorded.');
    }
    const unavailableOrExpired = current.get('status') !== 'available' || current.get('expiresAt').toMillis() <= Date.now();
    tx.update(ref, {
      razorpayPaymentId: paymentId,
      razorpayVerified: true,
      ...(unavailableOrExpired
        ? {reconciliationRequired: true, reconciliationReason: 'quote_unavailable_after_capture'}
        : {}),
    });
    return unavailableOrExpired;
  });
  if (reconciliationNeeded) {
    console.error('Captured Razorpay payment on expired/unavailable quote', {quoteId, paymentId});
  }
  return {verified: true, ...(reconciliationNeeded ? {reconciliationRequired: true} : {})};
});

// A quote must be written by a trusted delivery adapter and bind the recipient,
// address, user and offer. The app cannot supply a price or edit an order.
exports.placeGroupCodOrder = onCall({region: REGION}, async (request) => {
  sandboxOnly(); // Real fulfilment must be explicitly enabled only after provider integration and review.
  const paymentMethod = request.data?.paymentMethod ?? 'cash_on_delivery';
  if (!['cash_on_delivery', 'demo_online'].includes(paymentMethod)) {
    throw new HttpsError('invalid-argument', 'Invalid demo payment method.');
  }
  const userId = uid(request);
  const offerId = documentId(request.data?.offerId);
  const quoteId = documentId(request.data?.quoteId);
  const draftRef = db.collection('users').doc(userId).collection('group_checkout_drafts').doc(offerId);
  const quoteRef = db.collection('delivery_quotes').doc(quoteId);
  const orderRef = db.collection('orders').doc(`group_${createHash('sha256').update(JSON.stringify([offerId, userId])).digest('hex').slice(0, 48)}`);
  const nowMillis = Date.now();

  return db.runTransaction(async (tx) => {
    const [draft, quote, existing] = await Promise.all([
      tx.get(draftRef),
      tx.get(quoteRef),
      tx.get(orderRef),
    ]);
    if (existing.exists) return {orderId: orderRef.id, status: existing.get('status')};
    if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('checkoutDeadline').toMillis() <= nowMillis) {
      throw new HttpsError('failed-precondition', 'Your group checkout has expired or is unavailable.');
    }
    if (
      !quote.exists ||
      quote.get('status') !== 'available' ||
      quote.get('userId') !== userId ||
      quote.get('offerId') !== offerId ||
      quote.get('expiresAt').toMillis() <= nowMillis
    ) {
      throw new HttpsError('failed-precondition', 'A current delivery quote is required.');
    }
    const q = quote.data();
    const d = draft.data();
    if (
      !Number.isSafeInteger(q.feePaise) ||
      q.feePaise < 0 ||
      q.feePaise > 10000000 ||
      typeof q.recipient !== 'string' ||
      typeof q.phone !== 'string' ||
      typeof q.address !== 'string' ||
      typeof q.providerId !== 'string'
    ) {
      throw new HttpsError('failed-precondition', 'Delivery quote is invalid.');
    }
    const productRef = db.collection('products').doc(d.productId);
    const merchantRef = db.collection('merchant_accounts').doc(d.merchantId);
    const [product, merchant] = await Promise.all([tx.get(productRef), tx.get(merchantRef)]);
    const reservedStock = product.exists ? product.get('reservedStock') : undefined;
    if (
      !product.exists ||
      product.get('status') !== 'active' ||
      !Number.isInteger(reservedStock) ||
      reservedStock < 1 ||
      !merchant.exists ||
      merchant.get('status') !== 'approved'
    ) {
      throw new HttpsError('failed-precondition', 'This order is unavailable.');
    }
    const tipPaise = Number.isSafeInteger(q.tipPaise) && q.tipPaise >= 0 ? q.tipPaise : 0;
    const total = d.unitPricePaise + q.feePaise + tipPaise;
    if (!Number.isSafeInteger(total) || total <= 0) {
      throw new HttpsError('failed-precondition', 'Invalid order total.');
    }
    tx.create(orderRef, {
      customerId: userId,
      merchantId: d.merchantId,
      storeName: q.storeName || (typeof merchant.get('storeName') === 'string' ? merchant.get('storeName') : 'Partner Store'),
      offerId,
      productId: d.productId,
      productName: d.productName,
      productUnit: d.productUnit,
      quantity: 1,
      unitPricePaise: d.unitPricePaise,
      deliveryFeePaise: q.feePaise,
      tipPaise,
      billBreakdown: q.billBreakdown || null,
      distanceKm: q.distanceKm ?? null,
      etaMinutes: q.etaMinutes ?? 15,
      substitutionPref: q.substitutionPref || 'call_me',
      totalPaise: total,
      taxesIncluded: true,
      paymentMethod,
      paymentStatus: paymentMethod === 'demo_online' ? 'simulated_paid' : 'uncollected',
      status: 'pending_merchant',
      deliveryProviderId: q.providerId,
      recipient: q.recipient,
      phone: q.phone,
      address: q.address,
      instructions: q.instructions,
      ...(q.latitude != null ? {latitude: q.latitude, longitude: q.longitude} : {}),
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    notifyUser(tx, userId, `order_${orderRef.id}_placed`, 'Test order placed', 'The merchant has received your sandbox order.', {
      orderId: orderRef.id,
      category: 'order',
    });
    notifyUser(tx, d.merchantId, `order_${orderRef.id}_new_m`, 'New group order received', `Group order for ${d.productName} is awaiting acceptance.`, {
      orderId: orderRef.id,
      category: 'order',
    });
    tx.update(draftRef, {status: 'ordered', orderId: orderRef.id, orderedAt: FieldValue.serverTimestamp()});
    tx.update(quoteRef, {status: 'used', orderId: orderRef.id});
    tx.update(productRef, {reservedStock: FieldValue.increment(-1)});
    return {orderId: orderRef.id, status: 'pending_merchant'};
  });
});

exports.merchantOrderAction = onCall({region: REGION}, async (request) => {
  const merchantId = uid(request);
  const orderRef = db.collection('orders').doc(documentId(request.data?.orderId));
  const action = request.data?.action;
  if (!['accept', 'reject', 'mark_picking', 'pack'].includes(action)) {
    throw new HttpsError('invalid-argument', 'Invalid action.');
  }
  const rejectionReason = optionalText(request.data?.rejectionReason, 300, 'rejection reason');

  return db.runTransaction(async (tx) => {
    const [order, merchant] = await Promise.all([
      tx.get(orderRef),
      tx.get(db.collection('merchant_accounts').doc(merchantId)),
    ]);
    if (!merchant.exists || merchant.get('status') !== 'approved' || !order.exists || order.get('merchantId') !== merchantId) {
      throw new HttpsError('permission-denied', 'Order unavailable.');
    }
    const current = order.get('status');
    const targetMap = {
      accept: 'accepted',
      reject: 'rejected',
      mark_picking: 'picking',
      pack: 'ready_for_pickup',
    };
    const next = targetMap[action];
    if (current === next) return {status: next};

    if ((action === 'accept' || action === 'reject') && current !== 'pending_merchant') {
      throw new HttpsError('failed-precondition', 'Order is no longer awaiting acceptance.');
    }
    if (action === 'mark_picking' && current !== 'accepted') {
      throw new HttpsError('failed-precondition', 'Accept this order before picking.');
    }
    if (action === 'pack' && !['accepted', 'picking'].includes(current)) {
      throw new HttpsError('failed-precondition', 'Accept this order before packing.');
    }

    let restore = null;
    if (action === 'reject') {
      restore = await restoreOrderStock(tx, order);
    }
    if (action === 'pack') {
      // ensureOrderHandoff performs tx.getAll() reads internally, so run it before any writes.
      await fulfillment.ensureOrderHandoff(tx, db, orderRef.id, order.data());
    }
    if (restore) restore();

    const paymentMethod = order.get('paymentMethod');
    const extraUpdate = {};
    if (action === 'reject') {
      if (rejectionReason) extraUpdate.rejectionReason = rejectionReason;
      if (paymentMethod === 'demo_online') extraUpdate.paymentStatus = 'simulated_refund';
      if (paymentMethod === 'razorpay_test') extraUpdate.paymentStatus = 'refund_pending';
    } else if (action === 'mark_picking') {
      extraUpdate.pickerId = merchantId;
      extraUpdate.pickingStartedAt = FieldValue.serverTimestamp();
    } else if (action === 'pack') {
      extraUpdate.packedAt = FieldValue.serverTimestamp();
    }

    tx.update(orderRef, {status: next, ...extraUpdate, updatedAt: FieldValue.serverTimestamp()});

    const messages = {
      accepted: 'Merchant accepted your order.',
      rejected: rejectionReason
        ? `Merchant could not accept your order: ${rejectionReason}`
        : (paymentMethod === 'razorpay_test'
          ? 'Merchant could not accept your order. A refund is queued for review.'
          : 'Merchant could not accept your order.'),
      picking: 'Your order is now being picked and packed.',
      ready_for_pickup: 'Your order is packed and awaiting a delivery partner.',
    };
    notifyUser(tx, order.get('customerId'), `order_${orderRef.id}_${next}`, 'Order update', messages[next], {
      orderId: orderRef.id,
      category: 'order',
      overwrite: true,
    });
    return {status: next};
  });
});

exports.cancelPendingCodOrder = onCall({region: REGION}, async (request) => {
  const userId = uid(request);
  const orderRef = db.collection('orders').doc(documentId(request.data?.orderId));
  const reason = optionalText(request.data?.reason, 300, 'cancellation reason');

  return db.runTransaction(async (tx) => {
    const order = await tx.get(orderRef);
    if (!order.exists || order.get('customerId') !== userId) {
      throw new HttpsError('permission-denied', 'Order unavailable.');
    }
    const status = order.get('status');
    const paymentMethod = order.get('paymentMethod');
    const paymentStatus = order.get('paymentStatus');
    if (status === 'cancelled' || status === 'refund_pending') {
      return {status};
    }
    const allowed = status === 'pending_merchant' && (
      (paymentMethod === 'cash_on_delivery' && paymentStatus === 'uncollected') ||
      (paymentMethod === 'demo_online' && paymentStatus === 'simulated_paid') ||
      (paymentMethod === 'razorpay_test' && paymentStatus === 'test_captured')
    );
    if (!allowed) {
      throw new HttpsError('failed-precondition', 'This order can no longer be cancelled here.');
    }
    const restore = await restoreOrderStock(tx, order);
    restore();
    const isRazorpay = paymentMethod === 'razorpay_test';
    const nextStatus = isRazorpay ? 'refund_pending' : 'cancelled';
    const nextPaymentStatus = isRazorpay
      ? 'refund_pending'
      : paymentMethod === 'demo_online'
        ? 'simulated_refund'
        : paymentStatus;

    tx.update(orderRef, {
      status: nextStatus,
      paymentStatus: nextPaymentStatus,
      ...(reason ? {cancelledReason: reason} : {}),
      cancelledAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    notifyUser(
      tx,
      userId,
      `order_${orderRef.id}_${nextStatus}`,
      isRazorpay ? 'Order cancelled — refund pending' : 'Test order cancelled',
      isRazorpay
        ? 'Your order was cancelled and your test refund is queued for admin review.'
        : 'Your sandbox order was cancelled.',
      {orderId: orderRef.id, category: 'order', overwrite: true},
    );
    const merchantId = order.get('merchantId');
    if (typeof merchantId === 'string' && merchantId.length > 0) {
      notifyUser(
        tx,
        merchantId,
        `order_${orderRef.id}_cancelled_m`,
        'Order cancelled by customer',
        reason || `Order ${orderRef.id.slice(-6)} was cancelled before acceptance.`,
        {orderId: orderRef.id, category: 'order', overwrite: true},
      );
    }
    return {status: nextStatus};
  });
});

exports.razorpayWebhook = onRequest({region: REGION}, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({error: 'Method not allowed'});
    return;
  }
  const secret = process.env.RAZORPAY_WEBHOOK_SECRET;
  if (typeof secret !== 'string' || !secret) {
    res.status(503).json({error: 'Webhook not configured'});
    return;
  }
  const rawBody = Buffer.isBuffer(req.rawBody) ? req.rawBody : null;
  const signature = req.get('x-razorpay-signature');
  if (!rawBody || !verifyWebhookSignature(rawBody, signature, secret)) {
    res.status(401).json({error: 'Invalid signature'});
    return;
  }

  let payload;
  try {
    payload = JSON.parse(rawBody.toString('utf8'));
  } catch (_) {
    res.status(400).json({error: 'Invalid JSON payload'});
    return;
  }
  const headerEventId = req.get('x-razorpay-event-id');
  const eventId = typeof headerEventId === 'string' && EVENT_ID_RE.test(headerEventId)
    ? headerEventId
    : createHash('sha256').update(rawBody).digest('hex');
  const eventType = typeof payload?.event === 'string' ? payload.event.slice(0, 80) : 'unknown';

  const eventRef = db.collection('webhook_events').doc(eventId);
  let duplicate = false;
  try {
    await db.runTransaction(async (tx) => {
      const existing = await tx.get(eventRef);
      if (existing.exists) {
        duplicate = true;
        return;
      }
      tx.create(eventRef, {
        provider: 'razorpay',
        event: eventType,
        receivedAt: FieldValue.serverTimestamp(),
      });
    });
  } catch (err) {
    console.error('Webhook idempotency error', {eventId, message: err?.message || 'unknown_error'});
    res.status(500).json({error: 'Internal error'});
    return;
  }

  if (duplicate) {
    res.status(200).json({duplicate: true});
    return;
  }

  try {
    if (eventType === 'payment.captured' || eventType === 'order.paid') {
      const paymentEntity = payload?.payload?.payment?.entity;
      const razorpayOrderId = paymentEntity?.order_id;
      const paymentId = paymentEntity?.id;
      if (typeof razorpayOrderId === 'string' && razorpayOrderId.startsWith('order_')) {
        const quotesSnap = await db.collection('delivery_quotes').where('razorpayOrderId', '==', razorpayOrderId).limit(1).get();
        if (!quotesSnap.empty) {
          const quoteDoc = quotesSnap.docs[0];
          const unavailableOrExpired = quoteDoc.get('status') === 'available' &&
            quoteDoc.get('expiresAt')?.toMillis &&
            quoteDoc.get('expiresAt').toMillis() <= Date.now();
          await quoteDoc.ref.update({
            webhookCaptured: true,
            ...(typeof paymentId === 'string' ? {webhookPaymentId: paymentId} : {}),
            ...(unavailableOrExpired ? {reconciliationRequired: true, reconciliationReason: 'webhook_captured_after_expiry'} : {}),
            updatedAt: FieldValue.serverTimestamp(),
          });
        }
      }
    } else if (eventType === 'refund.processed') {
      const refundEntity = payload?.payload?.refund?.entity;
      const paymentId = refundEntity?.payment_id;
      const refundId = refundEntity?.id;
      if (typeof paymentId === 'string' && paymentId.startsWith('pay_')) {
        const ordersSnap = await db.collection('orders').where('razorpayPaymentId', '==', paymentId).limit(1).get();
        if (!ordersSnap.empty) {
          await ordersSnap.docs[0].ref.update({
            paymentStatus: 'test_refunded',
            ...(typeof refundId === 'string' ? {razorpayRefundId: refundId} : {}),
            refundStatus: 'processed',
            updatedAt: FieldValue.serverTimestamp(),
          });
        }
      }
    }
  } catch (err) {
    console.error('Webhook processing error', {eventId, eventType, message: err?.message || 'unknown_error'});
  }

  res.status(200).json({received: true});
});

// Idempotent expiry jobs: no payments or orders are created for an unsuccessful group.
exports.expirePendingGroups = onSchedule({region: REGION, schedule: 'every 1 minutes'}, async () => {
  const nowMillis = Date.now();
  const now = Timestamp.fromMillis(nowMillis);
  const offers = await db.collection('group_offers').where('status', '==', 'open').where('deadline', '<=', now).limit(100).get();
  const failures = await processExpiryBatch(offers.docs, (ref) => expireOffer(db, ref, nowMillis));
  const drafts = await db.collectionGroup('group_checkout_drafts').where('status', '==', 'awaiting_checkout').where('checkoutDeadline', '<=', now).limit(100).get();
  failures.push(...await processExpiryBatch(drafts.docs, (ref) => expireDraft(db, ref, nowMillis)));
  for (const failure of failures) {
    console.error('Expiry processing failed', {path: failure.path, message: failure.error.message});
    await markExpiryFailure(db, db.doc(failure.path), 5, failure.error.message).catch(() => {});
  }
  try {
    await cleanupExpiredQuotes(db, nowMillis, 100);
  } catch (err) {
    console.error('Expired quote cleanup failed', {message: err?.message || 'unknown_error'});
  }
  if (failures.length) throw new Error(`${failures.length} expiry records require retry or review.`);
});

// Fulfillment exports (picker, rider, reviews).
exports.applyForRider = fulfillment.applyForRider;
exports.setRiderAvailability = fulfillment.setRiderAvailability;
exports.updateRiderLocation = fulfillment.updateRiderLocation;
exports.pickerOrderAction = fulfillment.pickerOrderAction;
exports.riderAcceptDelivery = fulfillment.riderAcceptDelivery;
exports.riderUpdateDelivery = fulfillment.riderUpdateDelivery;
exports.submitOrderReview = fulfillment.submitOrderReview;

// Admin, staff, store settings, support, and refund exports.
exports.getMyRoleSummary = adminOps.getMyRoleSummary;
exports.reviewRiderApplication = adminOps.reviewRiderApplication;
exports.setStaffRole = adminOps.setStaffRole;
exports.updatePlatformConfig = adminOps.updatePlatformConfig;
exports.upsertCoupon = adminOps.upsertCoupon;
exports.adminSetProductStatus = adminOps.adminSetProductStatus;
exports.cancelMerchantGroupOffer = adminOps.cancelMerchantGroupOffer;
exports.updateMerchantStoreSettings = adminOps.updateMerchantStoreSettings;
exports.adjustMerchantProductStock = adminOps.adjustMerchantProductStock;
exports.replySupportTicket = adminOps.replySupportTicket;
exports.updateSupportTicketStatus = adminOps.updateSupportTicketStatus;
exports.issueSupportCredit = adminOps.issueSupportCredit;
exports.processAccountDeletion = adminOps.processAccountDeletion;
exports.adminProcessRefund = adminOps.adminProcessRefund;
exports.getAdminOverview = adminOps.getAdminOverview;
