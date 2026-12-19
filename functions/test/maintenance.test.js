'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {processExpiryBatch} = require('../src/maintenance');

test('one failed expiry does not prevent later records from being processed', async () => {
  const visited = [];
  const records = ['first', 'broken', 'last'].map((path) => ({ref: {path}}));
  const failures = await processExpiryBatch(records, async (ref) => {
    visited.push(ref.path);
    if (ref.path === 'broken') throw new Error('stock mismatch');
  });
  assert.deepEqual(visited, ['first', 'broken', 'last']);
  assert.equal(failures.length, 1);
  assert.equal(failures[0].path, 'broken');
});
