'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {MAX_TARGET, rateLimit, validateOffer, joinTransition, leaveTransition, expiryTransition} = require('../src/group_policy');
const now = 1700000000000;
const offer = {regularPricePaise: 10000, groupPricePaise: 8000, target: 3, stock: 3, deadlineMillis: now + 60000};
test('requires a genuine discount, sufficient stock and bounded deadline', () => {
  assert.doesNotThrow(() => validateOffer(offer, now));
  for (const invalid of [{...offer, groupPricePaise: 10000}, {...offer, stock: 2}, {...offer, target: 31}, {...offer, deadlineMillis: now}]) assert.throws(() => validateOffer(invalid, now));
});
test('joins exactly once and only succeeds on target', () => {
  assert.deepEqual(joinTransition({status: 'open', count: 1, target: 3, deadlineMillis: now + 1}, now, false), {count: 2, status: 'open'});
  assert.deepEqual(joinTransition({status: 'open', count: 2, target: 3, deadlineMillis: now + 1}, now, false), {count: 3, status: 'succeeded'});
  assert.throws(() => joinTransition({status: 'open', count: 1, target: 3, deadlineMillis: now + 1}, now, true));
  assert.throws(() => joinTransition({status: 'open', count: 1, target: 3, deadlineMillis: now}, now, false));
  assert.throws(() => joinTransition({status: 'succeeded', count: 3, target: 3, deadlineMillis: now + 1}, now, false));
});
test('only open members can leave; missed targets expire without orders', () => {
  assert.deepEqual(leaveTransition({status: 'open', count: 2}, true), {count: 1});
  assert.throws(() => leaveTransition({status: 'succeeded', count: 3}, true));
  assert.throws(() => leaveTransition({status: 'open', count: 2}, false));
  assert.equal(expiryTransition({status: 'open', count: 2, target: 3, deadlineMillis: now + 1}, now), null);
  assert.deepEqual(expiryTransition({status: 'open', count: 2, target: 3, deadlineMillis: now}, now), {status: 'expired'});
});
test('rate limits are bounded and reset after the window', () => {
  const first = rateLimit(null,now,2);
  const second = rateLimit(first,now+1,2);
  assert.throws(() => rateLimit(second,now+2,2));
  assert.deepEqual(rateLimit(second,now+3600000,2),{windowStartMillis:now+3600000,count:1});
});
test('rate limits resist backwards clock skew and validate arguments', () => {
  assert.equal(MAX_TARGET, 30);
  const first = rateLimit(null, now, 2, 60000);
  const skewed = rateLimit(first, now - 60000, 2, 60000);
  assert.deepEqual(skewed, {windowStartMillis: now, count: 2});
  assert.throws(() => rateLimit(skewed, now - 1000, 2, 60000), /Too many requests/);
  // Skew strictly beyond window resets safely.
  assert.deepEqual(rateLimit(skewed, now - 60001, 2, 60000), {windowStartMillis: now - 60001, count: 1});
  assert.deepEqual(rateLimit({windowStartMillis: 'bad', count: -1}, now, 2, 60000), {windowStartMillis: now, count: 1});
  assert.throws(() => rateLimit(null, now, 0, 60000));
  assert.throws(() => rateLimit(null, NaN, 2, 60000));
  assert.throws(() => rateLimit(null, now, 2, 0));
});
test('additional offer, join, leave, and expiry boundary checks', () => {
  for (const invalid of [
    {...offer, regularPricePaise: 0},
    {...offer, regularPricePaise: 10.5},
    {...offer, groupPricePaise: 0},
    {...offer, target: 1},
    {...offer, deadlineMillis: now + 30 * 86400000 + 1},
  ]) {
    assert.throws(() => validateOffer(invalid, now));
  }
  assert.throws(() => joinTransition({status: 'open', count: 3, target: 3, deadlineMillis: now + 1}, now, false));
  assert.throws(() => joinTransition({status: 'open', count: 1, target: 31, deadlineMillis: now + 1}, now, false));
  assert.throws(() => leaveTransition({status: 'open', count: 0}, true));
  assert.equal(expiryTransition({status: 'cancelled', count: 1, target: 3, deadlineMillis: now}, now), null);
  assert.throws(() => expiryTransition({status: 'open', count: 3, target: 3, deadlineMillis: now}, now));
});
