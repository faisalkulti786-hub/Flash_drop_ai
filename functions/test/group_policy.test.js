'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {rateLimit, validateOffer, joinTransition, leaveTransition, expiryTransition} = require('../src/group_policy');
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
