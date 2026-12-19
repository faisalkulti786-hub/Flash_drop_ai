'use strict';

// Pure policy functions: no clocks, database writes or payment side effects.
const MAX_TARGET = 30;
function rateLimit(current, nowMillis, max, windowMillis = 3600000) {
  if (
    !Number.isSafeInteger(nowMillis) ||
    !Number.isInteger(max) ||
    max < 1 ||
    !Number.isSafeInteger(windowMillis) ||
    windowMillis < 1
  ) {
    throw new Error('Invalid rate limit.');
  }
  const hasValidCurrent =
    Boolean(current) &&
    Number.isSafeInteger(current.windowStartMillis) &&
    Number.isInteger(current.count) &&
    current.count >= 0;
  // Preserve the active window across backwards clock skew so attackers cannot bypass limits.
  const withinWindow =
    hasValidCurrent &&
    (nowMillis >= current.windowStartMillis
      ? nowMillis - current.windowStartMillis < windowMillis
      : current.windowStartMillis - nowMillis <= windowMillis);
  const count = withinWindow ? current.count : 0;
  if (count >= max) throw new Error('Too many requests. Please try again later.');
  return {
    windowStartMillis: withinWindow ? current.windowStartMillis : nowMillis,
    count: count + 1,
  };
}
function validateOffer({regularPricePaise, groupPricePaise, target, stock, deadlineMillis}, nowMillis) {
  if (!Number.isSafeInteger(regularPricePaise) || regularPricePaise <= 0) throw new Error('Invalid regular price.');
  if (!Number.isSafeInteger(groupPricePaise) || groupPricePaise <= 0 || groupPricePaise >= regularPricePaise) throw new Error('Group price must be lower than the regular price.');
  if (!Number.isInteger(target) || target < 2 || target > MAX_TARGET) throw new Error('Target must be between 2 and 30.');
  if (!Number.isInteger(stock) || stock < target) throw new Error('Not enough stock to reserve for this group.');
  if (!Number.isSafeInteger(deadlineMillis) || deadlineMillis <= nowMillis || deadlineMillis > nowMillis + 30 * 86400000) throw new Error('Choose a deadline within the next 30 days.');
}
function joinTransition({status, count, target, deadlineMillis}, nowMillis, alreadyJoined) {
  if (alreadyJoined) throw new Error('Already joined.');
  if (status !== 'open') throw new Error('Offer is no longer open.');
  if (nowMillis >= deadlineMillis) throw new Error('Offer has expired.');
  if (!Number.isInteger(count) || !Number.isInteger(target) || count < 0 || count >= target || target > MAX_TARGET) throw new Error('Offer is full or invalid.');
  const nextCount = count + 1;
  return {count: nextCount, status: nextCount === target ? 'succeeded' : 'open'};
}
function leaveTransition({status, count}, joined) {
  if (!joined) throw new Error('Not a member.');
  if (status !== 'open' || !Number.isInteger(count) || count < 1) throw new Error('Cannot leave after the group closes.');
  return {count: count - 1};
}
function expiryTransition({status, count, target, deadlineMillis}, nowMillis) {
  if (status !== 'open' || nowMillis < deadlineMillis) return null;
  if (count >= target) throw new Error('Invalid open offer at target.');
  return {status: 'expired'};
}
module.exports = {MAX_TARGET, rateLimit, validateOffer, joinTransition, leaveTransition, expiryTransition};
