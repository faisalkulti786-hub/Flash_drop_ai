'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {createHmac} = require('node:crypto');
const {RazorpayTestGateway, gatewayFromEnvironment, verifyCheckoutSignature, verifyWebhookSignature} = require('../src/razorpay_gateway');
const sign = (secret, input) => createHmac('sha256', secret).update(input).digest('hex');
test('server configuration requires test credentials', () => {
  assert.throws(() => gatewayFromEnvironment({}));
  assert.throws(() => gatewayFromEnvironment({RAZORPAY_TEST_KEY_ID:'rzp_live_123', RAZORPAY_TEST_KEY_SECRET:'secret'}));
  assert.doesNotThrow(() => gatewayFromEnvironment({RAZORPAY_TEST_KEY_ID:'rzp_test_123', RAZORPAY_TEST_KEY_SECRET:'secret'}));
});
test('checkout signature binds the stored order and payment', () => {
  const signature = sign('test-secret', 'order_abc123|pay_def456');
  assert.equal(verifyCheckoutSignature({storedOrderId:'order_abc123', paymentId:'pay_def456',signature,keySecret:'test-secret'}), true);
  assert.equal(verifyCheckoutSignature({storedOrderId:'order_other', paymentId:'pay_def456',signature,keySecret:'test-secret'}), false);
  assert.equal(verifyCheckoutSignature({storedOrderId:'order_abc123', paymentId:'pay_def456',signature:'bad',keySecret:'test-secret'}), false);
});
test('webhook signature uses exact original bytes', () => {
  const body = Buffer.from('{"event":"payment.captured"}');
  const signature = sign('webhook-secret',body);
  assert.equal(verifyWebhookSignature(body,signature,'webhook-secret'), true);
  assert.equal(verifyWebhookSignature(Buffer.from('{ "event":"payment.captured"}'),signature,'webhook-secret'), false);
  assert.equal(verifyWebhookSignature(body.toString(),signature,'webhook-secret'), false);
});
test('gateway accepts only test keys and checks the provider amount', async () => {
  assert.throws(() => new RazorpayTestGateway({keyId:'rzp_live_123',keySecret:'secret'}));
  const gateway = new RazorpayTestGateway({keyId:'rzp_test_123',keySecret:'secret',fetchImpl:async () => ({ok:true,json:async () => ({id:'order_abc',amount:1000,currency:'INR',receipt:'receipt1'})})});
  assert.equal((await gateway.createOrder({amountPaise:1000,receipt:'receipt1'})).id,'order_abc');
  await assert.rejects(gateway.createOrder({amountPaise:2000,receipt:'receipt1'}));
});
test('provider payment must be captured for the exact stored order and amount', async () => {
  let status = 'captured';
  const gateway = new RazorpayTestGateway({keyId:'rzp_test_123',keySecret:'secret',fetchImpl:async () => ({ok:true,json:async () => ({id:'pay_abc',order_id:'order_xyz',amount:1500,currency:'INR',status})})});
  assert.equal((await gateway.verifyCapturedPayment({storedOrderId:'order_xyz',paymentId:'pay_abc',expectedAmountPaise:1500})).status,'captured');
  status = 'authorized';
  await assert.rejects(gateway.verifyCapturedPayment({storedOrderId:'order_xyz',paymentId:'pay_abc',expectedAmountPaise:1500}));
  status = 'captured';
  await assert.rejects(gateway.verifyCapturedPayment({storedOrderId:'order_wrong',paymentId:'pay_abc',expectedAmountPaise:1500}));
  await assert.rejects(gateway.verifyCapturedPayment({storedOrderId:'order_xyz',paymentId:'pay_abc',expectedAmountPaise:1600}));
});
test('createOrder validates receipt length, characters, and amount bounds', async () => {
  let seenReceipt = '';
  const gateway = new RazorpayTestGateway({
    keyId: 'rzp_test_123',
    keySecret: 'secret',
    fetchImpl: async (_url, opts) => {
      const body = JSON.parse(opts.body);
      seenReceipt = body.receipt;
      return {ok: true, json: async () => ({id: 'order_ok1', amount: body.amount, currency: 'INR', receipt: body.receipt})};
    },
  });
  const receipt40 = 'r'.repeat(40);
  const ok = await gateway.createOrder({amountPaise: 100, receipt: receipt40});
  assert.equal(ok.receipt, receipt40);
  assert.equal(seenReceipt, receipt40);
  await assert.rejects(gateway.createOrder({amountPaise: 100, receipt: 'r'.repeat(41)}));
  await assert.rejects(gateway.createOrder({amountPaise: 100, receipt: 'bad receipt!'}));
  await assert.rejects(gateway.createOrder({amountPaise: 99, receipt: 'short_ok'}));
  await assert.rejects(gateway.createOrder({amountPaise: 10000001, receipt: 'short_ok'}));
});
test('createRefund sanitizes notes, verifies provider response, and enforces bounds', async () => {
  let capturedBody = null;
  let capturedAuth = '';
  let refundPayload = {id: 'rfnd_abc123', payment_id: 'pay_def456', amount: 1500, currency: 'INR', status: 'processed'};
  const gateway = new RazorpayTestGateway({
    keyId: 'rzp_test_123',
    keySecret: 'secret',
    fetchImpl: async (url, opts) => {
      assert.equal(url, 'https://api.razorpay.com/v1/payments/pay_def456/refund');
      assert.equal(opts.method, 'POST');
      capturedAuth = opts.headers.Authorization;
      capturedBody = JSON.parse(opts.body);
      return {ok: true, json: async () => refundPayload};
    },
  });

  const manyNotes = {};
  for (let i = 0; i < 20; i++) manyNotes[`k_${i}`] = `v_${'x'.repeat(300)}`;
  manyNotes['bad key!'] = 'ignored';
  manyNotes.nested = {no: true};

  const res = await gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500, notes: manyNotes});
  assert.deepEqual(res, {
    id: 'rfnd_abc123',
    paymentId: 'pay_def456',
    amountPaise: 1500,
    currency: 'INR',
    status: 'processed',
  });
  assert.match(capturedAuth, /^Basic /);
  assert.equal(Object.keys(capturedBody.notes).length, 15);
  assert.equal('bad key!' in capturedBody.notes, false);
  assert.equal(capturedBody.notes.k_0.length, 256);

  refundPayload = {id: 'rfnd_abc123', payment_id: 'pay_def456', amount: 1500, currency: 'INR'};
  assert.equal((await gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500})).status, 'pending');

  await assert.rejects(gateway.createRefund({paymentId: 'order_wrong', amountPaise: 1500}));
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 99}));
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 10000001}));

  refundPayload = {id: 'bad_id', payment_id: 'pay_def456', amount: 1500, currency: 'INR'};
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500}));
  refundPayload = {id: 'rfnd_abc123', payment_id: 'pay_other', amount: 1500, currency: 'INR'};
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500}));
  refundPayload = {id: 'rfnd_abc123', payment_id: 'pay_def456', amount: 1200, currency: 'INR'};
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500}));
  refundPayload = {id: 'rfnd_abc123', payment_id: 'pay_def456', amount: 1500, currency: 'USD'};
  await assert.rejects(gateway.createRefund({paymentId: 'pay_def456', amountPaise: 1500}));
});
test('rejects invalid signatures, bad identifier prefixes, and non-ok fetch responses', async () => {
  const body = Buffer.from('{"event":"payment.captured"}');
  const validSig = sign('webhook-secret', body);
  assert.equal(verifyWebhookSignature(body, validSig, ''), false);
  assert.equal(verifyWebhookSignature(body, 'z'.repeat(64), 'webhook-secret'), false);
  assert.equal(verifyWebhookSignature(body, validSig.slice(0, 32), 'webhook-secret'), false);
  assert.equal(verifyWebhookSignature(body, validSig, 'wrong-secret'), false);
  assert.equal(
    verifyCheckoutSignature({
      storedOrderId: 'bad_123',
      paymentId: 'pay_def456',
      signature: sign('s', 'bad_123|pay_def456'),
      keySecret: 's',
    }),
    false,
  );
  assert.equal(
    verifyCheckoutSignature({
      storedOrderId: 'order_123',
      paymentId: 'bad_456',
      signature: sign('s', 'order_123|bad_456'),
      keySecret: 's',
    }),
    false,
  );

  const failing = new RazorpayTestGateway({
    keyId: 'rzp_test_123',
    keySecret: 'secret',
    fetchImpl: async () => ({ok: false, status: 502}),
  });
  await assert.rejects(failing.createOrder({amountPaise: 500, receipt: 'rcpt1'}), /reconcile before retrying/);
  await assert.rejects(
    failing.verifyCapturedPayment({storedOrderId: 'order_1', paymentId: 'pay_1', expectedAmountPaise: 500}),
    /reconcile before retrying/,
  );
  await assert.rejects(failing.createRefund({paymentId: 'pay_1', amountPaise: 500}), /reconcile before retrying/);
});
