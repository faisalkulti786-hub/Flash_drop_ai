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
});
