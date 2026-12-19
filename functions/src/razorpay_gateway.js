'use strict';
const {createHmac, timingSafeEqual} = require('node:crypto');

function validId(value, prefix) {
  return typeof value === 'string' && new RegExp(`^${prefix}_[A-Za-z0-9]{1,64}$`).test(value);
}
function compareHmac(secret, message, signature) {
  if (typeof secret !== 'string' || !secret || typeof signature !== 'string' || !/^[a-f0-9]{64}$/i.test(signature)) return false;
  const expected = createHmac('sha256', secret).update(message).digest();
  const actual = Buffer.from(signature, 'hex');
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}
function verifyCheckoutSignature({storedOrderId, paymentId, signature, keySecret}) {
  if (!validId(storedOrderId, 'order') || !validId(paymentId, 'pay')) return false;
  return compareHmac(keySecret, `${storedOrderId}|${paymentId}`, signature);
}
function verifyWebhookSignature(rawBody, signature, webhookSecret) {
  if (!Buffer.isBuffer(rawBody)) return false;
  return compareHmac(webhookSecret, rawBody, signature);
}
class RazorpayTestGateway {
  constructor({keyId, keySecret, fetchImpl = globalThis.fetch}) {
    if (typeof keyId !== 'string' || !/^rzp_test_[A-Za-z0-9]+$/.test(keyId) || typeof keySecret !== 'string' || !keySecret) throw new Error('Razorpay test credentials are not configured.');
    this.keyId = keyId; this.keySecret = keySecret; this.fetch = fetchImpl;
  }
  async request(path, options = {}) {
    const response = await this.fetch(`https://api.razorpay.com/v1${path}`, {
      ...options, headers: {'Content-Type': 'application/json', Authorization: `Basic ${Buffer.from(`${this.keyId}:${this.keySecret}`).toString('base64')}`},
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) throw new Error('Razorpay request failed; reconcile before retrying.');
    return response.json();
  }
  async createOrder({amountPaise, receipt}) {
    if (!Number.isSafeInteger(amountPaise) || amountPaise < 100 || amountPaise > 10000000 || typeof receipt !== 'string' || !/^[A-Za-z0-9_-]{1,40}$/.test(receipt)) throw new Error('Invalid payment amount or receipt.');
    const order = await this.request('/orders', {method:'POST', body:JSON.stringify({amount:amountPaise,currency:'INR',receipt})});
    if (!validId(order.id, 'order') || order.amount !== amountPaise || order.currency !== 'INR' || order.receipt !== receipt) throw new Error('Razorpay returned inconsistent order details.');
    return {id:order.id,amountPaise:order.amount,currency:order.currency,receipt:order.receipt};
  }
  async verifyCapturedPayment({storedOrderId, paymentId, expectedAmountPaise}) {
    if (!validId(storedOrderId, 'order') || !validId(paymentId, 'pay') || !Number.isSafeInteger(expectedAmountPaise) || expectedAmountPaise < 100) throw new Error('Invalid payment identifiers.');
    const payment = await this.request(`/payments/${paymentId}`, {method:'GET'});
    if (payment.id !== paymentId || payment.order_id !== storedOrderId || payment.amount !== expectedAmountPaise || payment.currency !== 'INR' || payment.status !== 'captured') throw new Error('Payment is not captured or does not match the order.');
    return {paymentId, orderId:storedOrderId, amountPaise:expectedAmountPaise, status:'captured'};
  }
  async createRefund({paymentId, amountPaise, notes = {}} = {}) {
    if (!validId(paymentId, 'pay') || !Number.isSafeInteger(amountPaise) || amountPaise < 100 || amountPaise > 10000000) {
      throw new Error('Invalid refund payment identifier or amount.');
    }
    const safeNotes = {};
    if (notes && typeof notes === 'object' && !Array.isArray(notes)) {
      for (const [key, value] of Object.entries(notes).slice(0, 15)) {
        if (/^[A-Za-z0-9_-]{1,64}$/.test(key) && (typeof value === 'string' || typeof value === 'number')) {
          safeNotes[key] = String(value).slice(0, 256);
        }
      }
    }
    const body = {amount: amountPaise, ...(Object.keys(safeNotes).length ? {notes: safeNotes} : {})};
    const refund = await this.request(`/payments/${paymentId}/refund`, {method:'POST', body:JSON.stringify(body)});
    if (!validId(refund.id, 'rfnd') || refund.payment_id !== paymentId || refund.amount !== amountPaise || refund.currency !== 'INR') {
      throw new Error('Razorpay returned inconsistent refund details.');
    }
    return {
      id: refund.id,
      paymentId: refund.payment_id,
      amountPaise: refund.amount,
      currency: refund.currency,
      status: typeof refund.status === 'string' ? refund.status : 'pending',
    };
  }
}
function gatewayFromEnvironment(env = process.env, fetchImpl = globalThis.fetch) {
  return new RazorpayTestGateway({keyId: env.RAZORPAY_TEST_KEY_ID, keySecret: env.RAZORPAY_TEST_KEY_SECRET, fetchImpl});
}
module.exports = {RazorpayTestGateway, gatewayFromEnvironment, verifyCheckoutSignature, verifyWebhookSignature};
