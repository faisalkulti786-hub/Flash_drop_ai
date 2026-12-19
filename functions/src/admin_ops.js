'use strict';

const {randomBytes} = require('node:crypto');
const {getAuth} = require('firebase-admin/auth');
const {
  documentId,
  uid,
  safeInt,
  requiredText,
  optionalText,
  notify,
  getRoleFlags,
  requireAdmin,
  requireSupportOrAdmin,
  requireApprovedMerchant,
  writeAuditLog,
} = require('./rbac');
const {sanitizePlatformConfig} = require('./pricing');
const {gatewayFromEnvironment} = require('./razorpay_gateway');

const COUPON_CODE_RE = /^[A-Z0-9_-]{3,24}$/;
const RIDER_DECISIONS = ['approved', 'rejected', 'suspended'];
const STAFF_ROLES = ['picker', 'support', 'admin'];
const TICKET_STATUSES = ['open', 'in_progress', 'escalated', 'closed'];
const PRODUCT_STATUSES = ['active', 'paused'];
const CARE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const MAX_EXPIRY_MS = 4102444800000; // 2100-01-01T00:00:00Z

function generateCareCode() {
  const bytes = randomBytes(6);
  let suffix = '';
  for (let i = 0; i < 6; i++) {
    suffix += CARE_ALPHABET[bytes[i] % CARE_ALPHABET.length];
  }
  return `CARE${suffix}`;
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

async function countQuery(query) {
  try {
    const snap = await query.count().get();
    return snap.data().count;
  } catch (_) {
    const snap = await query.get();
    return snap.size;
  }
}

async function clearUserSubcollection(userDocRef, name, limit = 100) {
  const snap = await userDocRef.collection(name).limit(limit).get();
  if (snap.empty) return 0;
  const batch = userDocRef.firestore.batch();
  for (const doc of snap.docs) {
    batch.delete(doc.ref);
  }
  await batch.commit();
  return snap.size;
}

function createAdminOpsHandlers({
  db,
  REGION,
  onCall,
  HttpsError,
  FieldValue,
  Timestamp,
  getAuthImpl = getAuth,
  gatewayFromEnvImpl = gatewayFromEnvironment,
}) {
  const getMyRoleSummary = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    return getRoleFlags(db, userId);
  });

  const reviewRiderApplication = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const riderId = documentId(request.data?.riderId);
    const decision = request.data?.decision;
    if (!RIDER_DECISIONS.includes(decision)) {
      throw new HttpsError('invalid-argument', 'Invalid decision.');
    }
    const reason = optionalText(request.data?.reason, 300, 'reason');
    if (adminId === riderId) {
      throw new HttpsError('permission-denied', 'You cannot review your own rider application.');
    }

    const riderRef = db.collection('rider_accounts').doc(riderId);
    await db.runTransaction(async (tx) => {
      const [adminSnap, riderSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(adminId)),
        tx.get(riderRef),
      ]);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      if (!riderSnap.exists) {
        throw new HttpsError('not-found', 'Rider application not found.');
      }
      const current = riderSnap.get('status');
      if (current === decision) return;
      const allowed = (current === 'pending' && ['approved', 'rejected'].includes(decision)) ||
        (current === 'approved' && decision === 'suspended') ||
        (current === 'suspended' && ['approved', 'rejected'].includes(decision));
      if (!allowed) {
        throw new HttpsError('failed-precondition', `Cannot transition rider from ${current} to ${decision}.`);
      }
      tx.update(riderRef, {
        status: decision,
        reviewedBy: adminId,
        reviewedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
        ...(reason ? {reviewReason: reason} : {}),
        ...(decision !== 'approved' ? {online: false, isOnline: false} : {}),
      });
      const titles = {
        approved: 'Rider account approved',
        rejected: 'Rider application rejected',
        suspended: 'Rider account suspended',
      };
      const bodies = {
        approved: 'You can now go online and accept delivery offers.',
        rejected: reason || 'Your rider application was not approved at this time.',
        suspended: reason || 'Your rider account has been temporarily suspended.',
      };
      notify(tx, db, riderId, `rider_${riderId}_${decision}`, titles[decision], bodies[decision], {
        category: 'account',
        overwrite: true,
      });
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'review_rider_application',
        targetType: 'rider_account',
        targetId: riderId,
        details: {fromStatus: current, decision, reason},
      });
    });
    return {status: decision};
  });

  const setStaffRole = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const targetUid = documentId(request.data?.targetUid);
    const role = request.data?.role;
    const enabled = request.data?.enabled;
    if (!STAFF_ROLES.includes(role) || typeof enabled !== 'boolean') {
      throw new HttpsError('invalid-argument', 'Provide a valid staff role and enabled state.');
    }
    if (role === 'admin' && !enabled && targetUid === adminId) {
      throw new HttpsError('failed-precondition', 'You cannot revoke your own administrator access.');
    }
    const merchantId = role === 'picker' && enabled
      ? documentId(request.data?.merchantId)
      : (request.data?.merchantId ? documentId(request.data.merchantId) : null);
    const displayName = optionalText(request.data?.displayName, 100, 'display name');

    const collectionMap = {
      picker: 'picker_accounts',
      support: 'support_accounts',
      admin: 'admin_accounts',
    };
    const targetRef = db.collection(collectionMap[role]).doc(targetUid);
    const nextStatus = enabled ? 'active' : 'revoked';

    await db.runTransaction(async (tx) => {
      const reads = [tx.get(db.collection('admin_accounts').doc(adminId)), tx.get(targetRef)];
      if (role === 'picker' && enabled && merchantId) {
        reads.push(tx.get(db.collection('merchant_accounts').doc(merchantId)));
      }
      const [adminSnap, targetSnap, merchantSnap] = await Promise.all(reads);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      if (role === 'picker' && enabled) {
        if (!merchantSnap || !merchantSnap.exists || merchantSnap.get('status') !== 'approved') {
          throw new HttpsError('failed-precondition', 'Assign pickers to an approved merchant.');
        }
      }
      const existingData = targetSnap.exists ? targetSnap.data() : {};
      tx.set(
        targetRef,
        {
          ...existingData,
          status: nextStatus,
          ...(role === 'picker' && merchantId ? {merchantId} : {}),
          ...(displayName ? {displayName} : {}),
          updatedBy: adminId,
          updatedAt: FieldValue.serverTimestamp(),
        },
        {merge: true},
      );
      notify(
        tx,
        db,
        targetUid,
        `staff_${role}_${nextStatus}`,
        enabled ? `${role[0].toUpperCase()}${role.slice(1)} access enabled` : `${role[0].toUpperCase()}${role.slice(1)} access revoked`,
        enabled
          ? `Your ${role} console access is now active.`
          : `Your ${role} console access has been revoked by an administrator.`,
        {category: 'account', overwrite: true},
      );
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'set_staff_role',
        targetType: collectionMap[role],
        targetId: targetUid,
        details: {role, enabled, merchantId: role === 'picker' ? merchantId : null},
      });
    });
    return {targetUid, role, status: nextStatus};
  });

  const updatePlatformConfig = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const data = request.data && typeof request.data === 'object' ? request.data : {};
    const patch = {};

    const intFields = [
      ['defaultDeliveryFeePaise', 0, 50000],
      ['freeDeliveryThresholdPaise', 0, 10000000],
      ['handlingFeePaise', 0, 50000],
      ['smallCartThresholdPaise', 0, 10000000],
      ['smallCartFeePaise', 0, 50000],
      ['surgeFeePaise', 0, 50000],
      ['basePrepMinutes', 1, 45],
    ];
    for (const [field, min, max] of intFields) {
      if (data[field] !== undefined) {
        patch[field] = safeInt(data[field], min, max, field);
      }
    }
    if (data.surgeReason !== undefined) {
      patch.surgeReason = optionalText(data.surgeReason, 120, 'surgeReason');
    }
    if (data.bannerMessage !== undefined) {
      patch.bannerMessage = optionalText(data.bannerMessage, 200, 'bannerMessage');
    }

    const configRef = db.collection('platform_config').doc('default');
    return db.runTransaction(async (tx) => {
      const [adminSnap, configSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(adminId)),
        tx.get(configRef),
      ]);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      const merged = sanitizePlatformConfig({
        ...(configSnap.exists ? configSnap.data() : {}),
        ...patch,
      });
      tx.set(configRef, {
        ...merged,
        updatedBy: adminId,
        updatedAt: FieldValue.serverTimestamp(),
      });
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'update_platform_config',
        targetType: 'platform_config',
        targetId: 'default',
        details: patch,
      });
      return merged;
    });
  });

  const upsertCoupon = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const rawCode = typeof request.data?.code === 'string' ? request.data.code.trim().toUpperCase() : '';
    if (!COUPON_CODE_RE.test(rawCode)) {
      throw new HttpsError('invalid-argument', 'Coupon code must be 3-24 uppercase letters, numbers, _ or -.');
    }
    const type = request.data?.type;
    if (!['flat', 'percent', 'free_delivery'].includes(type)) {
      throw new HttpsError('invalid-argument', 'Invalid coupon type.');
    }
    let value = 0;
    if (type === 'flat') {
      value = safeInt(request.data?.value, 1, 10000000, 'coupon value');
    } else if (type === 'percent') {
      const v = request.data?.value;
      if (typeof v !== 'number' || !Number.isFinite(v) || v <= 0 || v > 100) {
        throw new HttpsError('invalid-argument', 'Percent value must be between 0 and 100.');
      }
      value = v;
    }
    const minOrderPaise = safeInt(request.data?.minOrderPaise ?? 0, 0, 10000000, 'minimum order value');
    const maxDiscountPaise = request.data?.maxDiscountPaise !== undefined && request.data?.maxDiscountPaise !== null
      ? safeInt(request.data.maxDiscountPaise, 1, 10000000, 'maximum discount')
      : null;
    const usageLimit = request.data?.usageLimit !== undefined && request.data?.usageLimit !== null
      ? safeInt(request.data.usageLimit, 1, 1000000, 'usage limit')
      : null;
    const expiresAtMillis = request.data?.expiresAtMillis !== undefined && request.data?.expiresAtMillis !== null
      ? safeInt(request.data.expiresAtMillis, 1, MAX_EXPIRY_MS, 'expiry timestamp')
      : null;
    const active = request.data?.active;
    if (typeof active !== 'boolean') {
      throw new HttpsError('invalid-argument', 'Provide coupon active state.');
    }
    const description = optionalText(request.data?.description, 200, 'description');

    const couponRef = db.collection('coupons').doc(rawCode);
    await db.runTransaction(async (tx) => {
      const [adminSnap, existingSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(adminId)),
        tx.get(couponRef),
      ]);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      const existingData = existingSnap.exists ? existingSnap.data() : {};
      tx.set(couponRef, {
        code: rawCode,
        type,
        value,
        minOrderPaise,
        maxDiscountPaise,
        usageLimit,
        usedCount: Number.isSafeInteger(existingData.usedCount) && existingData.usedCount >= 0
          ? existingData.usedCount
          : 0,
        expiresAtMillis,
        expiresAt: expiresAtMillis ? Timestamp.fromMillis(expiresAtMillis) : null,
        active,
        description,
        ...(typeof existingData.assignedUserId === 'string' ? {assignedUserId: existingData.assignedUserId} : {}),
        createdAt: existingData.createdAt || FieldValue.serverTimestamp(),
        updatedBy: adminId,
        updatedAt: FieldValue.serverTimestamp(),
      });
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'upsert_coupon',
        targetType: 'coupon',
        targetId: rawCode,
        details: {type, value, minOrderPaise, active},
      });
    });
    return {code: rawCode, active};
  });

  const adminSetProductStatus = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const productId = documentId(request.data?.productId);
    const status = request.data?.status;
    if (!PRODUCT_STATUSES.includes(status)) {
      throw new HttpsError('invalid-argument', 'Invalid product status.');
    }
    const reason = optionalText(request.data?.reason, 300, 'reason');
    const productRef = db.collection('products').doc(productId);

    await db.runTransaction(async (tx) => {
      const [adminSnap, productSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(adminId)),
        tx.get(productRef),
      ]);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      if (!productSnap.exists) {
        throw new HttpsError('not-found', 'Product not found.');
      }
      tx.update(productRef, {
        status,
        ...(reason ? {statusReason: reason} : {}),
        updatedAt: FieldValue.serverTimestamp(),
      });
      const merchantId = productSnap.get('merchantId');
      if (typeof merchantId === 'string' && merchantId.length > 0) {
        notify(
          tx,
          db,
          merchantId,
          `product_${productId}_admin_${status}`,
          status === 'paused' ? 'Product paused by admin' : 'Product reactivated by admin',
          reason || `${productSnap.get('name') || 'Your product'} is now ${status}.`,
          {category: 'catalogue', overwrite: true},
        );
      }
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'admin_set_product_status',
        targetType: 'product',
        targetId: productId,
        details: {status, reason},
      });
    });
    return {productId, status};
  });

  const cancelMerchantGroupOffer = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const offerId = documentId(request.data?.offerId);
    const reason = optionalText(request.data?.reason, 300, 'reason');
    const offerRef = db.collection('group_offers').doc(offerId);

    return db.runTransaction(async (tx) => {
      const [adminSnap, merchantSnap, offerSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(userId)),
        tx.get(db.collection('merchant_accounts').doc(userId)),
        tx.get(offerRef),
      ]);
      if (!offerSnap.exists) {
        throw new HttpsError('not-found', 'Offer not found.');
      }
      const offer = offerSnap.data();
      const isAdmin = adminSnap.exists && adminSnap.get('status') === 'active';
      const isOwner = merchantSnap.exists &&
        merchantSnap.get('status') === 'approved' &&
        offer.merchantId === userId;
      if (!isAdmin && !isOwner) {
        throw new HttpsError('permission-denied', 'Offer unavailable.');
      }
      if (offer.status === 'cancelled') {
        return {status: 'cancelled', notifiedCount: 0};
      }
      if (offer.status !== 'open') {
        throw new HttpsError('failed-precondition', 'Only open group offers can be cancelled.');
      }
      const productRef = db.collection('products').doc(offer.productId);
      // Perform all remaining reads BEFORE writes.
      const [productSnap, membersSnap] = await Promise.all([
        tx.get(productRef),
        tx.get(offerRef.collection('members')),
      ]);
      const reservedStock = productSnap.exists ? productSnap.get('reservedStock') : undefined;
      const availableStock = productSnap.exists ? productSnap.get('availableStock') : undefined;
      if (
        !productSnap.exists ||
        !Number.isInteger(offer.target) ||
        offer.target < 2 ||
        !Number.isInteger(reservedStock) ||
        reservedStock < offer.target ||
        !Number.isInteger(availableStock) ||
        availableStock < 0
      ) {
        throw new HttpsError('failed-precondition', 'Reserved stock requires review.');
      }
      tx.update(offerRef, {
        status: 'cancelled',
        cancelledBy: userId,
        cancelledReason: reason,
        cancelledAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(productRef, {
        availableStock: FieldValue.increment(offer.target),
        reservedStock: FieldValue.increment(-offer.target),
        updatedAt: FieldValue.serverTimestamp(),
      });
      for (const member of membersSnap.docs) {
        notify(
          tx,
          db,
          member.id,
          `group_${offerId}_cancelled`,
          'Group offer cancelled',
          reason || `The group offer for ${offer.productName || 'this item'} was cancelled.`,
          {offerId, category: 'group', overwrite: true},
        );
      }
      writeAuditLog(tx, db, {
        actorId: userId,
        actorRole: isAdmin ? 'admin' : 'merchant',
        action: 'cancel_group_offer',
        targetType: 'group_offer',
        targetId: offerId,
        details: {reason, releasedStock: offer.target, memberCount: membersSnap.size},
      });
      return {status: 'cancelled', notifiedCount: membersSnap.size};
    });
  });

  const updateMerchantStoreSettings = onCall({region: REGION}, async (request) => {
    const merchantId = uid(request);
    const data = request.data && typeof request.data === 'object' ? request.data : {};
    const patch = {};

    if (data.storeName !== undefined) {
      patch.storeName = requiredText(data.storeName, 2, 100, 'store name');
    }
    if (data.isOpen !== undefined) {
      if (typeof data.isOpen !== 'boolean') {
        throw new HttpsError('invalid-argument', 'Provide a valid store open flag.');
      }
      patch.isOpen = data.isOpen;
    }
    if (data.prepTimeMinutes !== undefined) {
      patch.prepTimeMinutes = safeInt(data.prepTimeMinutes, 1, 45, 'prep time');
    }
    if (data.baseDeliveryFeePaise !== undefined) {
      patch.baseDeliveryFeePaise = safeInt(data.baseDeliveryFeePaise, 0, 50000, 'delivery fee');
    }
    if (data.freeDeliveryAbovePaise !== undefined) {
      patch.freeDeliveryAbovePaise = safeInt(data.freeDeliveryAbovePaise, 0, 10000000, 'free delivery threshold');
    }
    if (data.handlingFeePaise !== undefined) {
      patch.handlingFeePaise = safeInt(data.handlingFeePaise, 0, 50000, 'handling fee');
    }
    if (data.serviceRadiusKm !== undefined) {
      const r = data.serviceRadiusKm;
      if (typeof r !== 'number' || !Number.isFinite(r) || r < 0.5 || r > 50) {
        throw new HttpsError('invalid-argument', 'Service radius must be between 0.5 and 50 km.');
      }
      patch.serviceRadiusKm = Math.round(r * 100) / 100;
    }
    const hasLat = data.latitude !== undefined;
    const hasLng = data.longitude !== undefined;
    if (hasLat !== hasLng || (hasLat && !validLatLng(data.latitude, data.longitude))) {
      throw new HttpsError('invalid-argument', 'Provide valid latitude and longitude together.');
    }
    if (hasLat) {
      patch.latitude = data.latitude;
      patch.longitude = data.longitude;
    }
    if (data.openingHours !== undefined) {
      patch.openingHours = optionalText(data.openingHours, 120, 'opening hours');
    }

    const merchantRef = db.collection('merchant_accounts').doc(merchantId);
    const storeDirRef = db.collection('store_directory').doc(merchantId);

    return db.runTransaction(async (tx) => {
      const [merchantData, storeDirSnap] = await Promise.all([
        requireApprovedMerchant(tx, db, merchantId),
        tx.get(storeDirRef),
      ]);
      const basePublic = storeDirSnap.exists ? storeDirSnap.data() : {};
      const publicDoc = {
        merchantId,
        status: 'approved',
        storeName: patch.storeName ?? merchantData.storeName ?? basePublic.storeName ?? 'Partner Store',
        isOpen: patch.isOpen ?? merchantData.isOpen ?? basePublic.isOpen ?? true,
        prepTimeMinutes: patch.prepTimeMinutes ?? merchantData.prepTimeMinutes ?? basePublic.prepTimeMinutes ?? 8,
        baseDeliveryFeePaise: patch.baseDeliveryFeePaise ?? merchantData.baseDeliveryFeePaise ?? basePublic.baseDeliveryFeePaise ?? null,
        freeDeliveryAbovePaise: patch.freeDeliveryAbovePaise ?? merchantData.freeDeliveryAbovePaise ?? basePublic.freeDeliveryAbovePaise ?? null,
        handlingFeePaise: patch.handlingFeePaise ?? merchantData.handlingFeePaise ?? basePublic.handlingFeePaise ?? null,
        serviceRadiusKm: patch.serviceRadiusKm ?? merchantData.serviceRadiusKm ?? basePublic.serviceRadiusKm ?? 8,
        openingHours: patch.openingHours ?? merchantData.openingHours ?? basePublic.openingHours ?? '',
        ...(patch.latitude !== undefined
          ? {latitude: patch.latitude, longitude: patch.longitude}
          : (validLatLng(merchantData.latitude, merchantData.longitude)
            ? {latitude: merchantData.latitude, longitude: merchantData.longitude}
            : (validLatLng(basePublic.latitude, basePublic.longitude)
              ? {latitude: basePublic.latitude, longitude: basePublic.longitude}
              : {}))),
        updatedAt: FieldValue.serverTimestamp(),
      };
      tx.update(merchantRef, {...patch, updatedAt: FieldValue.serverTimestamp()});
      tx.set(storeDirRef, publicDoc, {merge: true});
      return {updated: true, settings: publicDoc};
    });
  });

  const adjustMerchantProductStock = onCall({region: REGION}, async (request) => {
    const merchantId = uid(request);
    const productId = documentId(request.data?.productId);
    const delta = safeInt(request.data?.delta, -1000, 1000, 'stock adjustment');
    if (delta === 0) {
      throw new HttpsError('invalid-argument', 'Stock adjustment cannot be zero.');
    }
    const productRef = db.collection('products').doc(productId);
    return db.runTransaction(async (tx) => {
      const [merchantSnap, productSnap] = await Promise.all([
        tx.get(db.collection('merchant_accounts').doc(merchantId)),
        tx.get(productRef),
      ]);
      if (!merchantSnap.exists || merchantSnap.get('status') !== 'approved') {
        throw new HttpsError('permission-denied', 'Merchant approval is required.');
      }
      if (!productSnap.exists || productSnap.get('merchantId') !== merchantId) {
        throw new HttpsError('permission-denied', 'This product does not belong to you.');
      }
      const currentStock = productSnap.get('availableStock');
      if (!Number.isInteger(currentStock)) {
        throw new HttpsError('failed-precondition', 'Product stock requires review.');
      }
      const nextStock = currentStock + delta;
      if (nextStock < 0 || nextStock > 100000) {
        throw new HttpsError('failed-precondition', 'Resulting stock must be between 0 and 100000.');
      }
      tx.update(productRef, {
        availableStock: nextStock,
        updatedAt: FieldValue.serverTimestamp(),
      });
      return {productId, availableStock: nextStock};
    });
  });

  const replySupportTicket = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const ticketId = documentId(request.data?.ticketId);
    const message = requiredText(request.data?.message, 2, 1000, 'message');
    const ticketRef = db.collection('support_tickets').doc(ticketId);
    const msgRef = ticketRef.collection('messages').doc();

    return db.runTransaction(async (tx) => {
      const [adminSnap, supportSnap, ticketSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(userId)),
        tx.get(db.collection('support_accounts').doc(userId)),
        tx.get(ticketRef),
      ]);
      if (!ticketSnap.exists) {
        throw new HttpsError('not-found', 'Ticket unavailable.');
      }
      const ticketData = ticketSnap.data();
      const isAdmin = adminSnap.exists && adminSnap.get('status') === 'active';
      const isSupport = supportSnap.exists && supportSnap.get('status') === 'active';
      const isOwner = ticketData.userId === userId;
      if (!isAdmin && !isSupport && !isOwner) {
        throw new HttpsError('permission-denied', 'Ticket unavailable.');
      }
      const senderRole = isAdmin ? 'admin' : isSupport ? 'support' : 'customer';
      const isStaff = isAdmin || isSupport;
      const nextStatus = isStaff && ticketData.status === 'open' ? 'in_progress' : ticketData.status;

      tx.create(msgRef, {
        senderId: userId,
        senderRole,
        message,
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.update(ticketRef, {
        status: nextStatus,
        lastMessageAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      if (isStaff && !isOwner) {
        notify(
          tx,
          db,
          ticketData.userId,
          `support_${ticketId}_reply_${msgRef.id}`,
          'New support reply',
          message.slice(0, 140),
          {ticketId, category: 'support', overwrite: true},
        );
      }
      return {ticketId, messageId: msgRef.id, status: nextStatus};
    });
  });

  const updateSupportTicketStatus = onCall({region: REGION}, async (request) => {
    const actorId = uid(request);
    const ticketId = documentId(request.data?.ticketId);
    const status = request.data?.status;
    if (!TICKET_STATUSES.includes(status)) {
      throw new HttpsError('invalid-argument', 'Invalid ticket status.');
    }
    const note = optionalText(request.data?.note, 300, 'note');
    const ticketRef = db.collection('support_tickets').doc(ticketId);

    return db.runTransaction(async (tx) => {
      const [actorRole, ticketSnap] = await Promise.all([
        requireSupportOrAdmin(tx, db, actorId),
        tx.get(ticketRef),
      ]);
      if (!ticketSnap.exists) {
        throw new HttpsError('not-found', 'Ticket unavailable.');
      }
      const ticketData = ticketSnap.data();
      tx.update(ticketRef, {
        status,
        ...(note ? {statusNote: note} : {}),
        ...(status === 'closed' ? {closedBy: actorId, closedByRole: actorRole, closedAt: FieldValue.serverTimestamp()} : {}),
        updatedAt: FieldValue.serverTimestamp(),
      });
      notify(
        tx,
        db,
        ticketData.userId,
        `support_${ticketId}_status_${status}`,
        `Support request ${status.replace('_', ' ')}`,
        note || `Your support request status is now ${status.replace('_', ' ')}.`,
        {ticketId, category: 'support', overwrite: true},
      );
      writeAuditLog(tx, db, {
        actorId,
        actorRole,
        action: 'update_support_ticket_status',
        targetType: 'support_ticket',
        targetId: ticketId,
        details: {fromStatus: ticketData.status, status, note},
      });
      return {ticketId, status};
    });
  });

  const issueSupportCredit = onCall({region: REGION}, async (request) => {
    const actorId = uid(request);
    const ticketId = documentId(request.data?.ticketId);
    const targetUserId = documentId(request.data?.userId);
    const amountPaise = safeInt(request.data?.amountPaise, 100, 20000, 'credit amount');
    const reason = requiredText(request.data?.reason, 3, 300, 'reason');

    const ticketRef = db.collection('support_tickets').doc(ticketId);
    const code = generateCareCode();
    const couponRef = db.collection('coupons').doc(code);

    return db.runTransaction(async (tx) => {
      const [actorRole, ticketSnap, existingCoupon] = await Promise.all([
        requireSupportOrAdmin(tx, db, actorId),
        tx.get(ticketRef),
        tx.get(couponRef),
      ]);
      if (!ticketSnap.exists) {
        throw new HttpsError('not-found', 'Ticket unavailable.');
      }
      if (ticketSnap.get('userId') !== targetUserId) {
        throw new HttpsError('invalid-argument', 'Target user does not match this support ticket.');
      }
      if (existingCoupon.exists) {
        throw new HttpsError('aborted', 'Please retry issuing support credit.');
      }
      tx.create(couponRef, {
        code,
        type: 'flat',
        value: amountPaise,
        minOrderPaise: 0,
        maxDiscountPaise: amountPaise,
        usageLimit: 1,
        usedCount: 0,
        assignedUserId: targetUserId,
        active: true,
        description: reason.slice(0, 200),
        sourceTicketId: ticketId,
        issuedBy: actorId,
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      notify(
        tx,
        db,
        targetUserId,
        `support_credit_${code}`,
        'Support credit issued',
        `Use code ${code} for Rs ${(amountPaise / 100).toFixed(0)} off your next order.`,
        {ticketId, category: 'support', overwrite: true},
      );
      writeAuditLog(tx, db, {
        actorId,
        actorRole,
        action: 'issue_support_credit',
        targetType: 'coupon',
        targetId: code,
        details: {ticketId, userId: targetUserId, amountPaise, reason},
      });
      return {code, amountPaise, userId: targetUserId};
    });
  });

  const processAccountDeletion = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const targetUserId = documentId(request.data?.userId);
    const decision = request.data?.decision;
    if (!['completed', 'rejected'].includes(decision)) {
      throw new HttpsError('invalid-argument', 'Invalid deletion decision.');
    }
    const note = optionalText(request.data?.note, 300, 'note');
    if (decision === 'completed' && targetUserId === adminId) {
      throw new HttpsError('failed-precondition', 'You cannot process deletion for your own admin account.');
    }

    await requireAdmin(null, db, adminId);
    const reqRef = db.collection('deletion_requests').doc(targetUserId);
    const reqSnap = await reqRef.get();
    if (!reqSnap.exists) {
      throw new HttpsError('not-found', 'Deletion request not found.');
    }
    if (reqSnap.get('status') === decision) {
      return {status: decision, cancelledOrders: 0};
    }

    if (decision === 'rejected') {
      await db.runTransaction(async (tx) => {
        const [adminSnap, freshReq] = await Promise.all([
          tx.get(db.collection('admin_accounts').doc(adminId)),
          tx.get(reqRef),
        ]);
        if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
          throw new HttpsError('permission-denied', 'Administrator approval is required.');
        }
        if (!freshReq.exists) throw new HttpsError('not-found', 'Deletion request not found.');
        tx.update(reqRef, {
          status: 'rejected',
          processedBy: adminId,
          processedAt: FieldValue.serverTimestamp(),
          ...(note ? {note} : {}),
        });
        notify(
          tx,
          db,
          targetUserId,
          `deletion_${targetUserId}_rejected`,
          'Account deletion request declined',
          note || 'Contact support if you need help closing your account.',
          {category: 'account', overwrite: true},
        );
        writeAuditLog(tx, db, {
          actorId: adminId,
          actorRole: 'admin',
          action: 'process_account_deletion',
          targetType: 'deletion_request',
          targetId: targetUserId,
          details: {decision, note},
        });
      });
      return {status: 'rejected', cancelledOrders: 0};
    }

    // Completed: anonymize profile, clear customer subcollections, cancel pending COD/demo orders.
    const profileRef = db.collection('customer_profiles').doc(targetUserId);
    const profileSnap = await profileRef.get();
    if (profileSnap.exists) {
      await profileRef.set({
        name: 'Deleted User',
        phone: '0000000000',
        address: '',
        instructions: '',
        anonymized: true,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    await Promise.all([
      clearUserSubcollection(profileRef, 'addresses', 100),
      clearUserSubcollection(profileRef, 'favorites', 100),
      clearUserSubcollection(profileRef, 'restock_alerts', 100),
    ]);

    const pendingOrdersSnap = await db
      .collection('orders')
      .where('customerId', '==', targetUserId)
      .where('status', '==', 'pending_merchant')
      .limit(50)
      .get();

    let cancelledOrders = 0;
    for (const orderDoc of pendingOrdersSnap.docs) {
      const pm = orderDoc.get('paymentMethod');
      const ps = orderDoc.get('paymentStatus');
      if (!['cash_on_delivery', 'demo_online'].includes(pm) || !['uncollected', 'simulated_paid'].includes(ps)) {
        continue;
      }
      await db.runTransaction(async (tx) => {
        const freshOrder = await tx.get(orderDoc.ref);
        if (!freshOrder.exists || freshOrder.get('status') !== 'pending_merchant') return;
        const items = Array.isArray(freshOrder.get('items'))
          ? freshOrder.get('items')
          : [{productId: freshOrder.get('productId'), quantity: freshOrder.get('quantity')}];
        const validItems = items.filter((item) => item?.productId && Number.isInteger(item.quantity) && item.quantity > 0);
        const productRefs = validItems.map((item) => db.collection('products').doc(item.productId));
        const productSnaps = productRefs.length ? await tx.getAll(...productRefs) : [];
        for (let i = 0; i < productSnaps.length; i++) {
          if (productSnaps[i].exists) {
            tx.update(productRefs[i], {availableStock: FieldValue.increment(validItems[i].quantity)});
          }
        }
        tx.update(orderDoc.ref, {
          status: 'cancelled',
          cancelledReason: 'Account deletion processed',
          ...(pm === 'demo_online' ? {paymentStatus: 'simulated_refund'} : {}),
          updatedAt: FieldValue.serverTimestamp(),
        });
        cancelledOrders += 1;
      });
    }

    await db.runTransaction(async (tx) => {
      tx.update(reqRef, {
        status: 'completed',
        processedBy: adminId,
        processedAt: FieldValue.serverTimestamp(),
        cancelledOrders,
        ...(note ? {note} : {}),
      });
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'process_account_deletion',
        targetType: 'deletion_request',
        targetId: targetUserId,
        details: {decision: 'completed', cancelledOrders, note},
      });
    });

    try {
      await getAuthImpl().updateUser(targetUserId, {disabled: true});
    } catch (_) {
      // Non-fatal in emulator/test environments where auth user may already be removed.
    }
    return {status: 'completed', cancelledOrders};
  });

  const adminProcessRefund = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    const orderId = documentId(request.data?.orderId);
    const note = optionalText(request.data?.note, 300, 'note');
    const requestedAmount = request.data?.amountPaise;
    const orderRef = db.collection('orders').doc(orderId);

    // Phase 1: authorize and validate / lock refund intent.
    const state = await db.runTransaction(async (tx) => {
      const [adminSnap, orderSnap] = await Promise.all([
        tx.get(db.collection('admin_accounts').doc(adminId)),
        tx.get(orderRef),
      ]);
      if (!adminSnap.exists || adminSnap.get('status') !== 'active') {
        throw new HttpsError('permission-denied', 'Administrator approval is required.');
      }
      if (!orderSnap.exists) {
        throw new HttpsError('not-found', 'Order not found.');
      }
      const orderData = orderSnap.data();
      const paymentMethod = orderData.paymentMethod;
      const paymentStatus = orderData.paymentStatus;
      if (!['demo_online', 'razorpay_test'].includes(paymentMethod)) {
        throw new HttpsError('failed-precondition', 'Only online orders support refunds here.');
      }
      if (['simulated_refund', 'test_refunded', 'test_refunded_simulated'].includes(paymentStatus)) {
        return {done: true, status: orderData.status, paymentStatus, refundAmountPaise: orderData.refundAmountPaise || orderData.totalPaise};
      }
      if (orderData.refundProcessing === true) {
        throw new HttpsError('failed-precondition', 'Refund is already being processed for this order.');
      }
      const orderTotal = orderData.totalPaise;
      if (!Number.isSafeInteger(orderTotal) || orderTotal < 100) {
        throw new HttpsError('failed-precondition', 'Order total is invalid for refund.');
      }
      const amountPaise = requestedAmount !== undefined && requestedAmount !== null
        ? safeInt(requestedAmount, 100, orderTotal, 'refund amount')
        : orderTotal;

      if (paymentMethod === 'demo_online') {
        const nextStatus = orderData.status === 'refund_pending' ? 'cancelled' : orderData.status;
        tx.update(orderRef, {
          status: nextStatus,
          paymentStatus: 'simulated_refund',
          refundAmountPaise: amountPaise,
          refundNote: note,
          refundedBy: adminId,
          refundedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_refunded`,
          'Refund processed',
          `A simulated refund of Rs ${(amountPaise / 100).toFixed(0)} was completed.`,
          {orderId, category: 'order', overwrite: true},
        );
        writeAuditLog(tx, db, {
          actorId: adminId,
          actorRole: 'admin',
          action: 'admin_process_refund',
          targetType: 'order',
          targetId: orderId,
          details: {paymentMethod, paymentStatus: 'simulated_refund', amountPaise, note},
        });
        return {done: true, status: nextStatus, paymentStatus: 'simulated_refund', refundAmountPaise: amountPaise};
      }

      // razorpay_test: lock before external API call.
      if (typeof orderData.razorpayPaymentId !== 'string' || !orderData.razorpayPaymentId.startsWith('pay_')) {
        throw new HttpsError('failed-precondition', 'Razorpay payment identifier is missing.');
      }
      tx.update(orderRef, {refundProcessing: true, updatedAt: FieldValue.serverTimestamp()});
      return {
        done: false,
        customerId: orderData.customerId,
        currentStatus: orderData.status,
        paymentId: orderData.razorpayPaymentId,
        amountPaise,
      };
    });

    if (state.done) {
      return {
        status: state.status,
        paymentStatus: state.paymentStatus,
        refundAmountPaise: state.refundAmountPaise,
      };
    }

    let gateway = null;
    try {
      gateway = gatewayFromEnvImpl();
    } catch (_) {
      gateway = null;
    }

    let nextPaymentStatus;
    let refundId = null;
    let refundStatus = null;

    if (gateway) {
      try {
        const refund = await gateway.createRefund({
          paymentId: state.paymentId,
          amountPaise: state.amountPaise,
          notes: {orderId, reason: note || 'admin_refund'},
        });
        nextPaymentStatus = 'test_refunded';
        refundId = refund.id;
        refundStatus = refund.status;
      } catch (_) {
        await orderRef.update({refundProcessing: false, updatedAt: FieldValue.serverTimestamp()}).catch(() => {});
        throw new HttpsError('unavailable', 'Razorpay refund request failed; reconcile before retrying.');
      }
    } else if (process.env.FUNCTIONS_EMULATOR === 'true' && process.env.GCLOUD_PROJECT === 'demo-flashdrop') {
      nextPaymentStatus = 'test_refunded_simulated';
    } else {
      await orderRef.update({refundProcessing: false, updatedAt: FieldValue.serverTimestamp()}).catch(() => {});
      throw new HttpsError('failed-precondition', 'Razorpay test credentials are not configured.');
    }

    const nextStatus = state.currentStatus === 'refund_pending' ? 'cancelled' : state.currentStatus;
    await db.runTransaction(async (tx) => {
      tx.update(orderRef, {
        status: nextStatus,
        paymentStatus: nextPaymentStatus,
        refundProcessing: false,
        refundAmountPaise: state.amountPaise,
        refundNote: note,
        ...(refundId ? {razorpayRefundId: refundId, refundStatus} : {}),
        refundedBy: adminId,
        refundedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      notify(
        tx,
        db,
        state.customerId,
        `order_${orderId}_refunded`,
        'Refund processed',
        `A test refund of Rs ${(state.amountPaise / 100).toFixed(0)} was initiated.`,
        {orderId, category: 'order', overwrite: true},
      );
      writeAuditLog(tx, db, {
        actorId: adminId,
        actorRole: 'admin',
        action: 'admin_process_refund',
        targetType: 'order',
        targetId: orderId,
        details: {paymentMethod: 'razorpay_test', paymentStatus: nextPaymentStatus, amountPaise: state.amountPaise, refundId, note},
      });
    });

    return {
      status: nextStatus,
      paymentStatus: nextPaymentStatus,
      refundAmountPaise: state.amountPaise,
      ...(refundId ? {refundId} : {}),
    };
  });

  const getAdminOverview = onCall({region: REGION}, async (request) => {
    const adminId = uid(request);
    await requireAdmin(null, db, adminId);

    const [
      ordersSnap,
      pendingMerchants,
      approvedMerchants,
      pendingRiders,
      approvedRiders,
      openTickets,
      inProgressTickets,
      escalatedTickets,
      pendingDeletions,
      flaggedQuotes,
    ] = await Promise.all([
      db.collection('orders').limit(500).get(),
      countQuery(db.collection('merchant_accounts').where('status', '==', 'pending')),
      countQuery(db.collection('merchant_accounts').where('status', '==', 'approved')),
      countQuery(db.collection('rider_accounts').where('status', '==', 'pending')),
      countQuery(db.collection('rider_accounts').where('status', '==', 'approved')),
      countQuery(db.collection('support_tickets').where('status', '==', 'open')),
      countQuery(db.collection('support_tickets').where('status', '==', 'in_progress')),
      countQuery(db.collection('support_tickets').where('status', '==', 'escalated')),
      countQuery(db.collection('deletion_requests').where('status', '==', 'pending')),
      countQuery(db.collection('delivery_quotes').where('reconciliationRequired', '==', true)),
    ]);

    const ordersByStatus = {};
    let totalGmvPaise = 0;
    let refundPendingOrders = 0;
    for (const doc of ordersSnap.docs) {
      const status = typeof doc.get('status') === 'string' ? doc.get('status') : 'unknown';
      ordersByStatus[status] = (ordersByStatus[status] || 0) + 1;
      if (status === 'refund_pending' || doc.get('paymentStatus') === 'refund_pending') {
        refundPendingOrders += 1;
      }
      if (!['cancelled', 'rejected', 'refund_pending'].includes(status)) {
        const total = doc.get('totalPaise');
        if (Number.isSafeInteger(total) && total > 0) totalGmvPaise += total;
      }
    }

    return {
      totalOrders: ordersSnap.size,
      ordersByStatus,
      totalGmvPaise,
      pendingMerchants,
      approvedMerchants,
      pendingRiders,
      approvedRiders,
      openTickets: openTickets + inProgressTickets + escalatedTickets,
      pendingDeletions,
      refundPendingOrders,
      flaggedQuotes,
    };
  });

  return {
    getMyRoleSummary,
    reviewRiderApplication,
    setStaffRole,
    updatePlatformConfig,
    upsertCoupon,
    adminSetProductStatus,
    cancelMerchantGroupOffer,
    updateMerchantStoreSettings,
    adjustMerchantProductStock,
    replySupportTicket,
    updateSupportTicketStatus,
    issueSupportCredit,
    processAccountDeletion,
    adminProcessRefund,
    getAdminOverview,
  };
}

module.exports = {
  createAdminOpsHandlers,
  generateCareCode,
};
