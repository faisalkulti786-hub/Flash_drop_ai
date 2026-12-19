'use strict';

const {
  documentId,
  uid,
  safeInt,
  requiredText,
  optionalText,
  normalizePhone,
  notify,
  generateNumericCode,
  hashCodeValue,
  verifyCodeValue,
  requireApprovedRider,
} = require('./rbac');

const VEHICLE_TYPES = ['bike', 'scooter', 'bicycle', 'ev'];
const PICKER_ACTIONS = ['start_pick', 'toggle_item', 'flag_substitution', 'complete_pack'];
const RIDER_ACTIONS = ['picked_up', 'out_for_delivery', 'delivered', 'failed_delivery'];
const BAG_CODE_RE = /^[A-Za-z0-9_-]{1,32}$/;
const FOUR_DIGIT_CODE_RE = /^\d{4}$/;
const VEHICLE_NUMBER_RE = /^[A-Z0-9 -]{2,24}$/;
const DEFAULT_RIDER_FEE_PAISE = 3500;
const MIN_RIDER_PAYOUT_PAISE = 2500;
const MAX_SUBSTITUTION_NOTES = 20;

function nonNegSafeInt(value, fallback = 0) {
  return Number.isSafeInteger(value) && value >= 0 ? value : fallback;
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

function sanitizeAreaHint(address) {
  if (typeof address !== 'string') return 'Nearby delivery zone';
  const parts = address
    .split(',')
    .map((part) => part.trim())
    .filter((part) => part.length > 0);
  if (parts.length < 2) return 'Nearby delivery zone';
  const candidate = parts[parts.length - 1]
    .replace(/\b\d{5,}\b/g, '')
    .replace(/\s{2,}/g, ' ')
    .trim();
  if (candidate.length < 2) return 'Nearby delivery zone';
  return candidate.slice(0, 60);
}

function countOrderItems(orderData) {
  if (Array.isArray(orderData?.items) && orderData.items.length > 0) {
    return orderData.items.reduce(
      (sum, item) => sum + (Number.isInteger(item?.quantity) && item.quantity > 0 ? item.quantity : 1),
      0,
    );
  }
  return Number.isInteger(orderData?.quantity) && orderData.quantity > 0 ? orderData.quantity : 1;
}

function collectOrderProductIds(orderData) {
  const ids = new Set();
  if (Array.isArray(orderData?.items)) {
    for (const item of orderData.items) {
      if (typeof item?.productId === 'string' && item.productId.length > 0) {
        ids.add(item.productId);
      }
    }
  }
  if (typeof orderData?.productId === 'string' && orderData.productId.length > 0) {
    ids.add(orderData.productId);
  }
  return [...ids].slice(0, 20);
}

function computeRiderPayout(orderData) {
  const feePaise = nonNegSafeInt(orderData?.deliveryFeePaise, 0);
  const basePaise = feePaise > 0 ? Math.max(MIN_RIDER_PAYOUT_PAISE, feePaise) : DEFAULT_RIDER_FEE_PAISE;
  const tipPaise = nonNegSafeInt(orderData?.tipPaise, 0);
  return {basePaise, tipPaise, payoutPaise: basePaise + tipPaise};
}

/**
 * Ensures pickup code, delivery OTP, and sanitized dispatch offer exist for an order.
 * IMPORTANT: performs tx.getAll() reads internally, so callers inside a Firestore
 * transaction MUST await this BEFORE performing any tx.set/tx.update/tx.create/tx.delete calls.
 */
async function ensureOrderHandoff(tx, db, orderId, orderData, FieldValueImpl) {
  const serverTimestamp = FieldValueImpl
    ? () => FieldValueImpl.serverTimestamp()
    : () => require('firebase-admin/firestore').FieldValue.serverTimestamp();
  const safeOrderId = documentId(orderId);
  const data = orderData && typeof orderData === 'object' ? orderData : {};
  const merchantId = typeof data.merchantId === 'string' ? data.merchantId : '';
  const customerId = typeof data.customerId === 'string' ? data.customerId : '';

  const pickupRef = db.collection('order_pickup_codes').doc(safeOrderId);
  const secretRef = db.collection('order_secrets').doc(safeOrderId);
  const dispatchRef = db.collection('delivery_dispatch').doc(safeOrderId);
  const explicitStoreName = typeof data.storeName === 'string' ? data.storeName.trim() : '';
  const needStoreDir = !explicitStoreName && merchantId.length > 0;
  const storeDirRef = needStoreDir ? db.collection('store_directory').doc(merchantId) : null;

  const refs = storeDirRef ? [pickupRef, secretRef, dispatchRef, storeDirRef] : [pickupRef, secretRef, dispatchRef];
  const snaps = await tx.getAll(...refs);
  const pickupSnap = snaps[0];
  const secretSnap = snaps[1];
  const dispatchSnap = snaps[2];
  const storeDirSnap = storeDirRef ? snaps[3] : null;

  const resolvedStoreName = explicitStoreName ||
    (storeDirSnap?.exists && typeof storeDirSnap.get('storeName') === 'string' && storeDirSnap.get('storeName').trim()
      ? storeDirSnap.get('storeName').trim()
      : 'Partner Store');

  const created = {pickupCode: false, deliveryOtp: false, dispatch: false};

  if (!pickupSnap.exists) {
    const code = generateNumericCode(4);
    tx.create(pickupRef, {
      orderId: safeOrderId,
      merchantId,
      code,
      codeHash: hashCodeValue(`pickup:${safeOrderId}`, code),
      createdAt: serverTimestamp(),
    });
    created.pickupCode = true;
  }

  if (!secretSnap.exists) {
    const deliveryOtp = generateNumericCode(4);
    tx.create(secretRef, {
      orderId: safeOrderId,
      customerId,
      deliveryOtp,
      otpHash: hashCodeValue(`delivery:${safeOrderId}`, deliveryOtp),
      createdAt: serverTimestamp(),
    });
    created.deliveryOtp = true;
  }

  if (!dispatchSnap.exists) {
    const {tipPaise, payoutPaise} = computeRiderPayout(data);
    const rawDistance = data.distanceKm ?? data.billBreakdown?.distanceKm;
    const distanceKm = typeof rawDistance === 'number' && Number.isFinite(rawDistance) && rawDistance >= 0
      ? Math.round(rawDistance * 100) / 100
      : null;
    tx.create(dispatchRef, {
      orderId: safeOrderId,
      merchantId,
      storeName: resolvedStoreName.slice(0, 100),
      itemCount: countOrderItems(data),
      distanceKm,
      payoutPaise,
      tipPaise,
      paymentMethod: typeof data.paymentMethod === 'string' ? data.paymentMethod : 'cash_on_delivery',
      areaHint: sanitizeAreaHint(data.address),
      status: 'open',
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    });
    created.dispatch = true;
  }

  return {pickupRef, secretRef, dispatchRef, created};
}

function createFulfillmentHandlers({db, REGION, onCall, HttpsError, FieldValue}) {
  const handoff = (tx, targetDb, orderId, orderData) =>
    ensureOrderHandoff(tx, targetDb, orderId, orderData, FieldValue);

  const applyForRider = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const fullName = requiredText(request.data?.fullName, 2, 100, 'full name');
    const phone = normalizePhone(request.data?.phone);
    const vehicleType = request.data?.vehicleType;
    if (!VEHICLE_TYPES.includes(vehicleType)) {
      throw new HttpsError('invalid-argument', 'Select a valid vehicle type.');
    }
    const rawVehicleNumber = typeof request.data?.vehicleNumber === 'string'
      ? request.data.vehicleNumber.trim().toUpperCase()
      : '';
    const vehicleNumber = vehicleType === 'bicycle' && rawVehicleNumber.length === 0
      ? 'BICYCLE'
      : rawVehicleNumber;
    if (!VEHICLE_NUMBER_RE.test(vehicleNumber)) {
      throw new HttpsError('invalid-argument', 'Enter a valid vehicle number.');
    }

    const riderRef = db.collection('rider_accounts').doc(userId);
    await db.runTransaction(async (tx) => {
      const existing = await tx.get(riderRef);
      if (existing.exists && existing.get('status') !== 'rejected') {
        throw new HttpsError('already-exists', 'A rider application already exists for this account.');
      }
      const prev = existing.exists ? existing.data() : {};
      tx.set(riderRef, {
        fullName,
        phone,
        vehicleType,
        vehicleNumber,
        status: 'pending',
        online: false,
        isOnline: false,
        activeOrderId: null,
        completedDeliveries: nonNegSafeInt(prev.completedDeliveries, 0),
        earningsPaise: nonNegSafeInt(prev.earningsPaise, 0),
        codCashOnHandPaise: nonNegSafeInt(prev.codCashOnHandPaise, 0),
        submittedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    });
    return {status: 'pending'};
  });

  const setRiderAvailability = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const isOnline = request.data?.isOnline;
    if (typeof isOnline !== 'boolean') {
      throw new HttpsError('invalid-argument', 'Provide a valid availability status.');
    }
    const hasLat = request.data?.latitude !== undefined && request.data?.latitude !== null;
    const hasLng = request.data?.longitude !== undefined && request.data?.longitude !== null;
    if (hasLat !== hasLng || (hasLat && !validLatLng(request.data.latitude, request.data.longitude))) {
      throw new HttpsError('invalid-argument', 'Invalid location coordinates.');
    }

    const riderRef = db.collection('rider_accounts').doc(userId);
    await db.runTransaction(async (tx) => {
      await requireApprovedRider(tx, db, userId);
      tx.update(riderRef, {
        online: isOnline,
        isOnline,
        updatedAt: FieldValue.serverTimestamp(),
        ...(hasLat
          ? {
            latitude: request.data.latitude,
            longitude: request.data.longitude,
            locationUpdatedAt: FieldValue.serverTimestamp(),
          }
          : {}),
      });
    });
    return {isOnline, online: isOnline};
  });

  const updateRiderLocation = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const latitude = request.data?.latitude;
    const longitude = request.data?.longitude;
    if (!validLatLng(latitude, longitude)) {
      throw new HttpsError('invalid-argument', 'Invalid location coordinates.');
    }
    const orderId = request.data?.orderId ? documentId(request.data.orderId) : null;
    const riderRef = db.collection('rider_accounts').doc(userId);
    const orderRef = orderId ? db.collection('orders').doc(orderId) : null;

    await db.runTransaction(async (tx) => {
      const reads = orderRef ? [tx.get(riderRef), tx.get(orderRef)] : [tx.get(riderRef)];
      const [riderSnap, orderSnap] = await Promise.all(reads);
      if (!riderSnap.exists || riderSnap.get('status') !== 'approved') {
        throw new HttpsError('permission-denied', 'Approved rider account is required.');
      }
      if (orderRef) {
        if (!orderSnap.exists || orderSnap.get('riderId') !== userId) {
          throw new HttpsError('permission-denied', 'Assigned order unavailable.');
        }
        const status = orderSnap.get('status');
        if (!['rider_assigned', 'picked_up', 'out_for_delivery'].includes(status)) {
          throw new HttpsError('failed-precondition', 'This delivery is no longer active.');
        }
      }
      tx.update(riderRef, {
        latitude,
        longitude,
        locationUpdatedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      if (orderRef) {
        tx.update(orderRef, {
          riderLocation: {
            latitude,
            longitude,
            updatedAt: FieldValue.serverTimestamp(),
          },
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
    });
    return {updated: true};
  });

  const pickerOrderAction = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const orderId = documentId(request.data?.orderId);
    const action = request.data?.action;
    if (!PICKER_ACTIONS.includes(action)) {
      throw new HttpsError('invalid-argument', 'Invalid picker action.');
    }

    const orderRef = db.collection('orders').doc(orderId);
    const pickerRef = db.collection('picker_accounts').doc(userId);
    const merchantRef = db.collection('merchant_accounts').doc(userId);
    const adminRef = db.collection('admin_accounts').doc(userId);

    return db.runTransaction(async (tx) => {
      const [orderSnap, pickerSnap, merchantSnap, adminSnap] = await Promise.all([
        tx.get(orderRef),
        tx.get(pickerRef),
        tx.get(merchantRef),
        tx.get(adminRef),
      ]);
      if (!orderSnap.exists) {
        throw new HttpsError('permission-denied', 'Order unavailable.');
      }
      const orderData = orderSnap.data();
      const orderMerchantId = orderData.merchantId;
      const isAdmin = adminSnap.exists && adminSnap.get('status') === 'active';
      const isOwnerMerchant = orderMerchantId === userId &&
        merchantSnap.exists &&
        merchantSnap.get('status') === 'approved';
      const isAssignedPicker = pickerSnap.exists &&
        pickerSnap.get('status') === 'active' &&
        pickerSnap.get('merchantId') === orderMerchantId;
      if (!isAdmin && !isOwnerMerchant && !isAssignedPicker) {
        throw new HttpsError('permission-denied', 'Order unavailable.');
      }
      const actorRole = isAssignedPicker ? 'picker' : isOwnerMerchant ? 'merchant' : 'admin';
      const status = orderData.status;

      if (action === 'start_pick') {
        if (status === 'picking') return {status: 'picking'};
        if (status !== 'accepted') {
          throw new HttpsError('failed-precondition', 'Accept this order before picking.');
        }
        tx.update(orderRef, {
          status: 'picking',
          pickerId: userId,
          pickingStartedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_picking`,
          'Order being picked',
          'Our store team is gathering and packing your items.',
          {orderId, category: 'order', overwrite: true},
        );
        return {status: 'picking'};
      }

      if (action === 'toggle_item') {
        if (!['accepted', 'picking'].includes(status)) {
          throw new HttpsError('failed-precondition', 'Items can only be toggled while picking.');
        }
        const productId = documentId(request.data?.productId);
        const packed = request.data?.packed;
        if (typeof packed !== 'boolean') {
          throw new HttpsError('invalid-argument', 'Provide a valid packed flag.');
        }
        const orderProductIds = collectOrderProductIds(orderData);
        if (!orderProductIds.includes(productId)) {
          throw new HttpsError('invalid-argument', 'Product is not part of this order.');
        }
        const existingPacked = orderData.packedItems && typeof orderData.packedItems === 'object'
          ? {...orderData.packedItems}
          : {};
        existingPacked[productId] = packed;
        tx.update(orderRef, {
          packedItems: existingPacked,
          pickerId: orderData.pickerId || userId,
          updatedAt: FieldValue.serverTimestamp(),
        });
        return {status, productId, packed};
      }

      if (action === 'flag_substitution') {
        if (!['accepted', 'picking'].includes(status)) {
          throw new HttpsError('failed-precondition', 'Substitutions can only be flagged while picking.');
        }
        const note = requiredText(request.data?.note, 3, 300, 'substitution note');
        const productId = request.data?.productId ? documentId(request.data.productId) : null;
        const existingNotes = Array.isArray(orderData.substitutionNotes) ? [...orderData.substitutionNotes] : [];
        if (existingNotes.length >= MAX_SUBSTITUTION_NOTES) {
          throw new HttpsError('failed-precondition', 'Maximum substitution notes reached for this order.');
        }
        existingNotes.push({
          productId,
          note,
          flaggedBy: userId,
          role: actorRole,
          createdAtMillis: Date.now(),
        });
        tx.update(orderRef, {
          substitutionNotes: existingNotes,
          updatedAt: FieldValue.serverTimestamp(),
        });
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_sub_${existingNotes.length}`,
          'Order item update',
          note,
          {orderId, category: 'order', overwrite: true},
        );
        return {status, count: existingNotes.length};
      }

      // complete_pack
      if (status === 'ready_for_pickup') {
        return {status: 'ready_for_pickup', bagCode: orderData.bagCode || null};
      }
      if (!['accepted', 'picking'].includes(status)) {
        throw new HttpsError('failed-precondition', 'Accept this order before completing packing.');
      }
      let bagCode;
      if (request.data?.bagCode !== undefined && request.data?.bagCode !== null && request.data?.bagCode !== '') {
        if (typeof request.data.bagCode !== 'string' || !BAG_CODE_RE.test(request.data.bagCode.trim())) {
          throw new HttpsError('invalid-argument', 'Invalid bag code.');
        }
        bagCode = request.data.bagCode.trim().toUpperCase();
      } else {
        bagCode = `BAG-${generateNumericCode(4)}`;
      }
      // Perform handoff reads and writes before other writes in this transaction.
      await handoff(tx, db, orderId, orderData);
      tx.update(orderRef, {
        status: 'ready_for_pickup',
        bagCode,
        pickerId: orderData.pickerId || userId,
        packedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      notify(
        tx,
        db,
        orderData.customerId,
        `order_${orderId}_ready_for_pickup`,
        'Order ready for pickup',
        'Your order is packed and awaiting a delivery partner.',
        {orderId, category: 'order', overwrite: true},
      );
      return {status: 'ready_for_pickup', bagCode};
    });
  });

  const riderAcceptDelivery = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const orderId = documentId(request.data?.orderId);
    const riderRef = db.collection('rider_accounts').doc(userId);
    const dispatchRef = db.collection('delivery_dispatch').doc(orderId);
    const orderRef = db.collection('orders').doc(orderId);

    return db.runTransaction(async (tx) => {
      const [riderSnap, dispatchSnap, orderSnap] = await Promise.all([
        tx.get(riderRef),
        tx.get(dispatchRef),
        tx.get(orderRef),
      ]);
      if (!riderSnap.exists || riderSnap.get('status') !== 'approved') {
        throw new HttpsError('permission-denied', 'Approved rider account is required.');
      }
      const riderData = riderSnap.data();
      if (
        riderData.activeOrderId === orderId &&
        orderSnap.exists &&
        orderSnap.get('riderId') === userId
      ) {
        return {orderId, status: orderSnap.get('status')};
      }
      if (riderData.activeOrderId) {
        throw new HttpsError('failed-precondition', 'Complete your current delivery before accepting another.');
      }
      if (!dispatchSnap.exists || dispatchSnap.get('status') !== 'open') {
        throw new HttpsError('failed-precondition', 'This delivery offer is no longer available.');
      }
      if (!orderSnap.exists || orderSnap.get('status') !== 'ready_for_pickup' || orderSnap.get('riderId')) {
        throw new HttpsError('failed-precondition', 'This order is not ready for pickup.');
      }
      const orderData = orderSnap.data();
      const riderName = typeof riderData.fullName === 'string' && riderData.fullName.trim()
        ? riderData.fullName.trim()
        : 'Delivery partner';
      const riderVehicle = [riderData.vehicleType, riderData.vehicleNumber]
        .filter((v) => typeof v === 'string' && v.trim().length > 0)
        .join(' ')
        .trim();

      tx.update(dispatchRef, {
        status: 'assigned',
        assignedRiderId: userId,
        assignedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(orderRef, {
        status: 'rider_assigned',
        riderId: userId,
        riderName,
        riderVehicle,
        riderAssignedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(riderRef, {
        activeOrderId: orderId,
        updatedAt: FieldValue.serverTimestamp(),
      });
      notify(
        tx,
        db,
        orderData.customerId,
        `order_${orderId}_rider_assigned`,
        'Delivery partner assigned',
        `${riderName} is heading to the store to pick up your order.`,
        {orderId, category: 'order', overwrite: true},
      );
      if (typeof orderData.merchantId === 'string' && orderData.merchantId.length > 0) {
        notify(
          tx,
          db,
          orderData.merchantId,
          `order_${orderId}_rider_assigned_m`,
          'Rider assigned',
          `${riderName} is on the way to collect order ${orderId.slice(-6)}.`,
          {orderId, category: 'order', overwrite: true},
        );
      }
      return {orderId, status: 'rider_assigned'};
    });
  });

  const riderUpdateDelivery = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const orderId = documentId(request.data?.orderId);
    const action = request.data?.action;
    if (!RIDER_ACTIONS.includes(action)) {
      throw new HttpsError('invalid-argument', 'Invalid delivery action.');
    }

    let proofImagePath = null;
    if (request.data?.proofImagePath !== undefined && request.data?.proofImagePath !== null && request.data?.proofImagePath !== '') {
      const candidate = request.data.proofImagePath;
      const prefix = `delivery_proofs/${orderId}/`;
      if (
        typeof candidate !== 'string' ||
        !candidate.startsWith(prefix) ||
        !/^[A-Za-z0-9_-]+\.(jpg|png|webp)$/.test(candidate.slice(prefix.length))
      ) {
        throw new HttpsError('invalid-argument', 'Invalid delivery proof image path.');
      }
      proofImagePath = candidate;
    }

    const riderRef = db.collection('rider_accounts').doc(userId);
    const orderRef = db.collection('orders').doc(orderId);
    const dispatchRef = db.collection('delivery_dispatch').doc(orderId);
    const pickupRef = db.collection('order_pickup_codes').doc(orderId);
    const secretRef = db.collection('order_secrets').doc(orderId);

    return db.runTransaction(async (tx) => {
      const reads = [tx.get(riderRef), tx.get(orderRef), tx.get(dispatchRef)];
      if (action === 'picked_up') reads.push(tx.get(pickupRef));
      if (action === 'delivered') reads.push(tx.get(secretRef));
      const [riderSnap, orderSnap, dispatchSnap, codeSnap] = await Promise.all(reads);

      if (!riderSnap.exists || riderSnap.get('status') !== 'approved') {
        throw new HttpsError('permission-denied', 'Approved rider account is required.');
      }
      if (!orderSnap.exists || orderSnap.get('riderId') !== userId) {
        throw new HttpsError('permission-denied', 'Assigned order unavailable.');
      }
      const orderData = orderSnap.data();
      const status = orderData.status;

      if (action === 'picked_up') {
        if (status === 'picked_up') return {status: 'picked_up'};
        if (status !== 'rider_assigned') {
          throw new HttpsError('failed-precondition', 'Order is not awaiting pickup.');
        }
        const code = typeof request.data?.code === 'string' ? request.data.code.trim() : '';
        if (!FOUR_DIGIT_CODE_RE.test(code)) {
          throw new HttpsError('invalid-argument', 'Enter the 4-digit pickup code.');
        }
        if (!codeSnap?.exists || !verifyCodeValue(`pickup:${orderId}`, code, codeSnap.get('codeHash'))) {
          throw new HttpsError('permission-denied', 'Invalid pickup code.');
        }
        tx.update(orderRef, {
          status: 'picked_up',
          pickedUpAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        if (dispatchSnap.exists) {
          tx.update(dispatchRef, {status: 'picked_up', updatedAt: FieldValue.serverTimestamp()});
        }
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_picked_up`,
          'Order picked up',
          'Your order has been picked up from the store.',
          {orderId, category: 'order', overwrite: true},
        );
        return {status: 'picked_up'};
      }

      if (action === 'out_for_delivery') {
        if (status === 'out_for_delivery') return {status: 'out_for_delivery'};
        if (status !== 'picked_up') {
          throw new HttpsError('failed-precondition', 'Pick up the order first.');
        }
        tx.update(orderRef, {
          status: 'out_for_delivery',
          outForDeliveryAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        if (dispatchSnap.exists) {
          tx.update(dispatchRef, {status: 'out_for_delivery', updatedAt: FieldValue.serverTimestamp()});
        }
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_out_for_delivery`,
          'Out for delivery',
          'Your delivery partner is on the way. Share your delivery OTP on arrival.',
          {orderId, category: 'order', overwrite: true},
        );
        return {status: 'out_for_delivery'};
      }

      if (action === 'delivered') {
        if (status === 'delivered') {
          return {status: 'delivered', payoutPaise: nonNegSafeInt(orderData.riderPayoutPaise, 0)};
        }
        if (!['picked_up', 'out_for_delivery'].includes(status)) {
          throw new HttpsError('failed-precondition', 'Order cannot be marked delivered yet.');
        }
        const code = typeof request.data?.code === 'string' ? request.data.code.trim() : '';
        if (!FOUR_DIGIT_CODE_RE.test(code)) {
          throw new HttpsError('invalid-argument', 'Enter the 4-digit delivery OTP.');
        }
        if (!codeSnap?.exists || !verifyCodeValue(`delivery:${orderId}`, code, codeSnap.get('otpHash'))) {
          throw new HttpsError('permission-denied', 'Invalid delivery OTP.');
        }
        const computed = computeRiderPayout(orderData);
        const dispatchPayout = dispatchSnap.exists ? dispatchSnap.get('payoutPaise') : null;
        // dispatch.payoutPaise already includes tipPaise; never double-count tip.
        const totalPayoutPaise = Number.isSafeInteger(dispatchPayout) && dispatchPayout > 0
          ? dispatchPayout
          : computed.payoutPaise;
        const isCod = orderData.paymentMethod === 'cash_on_delivery';
        const orderTotalPaise = nonNegSafeInt(orderData.totalPaise, 0);

        tx.update(orderRef, {
          status: 'delivered',
          deliveredAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
          riderPayoutPaise: totalPayoutPaise,
          ...(isCod ? {paymentStatus: 'collected'} : {}),
          ...(proofImagePath ? {deliveryProofPath: proofImagePath} : {}),
        });
        tx.update(riderRef, {
          activeOrderId: null,
          completedDeliveries: FieldValue.increment(1),
          earningsPaise: FieldValue.increment(totalPayoutPaise),
          ...(isCod && orderTotalPaise > 0
            ? {codCashOnHandPaise: FieldValue.increment(orderTotalPaise)}
            : {}),
          updatedAt: FieldValue.serverTimestamp(),
        });
        if (dispatchSnap.exists) {
          tx.update(dispatchRef, {
            status: 'completed',
            completedAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp(),
          });
        }
        notify(
          tx,
          db,
          orderData.customerId,
          `order_${orderId}_delivered`,
          'Order delivered',
          'Your order has arrived. Rate your experience whenever you have a moment.',
          {orderId, category: 'order', overwrite: true},
        );
        return {status: 'delivered', payoutPaise: totalPayoutPaise};
      }

      // failed_delivery
      if (status === 'failed_delivery') return {status: 'failed_delivery'};
      if (!['rider_assigned', 'picked_up', 'out_for_delivery'].includes(status)) {
        throw new HttpsError('failed-precondition', 'Delivery cannot be marked failed right now.');
      }
      const reason = requiredText(request.data?.reason, 3, 300, 'failure reason');
      tx.update(orderRef, {
        status: 'failed_delivery',
        failedDeliveryReason: reason,
        failedDeliveryAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(riderRef, {
        activeOrderId: null,
        updatedAt: FieldValue.serverTimestamp(),
      });
      if (dispatchSnap.exists) {
        tx.update(dispatchRef, {
          status: 'failed',
          failureReason: reason,
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
      notify(
        tx,
        db,
        orderData.customerId,
        `order_${orderId}_failed_delivery`,
        'Delivery attempt failed',
        reason,
        {orderId, category: 'order', overwrite: true},
      );
      if (typeof orderData.merchantId === 'string' && orderData.merchantId.length > 0) {
        notify(
          tx,
          db,
          orderData.merchantId,
          `order_${orderId}_failed_delivery_m`,
          'Delivery failed',
          `Order ${orderId.slice(-6)} delivery failed: ${reason}`,
          {orderId, category: 'order', overwrite: true},
        );
      }
      return {status: 'failed_delivery'};
    });
  });

  const submitOrderReview = onCall({region: REGION}, async (request) => {
    const userId = uid(request);
    const orderId = documentId(request.data?.orderId);
    const rating = safeInt(request.data?.rating, 1, 5, 'rating');
    const deliveryRating = request.data?.deliveryRating !== undefined && request.data?.deliveryRating !== null
      ? safeInt(request.data.deliveryRating, 1, 5, 'delivery rating')
      : null;
    const comment = optionalText(request.data?.comment, 500, 'comment');

    const orderRef = db.collection('orders').doc(orderId);
    const reviewRef = db.collection('reviews').doc(orderId);

    return db.runTransaction(async (tx) => {
      const [orderSnap, reviewSnap] = await Promise.all([
        tx.get(orderRef),
        tx.get(reviewRef),
      ]);
      if (!orderSnap.exists || orderSnap.get('customerId') !== userId) {
        throw new HttpsError('permission-denied', 'Order unavailable.');
      }
      if (orderSnap.get('status') !== 'delivered') {
        throw new HttpsError('failed-precondition', 'You can only review delivered orders.');
      }
      if (reviewSnap.exists) {
        return {reviewId: orderId, alreadySubmitted: true};
      }
      const orderData = orderSnap.data();
      const productIds = collectOrderProductIds(orderData);
      const productRefs = productIds.map((id) => db.collection('products').doc(id));
      // Read all product docs BEFORE any writes.
      const productSnaps = productRefs.length ? await tx.getAll(...productRefs) : [];

      tx.create(reviewRef, {
        orderId,
        customerId: userId,
        merchantId: orderData.merchantId || null,
        riderId: orderData.riderId || null,
        productIds,
        productId: productIds[0] || null,
        rating,
        deliveryRating,
        comment,
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.update(orderRef, {
        reviewed: true,
        reviewRating: rating,
        updatedAt: FieldValue.serverTimestamp(),
      });
      for (let i = 0; i < productSnaps.length; i++) {
        if (productSnaps[i].exists) {
          tx.update(productRefs[i], {
            ratingSum: FieldValue.increment(rating),
            ratingCount: FieldValue.increment(1),
          });
        }
      }
      return {reviewId: orderId, alreadySubmitted: false};
    });
  });

  return {
    ensureOrderHandoff: handoff,
    applyForRider,
    setRiderAvailability,
    updateRiderLocation,
    pickerOrderAction,
    riderAcceptDelivery,
    riderUpdateDelivery,
    submitOrderReview,
  };
}

module.exports = {
  ensureOrderHandoff,
  createFulfillmentHandlers,
  sanitizeAreaHint,
  computeRiderPayout,
};
