'use strict';

// Pure pricing, ETA, distance, and coupon policy helpers (no Firebase runtime imports).

const MAX_FEE_PAISE = 50000;
const MAX_THRESHOLD_PAISE = 10000000;
const MAX_PREP_MINUTES = 45;
const EARTH_RADIUS_KM = 6371;

const DEFAULT_PLATFORM_CONFIG = Object.freeze({
  defaultDeliveryFeePaise: 3500,
  freeDeliveryThresholdPaise: 49900,
  handlingFeePaise: 0,
  smallCartThresholdPaise: 0,
  smallCartFeePaise: 0,
  surgeFeePaise: 0,
  surgeReason: '',
  basePrepMinutes: 6,
  bannerMessage: '',
});

function clampSafeInt(value, fallback, min, max) {
  if (!Number.isSafeInteger(value)) return fallback;
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

function sanitizeText(value, fallback, maxLen) {
  if (typeof value !== 'string') return fallback;
  return value.trim().slice(0, maxLen);
}

function toMillis(value) {
  if (typeof value === 'number' && Number.isSafeInteger(value)) {
    return value;
  }
  if (value && typeof value.toMillis === 'function') {
    const ms = value.toMillis();
    return Number.isSafeInteger(ms) ? ms : null;
  }
  return null;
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

function sanitizePlatformConfig(raw) {
  if (!raw || typeof raw !== 'object') {
    return {...DEFAULT_PLATFORM_CONFIG};
  }
  return {
    defaultDeliveryFeePaise: clampSafeInt(raw.defaultDeliveryFeePaise, DEFAULT_PLATFORM_CONFIG.defaultDeliveryFeePaise, 0, MAX_FEE_PAISE),
    freeDeliveryThresholdPaise: clampSafeInt(raw.freeDeliveryThresholdPaise, DEFAULT_PLATFORM_CONFIG.freeDeliveryThresholdPaise, 0, MAX_THRESHOLD_PAISE),
    handlingFeePaise: clampSafeInt(raw.handlingFeePaise, DEFAULT_PLATFORM_CONFIG.handlingFeePaise, 0, MAX_FEE_PAISE),
    smallCartThresholdPaise: clampSafeInt(raw.smallCartThresholdPaise, DEFAULT_PLATFORM_CONFIG.smallCartThresholdPaise, 0, MAX_THRESHOLD_PAISE),
    smallCartFeePaise: clampSafeInt(raw.smallCartFeePaise, DEFAULT_PLATFORM_CONFIG.smallCartFeePaise, 0, MAX_FEE_PAISE),
    surgeFeePaise: clampSafeInt(raw.surgeFeePaise, DEFAULT_PLATFORM_CONFIG.surgeFeePaise, 0, MAX_FEE_PAISE),
    surgeReason: sanitizeText(raw.surgeReason, DEFAULT_PLATFORM_CONFIG.surgeReason, 120),
    basePrepMinutes: clampSafeInt(raw.basePrepMinutes, DEFAULT_PLATFORM_CONFIG.basePrepMinutes, 1, MAX_PREP_MINUTES),
    bannerMessage: sanitizeText(raw.bannerMessage, DEFAULT_PLATFORM_CONFIG.bannerMessage, 200),
  };
}

function distanceKm(lat1, lng1, lat2, lng2) {
  if (!validLatLng(lat1, lng1) || !validLatLng(lat2, lng2)) {
    return null;
  }
  const toRad = (deg) => (deg * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const sinHalfLat = Math.sin(dLat / 2);
  const sinHalfLng = Math.sin(dLng / 2);
  const a =
    sinHalfLat * sinHalfLat +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * sinHalfLng * sinHalfLng;
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(Math.max(0, 1 - a)));
  return Math.round(EARTH_RADIUS_KM * c * 100) / 100;
}

function estimateEtaMinutes({distanceKmVal, basePrepMinutes = 6, isSurge = false} = {}) {
  const prep = clampSafeInt(basePrepMinutes, 6, 1, MAX_PREP_MINUTES);
  const travel = typeof distanceKmVal === 'number' && Number.isFinite(distanceKmVal) && distanceKmVal >= 0
    ? Math.ceil(distanceKmVal * 3.5)
    : 6;
  const surgeBuffer = isSurge === true ? 5 : 0;
  const eta = Math.round(prep + travel + surgeBuffer);
  return Math.min(60, Math.max(8, eta));
}

function validateCoupon({coupon, code, subtotalPaise, nowMillis = Date.now()} = {}) {
  const rawCode = typeof code === 'string' && code.trim().length > 0
    ? code
    : typeof coupon?.code === 'string'
      ? coupon.code
      : '';
  const normalizedCode = rawCode.trim().toUpperCase();

  const reject = (reason) => ({
    applied: false,
    code: normalizedCode,
    discountPaise: 0,
    freeDelivery: false,
    reason,
  });

  if (!coupon || typeof coupon !== 'object') {
    return reject('Coupon not found.');
  }
  if (coupon.active !== true) {
    return reject('Coupon is not active.');
  }
  if (!Number.isSafeInteger(nowMillis)) {
    return reject('Coupon validation failed.');
  }
  if (!Number.isSafeInteger(subtotalPaise) || subtotalPaise <= 0) {
    return reject('Add items to apply this coupon.');
  }

  const rawStart = coupon.startsAtMillis ?? coupon.startsAt;
  if (rawStart !== null && rawStart !== undefined) {
    const startMs = toMillis(rawStart);
    if (startMs === null || nowMillis < startMs) {
      return reject('Coupon is not active yet.');
    }
  }

  const rawExpiry = coupon.expiresAtMillis ?? coupon.expiresAt;
  if (rawExpiry !== null && rawExpiry !== undefined) {
    const expiresMs = toMillis(rawExpiry);
    if (expiresMs === null || nowMillis >= expiresMs) {
      return reject('Coupon has expired.');
    }
  }

  if (coupon.usageLimit !== null && coupon.usageLimit !== undefined) {
    if (!Number.isSafeInteger(coupon.usageLimit) || coupon.usageLimit < 1) {
      return reject('Coupon usage limit reached.');
    }
    const usedCount = coupon.usedCount ?? 0;
    if (!Number.isSafeInteger(usedCount) || usedCount < 0 || usedCount >= coupon.usageLimit) {
      return reject('Coupon usage limit reached.');
    }
  }

  if (coupon.minOrderPaise !== null && coupon.minOrderPaise !== undefined) {
    if (!Number.isSafeInteger(coupon.minOrderPaise) || coupon.minOrderPaise < 0) {
      return reject('Coupon configuration is invalid.');
    }
    if (subtotalPaise < coupon.minOrderPaise) {
      return reject(`Minimum order value is Rs ${Math.ceil(coupon.minOrderPaise / 100)}.`);
    }
  }

  const type = coupon.type;
  const maxDiscount = coupon.maxDiscountPaise;
  const hasMaxDiscount = maxDiscount !== null && maxDiscount !== undefined;
  if (hasMaxDiscount && (!Number.isSafeInteger(maxDiscount) || maxDiscount <= 0)) {
    return reject('Coupon configuration is invalid.');
  }

  if (type === 'flat') {
    if (!Number.isSafeInteger(coupon.value) || coupon.value <= 0) {
      return reject('Coupon configuration is invalid.');
    }
    let discountPaise = Math.min(coupon.value, subtotalPaise);
    if (hasMaxDiscount) discountPaise = Math.min(discountPaise, maxDiscount);
    return {applied: true, code: normalizedCode, discountPaise, freeDelivery: false, reason: ''};
  }

  if (type === 'percent') {
    if (typeof coupon.value !== 'number' || !Number.isFinite(coupon.value) || coupon.value <= 0 || coupon.value > 100) {
      return reject('Coupon configuration is invalid.');
    }
    let discountPaise = Math.floor((subtotalPaise * coupon.value) / 100);
    if (hasMaxDiscount) discountPaise = Math.min(discountPaise, maxDiscount);
    discountPaise = Math.min(discountPaise, subtotalPaise);
    return {applied: true, code: normalizedCode, discountPaise, freeDelivery: false, reason: ''};
  }

  if (type === 'free_delivery') {
    return {applied: true, code: normalizedCode, discountPaise: 0, freeDelivery: true, reason: ''};
  }

  return reject('Invalid coupon type.');
}

function calculateBillBreakdown({
  items,
  config,
  merchantConfig,
  customerLat,
  customerLng,
  couponDoc,
  couponCode,
  tipPaise = 0,
  nowMillis = Date.now(),
} = {}) {
  if (!Array.isArray(items) || items.length === 0) {
    throw new Error('At least one item is required.');
  }
  const safeTipPaise = tipPaise === null || tipPaise === undefined ? 0 : tipPaise;
  if (!Number.isSafeInteger(safeTipPaise) || safeTipPaise < 0 || safeTipPaise > MAX_FEE_PAISE) {
    throw new Error('Invalid tip amount.');
  }

  let subtotalPaise = 0;
  let mrpTotalPaise = 0;
  for (const item of items) {
    if (
      !item ||
      !Number.isSafeInteger(item.pricePaise) ||
      item.pricePaise <= 0 ||
      !Number.isInteger(item.quantity) ||
      item.quantity <= 0
    ) {
      throw new Error('Invalid line item price or quantity.');
    }
    const lineSubtotal = item.pricePaise * item.quantity;
    const itemMrp = Number.isSafeInteger(item.mrpPaise) && item.mrpPaise >= item.pricePaise
      ? item.mrpPaise
      : item.pricePaise;
    const lineMrp = itemMrp * item.quantity;
    if (!Number.isSafeInteger(lineSubtotal) || !Number.isSafeInteger(lineMrp)) {
      throw new Error('Line item total overflow.');
    }
    subtotalPaise += lineSubtotal;
    mrpTotalPaise += lineMrp;
    if (!Number.isSafeInteger(subtotalPaise) || !Number.isSafeInteger(mrpTotalPaise)) {
      throw new Error('Cart subtotal overflow.');
    }
  }
  const mrpSavingsPaise = Math.max(0, mrpTotalPaise - subtotalPaise);

  const cfg = sanitizePlatformConfig(config);
  const mc = merchantConfig && typeof merchantConfig === 'object' ? merchantConfig : {};

  const baseDeliveryFeePaise = Number.isSafeInteger(mc.baseDeliveryFeePaise) && mc.baseDeliveryFeePaise >= 0 && mc.baseDeliveryFeePaise <= MAX_FEE_PAISE
    ? mc.baseDeliveryFeePaise
    : cfg.defaultDeliveryFeePaise;
  const freeDeliveryThresholdPaise = Number.isSafeInteger(mc.freeDeliveryAbovePaise) && mc.freeDeliveryAbovePaise >= 0 && mc.freeDeliveryAbovePaise <= MAX_THRESHOLD_PAISE
    ? mc.freeDeliveryAbovePaise
    : cfg.freeDeliveryThresholdPaise;
  const handlingFeePaise = Number.isSafeInteger(mc.handlingFeePaise) && mc.handlingFeePaise >= 0 && mc.handlingFeePaise <= MAX_FEE_PAISE
    ? mc.handlingFeePaise
    : cfg.handlingFeePaise;
  const basePrepMinutes = Number.isSafeInteger(mc.prepTimeMinutes) && mc.prepTimeMinutes >= 1 && mc.prepTimeMinutes <= MAX_PREP_MINUTES
    ? mc.prepTimeMinutes
    : cfg.basePrepMinutes;

  const smallCartFeePaise = cfg.smallCartThresholdPaise > 0 && subtotalPaise < cfg.smallCartThresholdPaise
    ? cfg.smallCartFeePaise
    : 0;
  const surgeFeePaise = cfg.surgeFeePaise;
  const surgeReason = surgeFeePaise > 0 ? cfg.surgeReason : '';

  const freeByThreshold = freeDeliveryThresholdPaise > 0 && subtotalPaise >= freeDeliveryThresholdPaise;
  const freeDeliveryGapPaise = freeDeliveryThresholdPaise > 0 && subtotalPaise < freeDeliveryThresholdPaise
    ? freeDeliveryThresholdPaise - subtotalPaise
    : 0;

  const dist = distanceKm(customerLat, customerLng, mc.latitude, mc.longitude);
  const serviceRadiusKm = typeof mc.serviceRadiusKm === 'number' && Number.isFinite(mc.serviceRadiusKm) && mc.serviceRadiusKm > 0
    ? mc.serviceRadiusKm
    : null;
  const serviceable = dist === null || serviceRadiusKm === null ? true : dist <= serviceRadiusKm;

  const etaMinutes = estimateEtaMinutes({
    distanceKmVal: dist,
    basePrepMinutes,
    isSurge: surgeFeePaise > 0,
  });

  let appliedCouponCode = '';
  let couponDiscountPaise = 0;
  let couponFreeDelivery = false;
  let couponReason = '';
  if ((couponDoc !== null && couponDoc !== undefined) || (typeof couponCode === 'string' && couponCode.trim().length > 0)) {
    const result = validateCoupon({coupon: couponDoc, code: couponCode, subtotalPaise, nowMillis});
    if (result.applied) {
      appliedCouponCode = result.code;
      couponDiscountPaise = result.discountPaise;
      couponFreeDelivery = result.freeDelivery;
    } else {
      couponReason = result.reason;
    }
  }

  const deliveryFeePaise = freeByThreshold || couponFreeDelivery ? 0 : baseDeliveryFeePaise;
  const rawTotal =
    subtotalPaise +
    deliveryFeePaise +
    handlingFeePaise +
    smallCartFeePaise +
    surgeFeePaise +
    safeTipPaise -
    couponDiscountPaise;
  if (!Number.isSafeInteger(rawTotal)) {
    throw new Error('Order total overflow.');
  }
  const totalPaise = Math.max(0, rawTotal);

  return {
    subtotalPaise,
    mrpTotalPaise,
    mrpSavingsPaise,
    deliveryFeePaise,
    handlingFeePaise,
    smallCartFeePaise,
    surgeFeePaise,
    surgeReason,
    couponCode: appliedCouponCode,
    couponDiscountPaise,
    couponFreeDelivery,
    couponReason,
    tipPaise: safeTipPaise,
    totalPaise,
    freeDeliveryThresholdPaise,
    freeDeliveryGapPaise,
    distanceKm: dist,
    etaMinutes,
    serviceable,
    taxesIncluded: true,
  };
}

module.exports = {
  DEFAULT_PLATFORM_CONFIG,
  sanitizePlatformConfig,
  distanceKm,
  estimateEtaMinutes,
  validateCoupon,
  calculateBillBreakdown,
};
