// Emulator-only integration test for trusted group operations and concurrency.
const {createRequire} = require('node:module');
const backendRequire = createRequire(require('node:path').resolve('functions/package.json'));
const {initializeApp} = backendRequire('firebase-admin/app');
const {getFirestore, Timestamp} = backendRequire('firebase-admin/firestore');
const {expireOffer, expireDraft} = require('../functions/src/maintenance');
initializeApp({projectId: 'demo-flashdrop'});
const db = getFirestore();
async function signup(email) {
  const response = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test', {method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify({email, password:'test-password', returnSecureToken:true})});
  if (!response.ok) throw new Error(await response.text());
  return response.json();
}
async function call(name, token, data) {
  const response = await fetch(`http://127.0.0.1:5001/demo-flashdrop/us-central1/${name}`, {method:'POST', headers:{'Content-Type':'application/json', Authorization:`Bearer ${token}`}, body:JSON.stringify({data})});
  return {ok: response.ok, data: await response.json()};
}
async function main() {
  const tag = Date.now();
  const [merchant, a, b, c, admin] = await Promise.all(['merchant', 'a', 'b', 'c', 'admin'].map((s) => signup(`${s}${tag}@example.com`)));
  await db.doc(`merchant_accounts/${merchant.localId}`).set({status:'approved'});
  await db.doc(`admin_accounts/${admin.localId}`).set({status:'active'});
  const deletion = await Promise.all([call('requestAccountDeletion', a.idToken, {}),call('requestAccountDeletion', a.idToken, {})]);
  if (deletion.some((r) => !r.ok || r.data.result.status !== 'pending')) throw Error('Deletion request is not idempotent');
  const readDeletion = (token) => fetch(`http://127.0.0.1:8080/v1/projects/demo-flashdrop/databases/(default)/documents/deletion_requests/${a.localId}`, {headers:{Authorization:`Bearer ${token}`}});
  if (!(await readDeletion(a.idToken)).ok || !(await readDeletion(admin.idToken)).ok || (await readDeletion(b.idToken)).ok) throw Error('Deletion request privacy failed');
  const supportId = `support-${tag}`;
  const supportInput = {requestId:supportId,subject:'Pilot support',message:'Please check my test order.'};
  const support = await Promise.all([call('submitSupportTicket',a.idToken,supportInput),call('submitSupportTicket',a.idToken,supportInput)]);
  if (support.some((result) => !result.ok)) throw Error('Support submission retry failed');
  if ((await call('submitSupportTicket',b.idToken,supportInput)).ok) throw Error('Another user reused a support request');
  if ((await call('closeSupportTicket',b.idToken,{ticketId:supportId})).ok) throw Error('Non-admin closed support ticket');
  if (!(await call('closeSupportTicket',admin.idToken,{ticketId:supportId})).ok) throw Error('Admin could not close support ticket');
  if (!(await db.doc(`users/${a.localId}/notifications/support_${supportId}_closed`).get()).exists) throw Error('Support notification missing');
  if (!(await call('applyForMerchant', c.idToken, {storeName:'Pilot Store'})).ok) throw Error('Merchant application failed');
  if ((await call('reviewMerchantApplication', a.idToken, {merchantId:c.localId,decision:'approved'})).ok) throw Error('Customer approved a merchant');
  if (!(await call('reviewMerchantApplication', admin.idToken, {merchantId:c.localId,decision:'approved'})).ok) throw Error('Admin approval failed');
  if ((await db.doc(`merchant_accounts/${c.localId}`).get()).get('status') !== 'approved') throw Error('Merchant approval not saved');
  const productInput = {status:'active',name:'Pilot rice',unit:'1 kg',category:'Pantry',description:'Test catalogue item',pricePaise:10000,availableStock:2};
  if ((await call('saveMerchantProduct', a.idToken, productInput)).ok) throw Error('Unapproved user created a product');
  const saved = await call('saveMerchantProduct', merchant.idToken, productInput);
  if (!saved.ok) throw Error(`Product creation failed: ${JSON.stringify(saved.data)}`);
  const productId = saved.data.result.productId;
  if ((await call('saveMerchantProduct', a.idToken, {...productInput, productId})).ok) throw Error('Unapproved user edited a product');
  if (process.env.FIREBASE_STORAGE_EMULATOR_HOST) {
    const path = `merchant_images/${merchant.localId}/test.png`;
    const image = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a5sAAAAASUVORK5CYII=', 'base64');
    const upload = async (token, target, body = image, contentType = 'image/png') => {
      const start = await fetch(`http://${process.env.FIREBASE_STORAGE_EMULATOR_HOST}/v0/b/demo-flashdrop.appspot.com/o?name=${encodeURIComponent(target)}`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'X-Goog-Upload-Protocol': 'resumable',
          'X-Goog-Upload-Command': 'start',
          'X-Goog-Upload-Header-Content-Length': String(body.length),
          'X-Goog-Upload-Header-Content-Type': contentType,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({name: target, contentType}),
      });
      if (!start.ok) return start;
      const uploadUrl = start.headers.get('x-goog-upload-url');
      return fetch(uploadUrl, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'X-Goog-Upload-Offset': '0',
          'X-Goog-Upload-Command': 'upload, finalize',
          'Content-Type': contentType,
        },
        body,
      });
    };
    if ((await upload(a.idToken, path)).ok) throw Error('Another user uploaded to merchant storage');
    const uploadRes = await upload(merchant.idToken, path);
    if (!uploadRes.ok) throw Error(`Approved merchant image upload failed (${uploadRes.status}): ${await uploadRes.text()}`);
    if ((await upload(merchant.idToken, path)).ok) throw Error('Immutable product image was overwritten');
    if ((await upload(merchant.idToken, `merchant_images/${merchant.localId}/bad.png`, image, 'application/pdf')).ok) throw Error('Invalid image type was accepted');
    if ((await call('setSandboxProductImage', a.idToken, {productId,imagePath:path})).ok) throw Error('Another user changed the product image');
    if (!(await call('setSandboxProductImage', merchant.idToken, {productId,imagePath:path})).ok) throw Error('Merchant could not attach uploaded image');
    if ((await db.doc(`products/${productId}`).get()).get('imagePath') !== path) throw Error('Image path not saved');
    console.log('Image upload ownership, immutability and type checks passed.');
  }
  const directProduct = await call('saveMerchantProduct', merchant.idToken, {...productInput, name:'Pilot oats',availableStock:1});
  if (!directProduct.ok) throw Error('Direct product creation failed');
  const directId = directProduct.data.result.productId;
  const cartData = {recipient:'Test Shopper',phone:'9999999999',address:'12 Example Street, Sample City',items:[{productId:directId,quantity:1}]};
  const [quoteA, quoteB] = await Promise.all([call('requestSandboxCartQuote', a.idToken, cartData),call('requestSandboxCartQuote', b.idToken, cartData)]);
  if (!quoteA.ok || !quoteB.ok || quoteA.data.result.totalPaise !== 13500) throw Error('Direct quotes failed');
  if ((await call('placeSandboxCartCodOrder', a.idToken, {quoteId:quoteA.data.result.quoteId,paymentMethod:'razorpay_test'})).ok) throw Error('Unverified Razorpay payment created an order');
  if ((await call('placeSandboxCartCodOrder', b.idToken, {quoteId:quoteA.data.result.quoteId})).ok) throw Error('Another user used a cart quote');
  const directOrders = await Promise.all([call('placeSandboxCartCodOrder',a.idToken,{quoteId:quoteA.data.result.quoteId}),call('placeSandboxCartCodOrder',b.idToken,{quoteId:quoteB.data.result.quoteId})]);
  if (directOrders.filter((result) => result.ok).length !== 1) throw Error('Concurrent direct orders oversold stock');
  const winner = directOrders[0].ok ? a : b, winningOrder = directOrders.find((result) => result.ok).data.result.orderId;
  if (!(await call('cancelPendingCodOrder',winner.idToken,{orderId:winningOrder})).ok || (await db.doc(`products/${directId}`).get()).get('availableStock') !== 1) throw Error('Direct cancellation did not restore stock');
  const demoQuote = await call('requestSandboxCartQuote', a.idToken, cartData);
  const demoOrder = await call('placeSandboxCartCodOrder', a.idToken, {quoteId:demoQuote.data.result.quoteId, paymentMethod:'demo_online'});
  if (!demoOrder.ok) throw Error('Simulated online checkout failed');
  const demoOrderRef = db.doc(`orders/${demoOrder.data.result.orderId}`);
  if ((await demoOrderRef.get()).get('paymentStatus') !== 'simulated_paid') throw Error('Demo payment status missing');
  if (!(await call('cancelPendingCodOrder', a.idToken, {orderId:demoOrder.data.result.orderId})).ok || (await demoOrderRef.get()).get('paymentStatus') !== 'simulated_refund') throw Error('Demo cancellation did not simulate a refund');
  const params = {requestId:`offer-${tag}`,productId,groupPricePaise:8000,target:2,deadlineMillis:Date.now()+3600000,terms:'One item per shopper.'};
  const denied = await call('createGroupOffer', a.idToken, params);
  if (denied.ok) throw Error('Unapproved merchant could create offer');
  const createdResults = await Promise.all([call('createGroupOffer', merchant.idToken, params),call('createGroupOffer', merchant.idToken, params)]);
  if (createdResults.some((r) => !r.ok)) throw Error(`Idempotent offer creation failed: ${JSON.stringify(createdResults)}`);
  const created = createdResults[0];
  if (created.data.result.offerId !== createdResults[1].data.result.offerId) throw Error('Offer retry created a duplicate');
  if ((await call('createGroupOffer', merchant.idToken, {...params, target:3})).ok) throw Error('Conflicting retry was accepted');
  const offerId = created.data.result.offerId;
  if ((await call('joinGroupOffer', merchant.idToken, {offerId})).ok) throw Error('Merchant joined their own offer');
  const product = await db.doc(`products/${productId}`).get();
  if (product.get('availableStock') !== 0 || product.get('reservedStock') !== 2) throw Error('Stock was not reserved');
  const results = await Promise.all([a,b,c].map((user) => call('joinGroupOffer', user.idToken, {offerId})));
  if (results.filter((r) => r.ok).length !== 2) throw Error(`Expected 2 successful concurrent joins: ${JSON.stringify(results)}`);
  const offer = await db.doc(`group_offers/${offerId}`).get();
  if (offer.get('count') !== 2 || offer.get('status') !== 'succeeded') throw Error('Wrong final group state');
  const members = await db.collection(`group_offers/${offerId}/members`).get();
  if (members.size !== 2) throw Error('Wrong number of members');
  for (const member of members.docs) {
    const draft = await db.doc(`users/${member.id}/group_checkout_drafts/${offerId}`).get();
    if (!draft.exists || draft.get('status') !== 'awaiting_checkout' || draft.get('unitPricePaise') !== 8000) throw Error('Missing checkout draft');
  }
  const firstUser = [a, b, c].find((u) => u.localId === members.docs[0].id);
  const otherUser = [a, b, c].find((u) => u.localId === members.docs[1].id);
  const notificationId = `group_${offerId}_succeeded`;
  const notification = await db.doc(`users/${firstUser.localId}/notifications/${notificationId}`).get();
  if (!notification.exists || notification.get('read') !== false) throw Error('Group success notification missing');
  const notificationUrl = `http://127.0.0.1:8080/v1/projects/demo-flashdrop/databases/(default)/documents/users/${firstUser.localId}/notifications/${notificationId}`;
  if ((await fetch(notificationUrl,{headers:{Authorization:`Bearer ${otherUser.idToken}`}})).ok) throw Error('Another user read a private notification');
  if (!(await call('markNotificationRead', firstUser.idToken, {notificationId})).ok || !(await db.doc(`users/${firstUser.localId}/notifications/${notificationId}`).get()).get('read')) throw Error('Notification could not be marked read');
  const quoted = await call('requestSandboxDeliveryQuote', firstUser.idToken, {offerId,recipient:'Pilot Customer',phone:'9999999999',address:'12 Example Street, Example City'});
  if (!quoted.ok || quoted.data.result.isSandbox !== true) throw Error(`Sandbox delivery quote failed: ${JSON.stringify(quoted.data)}`);
  const quoteId = quoted.data.result.quoteId;
  if ((await call('placeGroupCodOrder', otherUser.idToken, {offerId,quoteId})).ok) throw Error('Another user used a private delivery quote');
  const placed = await Promise.all([call('placeGroupCodOrder', firstUser.idToken, {offerId,quoteId}), call('placeGroupCodOrder', firstUser.idToken, {offerId,quoteId})]);
  if (placed.some((r) => !r.ok) || placed[0].data.result.orderId !== placed[1].data.result.orderId) throw Error('Order creation was not idempotent');
  const orderId = placed[0].data.result.orderId;
  const order = await db.doc(`orders/${orderId}`).get();
  if (order.get('totalPaise') !== 11500 || order.get('status') !== 'pending_merchant' || order.get('paymentStatus') !== 'uncollected') throw Error('Incorrect COD order');
  const readOrder = (token) => fetch(`http://127.0.0.1:8080/v1/projects/demo-flashdrop/databases/(default)/documents/orders/${orderId}`, {headers:{Authorization:`Bearer ${token}`}});
  if (!(await readOrder(firstUser.idToken)).ok || !(await readOrder(merchant.idToken)).ok || (await readOrder(otherUser.idToken)).ok) throw Error('Order privacy rules failed');
  if ((await call('merchantOrderAction', a.idToken, {orderId,action:'accept'})).ok) throw Error('Customer acted on a merchant order');
  if ((await call('merchantOrderAction', merchant.idToken, {orderId,action:'pack'})).ok) throw Error('Packing before acceptance was allowed');
  if (!(await call('merchantOrderAction', merchant.idToken, {orderId,action:'accept'})).ok || !(await call('merchantOrderAction', merchant.idToken, {orderId,action:'pack'})).ok) throw Error('Merchant order progression failed');
  if ((await call('cancelPendingCodOrder', firstUser.idToken, {orderId})).ok) throw Error('A packed order was cancelled');
  await db.doc('products/cancel-product').set({availableStock:0, reservedStock:0});
  await db.doc('orders/cancel-test').set({customerId:firstUser.localId,merchantId:merchant.localId,productId:'cancel-product',quantity:1,status:'pending_merchant',paymentMethod:'cash_on_delivery',paymentStatus:'uncollected'});
  if ((await call('cancelPendingCodOrder', otherUser.idToken, {orderId:'cancel-test'})).ok) throw Error('Another user cancelled the order');
  const cancellations = await Promise.all([call('cancelPendingCodOrder',firstUser.idToken,{orderId:'cancel-test'}),call('cancelPendingCodOrder',firstUser.idToken,{orderId:'cancel-test'})]);
  if (cancellations.some((r) => !r.ok) || (await db.doc('products/cancel-product').get()).get('availableStock') !== 1) throw Error('Cancellation was not idempotent');
  const firstDraft = db.doc(`users/${otherUser.localId}/group_checkout_drafts/${offerId}`);
  const later = Date.now() + 25 * 60 * 60 * 1000;
  await Promise.all([expireDraft(db, firstDraft, later), expireDraft(db, firstDraft, later)]);
  const stockAfterExpiry = await db.doc(`products/${productId}`).get();
  if (stockAfterExpiry.get('availableStock') !== 1 || stockAfterExpiry.get('reservedStock') !== 0) throw Error('Expired checkout stock released incorrectly');
  if ((await firstDraft.get()).get('status') !== 'expired') throw Error('Draft did not expire');
  const otherDraft = await db.doc(`users/${firstUser.localId}/group_checkout_drafts/${offerId}`).get();
  if (otherDraft.get('status') !== 'ordered') throw Error('Expiry affected another shopper');
  await db.doc('products/expiry-product').set({availableStock:0, reservedStock:3});
  const expiredOffer = db.doc('group_offers/expiry-test');
  await expiredOffer.set({status:'open', count:1, target:3, deadline:Timestamp.fromMillis(Date.now()-1000), productId:'expiry-product'});
  await Promise.all([expireOffer(db, expiredOffer), expireOffer(db, expiredOffer)]);
  const returned = await db.doc('products/expiry-product').get();
  if (returned.get('availableStock') !== 3 || returned.get('reservedStock') !== 0 || (await expiredOffer.get()).get('status') !== 'expired') throw Error('Failed group did not release stock exactly once');
  const repeat = await call('joinGroupOffer', a.idToken, {offerId});
  if (repeat.ok) throw Error('A duplicate or late join was accepted');
  console.log('Merchant approval, stock reservation, concurrent joins, private delivery quote, COD order, fulfilment and idempotent expiries passed.');
  await verifyExtendedFlows({tag, merchant, a, b, c, admin, productInput});
}
function must(cond, message) {
  if (!cond) throw Error(message);
}
async function verifyExtendedFlows({tag, merchant, a, b, c, admin, productInput}) {
  // 1. getMyRoleSummary baseline
  const adminRoles = await call('getMyRoleSummary', admin.idToken, {});
  must(adminRoles.ok && adminRoles.data.result.isAdmin === true && adminRoles.data.result.roles.includes('admin'), 'Admin role summary invalid');
  const custRoles = await call('getMyRoleSummary', a.idToken, {});
  must(custRoles.ok && custRoles.data.result.roles.length === 1 && custRoles.data.result.roles[0] === 'customer', 'Customer role summary invalid');

  // 2. New staff, rider, rejected-reapply merchant, and deletion users
  const [applicant, picker, rider, support, delUser] = await Promise.all(
    ['reapply', 'picker', 'rider', 'support', 'deluser'].map((s) => signup(`${s}${tag}@example.com`)),
  );

  // 3. applyForMerchant reapply after reject
  must((await call('applyForMerchant', applicant.idToken, {storeName: 'Retry Store'})).ok, 'Initial merchant apply failed');
  must((await call('reviewMerchantApplication', admin.idToken, {merchantId: applicant.localId, decision: 'rejected', reason: 'Incomplete docs'})).ok, 'Merchant reject failed');
  must((await db.doc(`store_directory/${applicant.localId}`).get()).get('status') === 'rejected', 'store_directory did not sync rejected status');
  must((await call('applyForMerchant', applicant.idToken, {storeName: 'Retry Store v2'})).ok, 'Merchant reapply after reject failed');
  must((await db.doc(`merchant_accounts/${applicant.localId}`).get()).get('status') === 'pending', 'Reapplied merchant is not pending');

  // 4. reviewMerchantApplication syncs merchantApproved onto products + store_directory
  const cProd = await call('saveMerchantProduct', c.idToken, {...productInput, name: 'Sync item', availableStock: 5});
  must(cProd.ok, 'Merchant c product creation failed');
  const cProdRef = db.doc(`products/${cProd.data.result.productId}`);
  must((await cProdRef.get()).get('merchantApproved') === true, 'New product missing merchantApproved: true');
  must((await call('reviewMerchantApplication', admin.idToken, {merchantId: c.localId, decision: 'suspended', reason: 'Audit'})).ok, 'Merchant suspend failed');
  must((await cProdRef.get()).get('merchantApproved') === false, 'Suspend did not sync merchantApproved: false');
  must((await db.doc(`store_directory/${c.localId}`).get()).get('isOpen') === false, 'Suspend did not close store_directory');
  must((await call('reviewMerchantApplication', admin.idToken, {merchantId: c.localId, decision: 'approved'})).ok, 'Merchant re-approve failed');
  must((await cProdRef.get()).get('merchantApproved') === true, 'Re-approve did not sync merchantApproved: true');
  must((await db.doc(`store_directory/${c.localId}`).get()).get('status') === 'approved', 'Re-approve did not sync store_directory');

  // 5. adjustMerchantProductStock & updateMerchantStoreSettings
  must(!(await call('adjustMerchantProductStock', a.idToken, {productId: cProd.data.result.productId, delta: 2})).ok, 'Customer adjusted stock');
  must(!(await call('adjustMerchantProductStock', c.idToken, {productId: cProd.data.result.productId, delta: 0})).ok, 'Zero delta allowed');
  const stockUp = await call('adjustMerchantProductStock', c.idToken, {productId: cProd.data.result.productId, delta: 5});
  must(stockUp.ok && stockUp.data.result.availableStock === 10, 'Stock increment failed');
  const stockDown = await call('adjustMerchantProductStock', c.idToken, {productId: cProd.data.result.productId, delta: -3});
  must(stockDown.ok && stockDown.data.result.availableStock === 7, 'Stock decrement failed');

  must(!(await call('updateMerchantStoreSettings', a.idToken, {isOpen: false})).ok, 'Customer updated store settings');
  const storeSet = await call('updateMerchantStoreSettings', merchant.idToken, {
    storeName: 'Pilot Fresh Mart',
    isOpen: true,
    prepTimeMinutes: 10,
    baseDeliveryFeePaise: 3500,
    freeDeliveryAbovePaise: 49900,
    handlingFeePaise: 0,
    serviceRadiusKm: 10,
    latitude: 12.9716,
    longitude: 77.5946,
    openingHours: '7 AM - 11 PM',
  });
  must(storeSet.ok && storeSet.data.result.updated === true, 'updateMerchantStoreSettings failed');
  must((await db.doc(`store_directory/${merchant.localId}`).get()).get('storeName') === 'Pilot Fresh Mart', 'store_directory settings missing');

  // 6. leaveGroupOffer & cancelMerchantGroupOffer
  const cancelProd = await call('saveMerchantProduct', merchant.idToken, {...productInput, name: 'Cancel Offer Item', availableStock: 2});
  must(cancelProd.ok, 'Cancel offer product creation failed');
  const cancelProdId = cancelProd.data.result.productId;
  const cancelOfferRes = await call('createGroupOffer', merchant.idToken, {
    requestId: `cancel-offer-${tag}`,
    productId: cancelProdId,
    groupPricePaise: 7500,
    target: 2,
    deadlineMillis: Date.now() + 3600000,
    terms: 'Test cancel offer terms.',
  });
  must(cancelOfferRes.ok, 'Cancel offer creation failed');
  const cancelOfferId = cancelOfferRes.data.result.offerId;
  must((await call('joinGroupOffer', b.idToken, {offerId: cancelOfferId})).ok, 'User b failed to join offer');
  must((await call('leaveGroupOffer', b.idToken, {offerId: cancelOfferId})).ok, 'User b failed to leave open offer');
  must(!(await call('leaveGroupOffer', b.idToken, {offerId: cancelOfferId})).ok, 'Non-member left offer');
  must((await db.doc(`group_offers/${cancelOfferId}`).get()).get('count') === 0, 'Leave did not decrement offer count');
  must((await call('joinGroupOffer', b.idToken, {offerId: cancelOfferId})).ok, 'User b failed to rejoin offer');
  must(!(await call('cancelMerchantGroupOffer', b.idToken, {offerId: cancelOfferId})).ok, 'Customer cancelled merchant offer');
  const cancelledOffer = await call('cancelMerchantGroupOffer', merchant.idToken, {offerId: cancelOfferId, reason: 'Stock recall'});
  must(cancelledOffer.ok && cancelledOffer.data.result.status === 'cancelled' && cancelledOffer.data.result.notifiedCount === 1, 'Merchant cancel offer failed');
  const afterCancelProd = await db.doc(`products/${cancelProdId}`).get();
  must(afterCancelProd.get('availableStock') === 2 && afterCancelProd.get('reservedStock') === 0, 'Cancel offer did not release stock');
  must((await db.doc(`users/${b.localId}/notifications/group_${cancelOfferId}_cancelled`).get()).exists, 'Cancel offer notification missing');

  // 7. merchantOrderAction reject (demo_online simulated refund + stock restore)
  const rejProd = await call('saveMerchantProduct', merchant.idToken, {...productInput, name: 'Reject Item', availableStock: 1});
  must(rejProd.ok, 'Reject product creation failed');
  const rejProdId = rejProd.data.result.productId;
  const rejQuote = await call('requestSandboxCartQuote', a.idToken, {
    recipient: 'Reject User',
    phone: '9999999999',
    address: '12 Example Street, Sample City',
    items: [{productId: rejProdId, quantity: 1}],
  });
  must(rejQuote.ok, 'Reject quote failed');
  const rejOrder = await call('placeSandboxCartCodOrder', a.idToken, {quoteId: rejQuote.data.result.quoteId, paymentMethod: 'demo_online'});
  must(rejOrder.ok, 'Reject order failed');
  const rejOrderId = rejOrder.data.result.orderId;
  const rejAct = await call('merchantOrderAction', merchant.idToken, {orderId: rejOrderId, action: 'reject', rejectionReason: 'Damaged batch'});
  must(rejAct.ok && rejAct.data.result.status === 'rejected', 'Merchant reject action failed');
  const rejOrderDoc = await db.doc(`orders/${rejOrderId}`).get();
  must(rejOrderDoc.get('paymentStatus') === 'simulated_refund', 'Reject did not simulate refund for demo_online');
  must((await db.doc(`products/${rejProdId}`).get()).get('availableStock') === 1, 'Reject did not restore stock');

  // 8. merchantOrderAction mark_picking & pack handoff creation
  const mpProd = await call('saveMerchantProduct', merchant.idToken, {...productInput, name: 'Merchant Pack Item', availableStock: 2});
  must(mpProd.ok, 'Merchant pack product creation failed');
  const mpQuote = await call('requestSandboxCartQuote', b.idToken, {
    recipient: 'Pack User',
    phone: '9999999999',
    address: '12 Example Street, Sample City',
    items: [{productId: mpProd.data.result.productId, quantity: 1}],
  });
  const mpOrder = await call('placeSandboxCartCodOrder', b.idToken, {quoteId: mpQuote.data.result.quoteId, paymentMethod: 'cash_on_delivery'});
  must(mpOrder.ok, 'Merchant pack order failed');
  const mpOrderId = mpOrder.data.result.orderId;
  must((await call('merchantOrderAction', merchant.idToken, {orderId: mpOrderId, action: 'accept'})).ok, 'Merchant accept failed');
  must((await call('merchantOrderAction', merchant.idToken, {orderId: mpOrderId, action: 'mark_picking'})).ok, 'Merchant mark_picking failed');
  must((await call('merchantOrderAction', merchant.idToken, {orderId: mpOrderId, action: 'pack'})).ok, 'Merchant pack failed');
  must((await db.doc(`order_pickup_codes/${mpOrderId}`).get()).exists, 'Pack missing pickup code');
  must((await db.doc(`order_secrets/${mpOrderId}`).get()).exists, 'Pack missing delivery OTP');
  must((await db.doc(`delivery_dispatch/${mpOrderId}`).get()).exists, 'Pack missing delivery dispatch');

  // 9. setStaffRole (grant picker/support, block self-revoke admin)
  must(!(await call('setStaffRole', admin.idToken, {targetUid: admin.localId, role: 'admin', enabled: false})).ok, 'Admin revoked self');
  must(!(await call('setStaffRole', a.idToken, {targetUid: picker.localId, role: 'picker', enabled: true, merchantId: merchant.localId})).ok, 'Customer granted staff role');
  must((await call('setStaffRole', admin.idToken, {targetUid: picker.localId, role: 'picker', enabled: true, merchantId: merchant.localId, displayName: 'Store Picker'})).ok, 'Grant picker failed');
  must((await call('setStaffRole', admin.idToken, {targetUid: support.localId, role: 'support', enabled: true, displayName: 'Support Agent'})).ok, 'Grant support failed');
  must((await call('getMyRoleSummary', picker.idToken, {})).data.result.isActivePicker === true, 'Picker role flag missing');
  must((await call('getMyRoleSummary', support.idToken, {})).data.result.isSupport === true, 'Support role flag missing');

  // 10. Full picker + rider COD + tip fulfillment flow + review
  const fullProd = await call('saveMerchantProduct', merchant.idToken, {...productInput, name: 'Full Flow Milk', availableStock: 3});
  must(fullProd.ok, 'Full flow product creation failed');
  const fullProdId = fullProd.data.result.productId;
  const fullQuote = await call('requestSandboxCartQuote', a.idToken, {
    recipient: 'Flow Customer',
    phone: '9999999999',
    address: '42 Secret Lane, Indiranagar 560038',
    tipPaise: 1000,
    items: [{productId: fullProdId, quantity: 1}],
  });
  must(fullQuote.ok && fullQuote.data.result.totalPaise === 14500, 'Full flow quote with tip failed');
  const fullOrder = await call('placeSandboxCartCodOrder', a.idToken, {quoteId: fullQuote.data.result.quoteId, paymentMethod: 'cash_on_delivery'});
  must(fullOrder.ok, 'Full flow order failed');
  const fullOrderId = fullOrder.data.result.orderId;
  must((await call('merchantOrderAction', merchant.idToken, {orderId: fullOrderId, action: 'accept'})).ok, 'Full flow accept failed');

  // Picker actions
  must(!(await call('pickerOrderAction', a.idToken, {orderId: fullOrderId, action: 'start_pick'})).ok, 'Customer started pick');
  must((await call('pickerOrderAction', picker.idToken, {orderId: fullOrderId, action: 'start_pick'})).ok, 'Picker start_pick failed');
  must((await call('pickerOrderAction', picker.idToken, {orderId: fullOrderId, action: 'toggle_item', productId: fullProdId, packed: true})).ok, 'Picker toggle_item failed');
  must((await call('pickerOrderAction', picker.idToken, {orderId: fullOrderId, action: 'flag_substitution', productId: fullProdId, note: 'Fresh morning batch packed'})).ok, 'Picker flag_substitution failed');
  const packed = await call('pickerOrderAction', picker.idToken, {orderId: fullOrderId, action: 'complete_pack', bagCode: 'bag99'});
  must(packed.ok && packed.data.result.status === 'ready_for_pickup' && packed.data.result.bagCode === 'BAG99', 'Picker complete_pack failed');
  const fullOrderAfterPack = await db.doc(`orders/${fullOrderId}`).get();
  must(fullOrderAfterPack.get('packedItems')[fullProdId] === true && fullOrderAfterPack.get('substitutionNotes').length === 1, 'Picker state missing on order');

  // Rider onboarding & delivery
  must((await call('applyForRider', rider.idToken, {fullName: 'Pilot Rider', phone: '9888888888', vehicleType: 'scooter', vehicleNumber: 'KA01AB1234'})).ok, 'Rider apply failed');
  must(!(await call('reviewRiderApplication', a.idToken, {riderId: rider.localId, decision: 'approved'})).ok, 'Customer approved rider');
  must((await call('reviewRiderApplication', admin.idToken, {riderId: rider.localId, decision: 'approved'})).ok, 'Admin approve rider failed');
  must((await call('setRiderAvailability', rider.idToken, {isOnline: true, latitude: 12.9716, longitude: 77.5946})).ok, 'Rider availability failed');
  must((await call('riderAcceptDelivery', rider.idToken, {orderId: fullOrderId})).ok, 'Rider accept failed');

  const realPickup = (await db.doc(`order_pickup_codes/${fullOrderId}`).get()).get('code');
  const wrongPickup = realPickup === '0000' ? '1111' : '0000';
  must(!(await call('riderUpdateDelivery', rider.idToken, {orderId: fullOrderId, action: 'picked_up', code: wrongPickup})).ok, 'Wrong pickup code accepted');
  must((await call('riderUpdateDelivery', rider.idToken, {orderId: fullOrderId, action: 'picked_up', code: realPickup})).ok, 'Valid pickup code rejected');
  must((await call('riderUpdateDelivery', rider.idToken, {orderId: fullOrderId, action: 'out_for_delivery'})).ok, 'out_for_delivery failed');

  const realOtp = (await db.doc(`order_secrets/${fullOrderId}`).get()).get('deliveryOtp');
  const wrongOtp = realOtp === '0000' ? '2222' : '0000';
  must(!(await call('riderUpdateDelivery', rider.idToken, {orderId: fullOrderId, action: 'delivered', code: wrongOtp})).ok, 'Wrong delivery OTP accepted');
  const delivered = await call('riderUpdateDelivery', rider.idToken, {orderId: fullOrderId, action: 'delivered', code: realOtp});
  must(delivered.ok && delivered.data.result.status === 'delivered' && delivered.data.result.payoutPaise === 4500, 'Delivered payout mismatch (tip must not double-count)');
  const riderDoc = await db.doc(`rider_accounts/${rider.localId}`).get();
  must(riderDoc.get('activeOrderId') === null && riderDoc.get('completedDeliveries') === 1 && riderDoc.get('earningsPaise') === 4500, 'Rider earnings ledger wrong');
  must(riderDoc.get('codCashOnHandPaise') === 14500, 'Rider COD cash ledger wrong');
  must((await db.doc(`orders/${fullOrderId}`).get()).get('paymentStatus') === 'collected', 'COD paymentStatus not marked collected');

  // Review
  must(!(await call('submitOrderReview', b.idToken, {orderId: fullOrderId, rating: 5})).ok, 'Wrong user reviewed order');
  const rev = await call('submitOrderReview', a.idToken, {orderId: fullOrderId, rating: 5, deliveryRating: 4, comment: 'Fast and fresh'});
  must(rev.ok && rev.data.result.alreadySubmitted === false, 'Order review failed');
  const revDup = await call('submitOrderReview', a.idToken, {orderId: fullOrderId, rating: 1});
  must(revDup.ok && revDup.data.result.alreadySubmitted === true, 'Duplicate review not idempotent');
  const revProd = await db.doc(`products/${fullProdId}`).get();
  must(revProd.get('ratingSum') === 5 && revProd.get('ratingCount') === 1, 'Product rating stats wrong');

  // Revoke staff role check
  must((await call('setStaffRole', admin.idToken, {targetUid: picker.localId, role: 'picker', enabled: false})).ok, 'Revoke picker failed');
  must((await call('getMyRoleSummary', picker.idToken, {})).data.result.isActivePicker === false, 'Revoked picker still active');

  // 11. Support flows + personal CARE coupon in cart quote
  const tktId = `care-tkt-${tag}`;
  must((await call('submitSupportTicket', a.idToken, {requestId: tktId, subject: 'Late order', message: 'Order was delayed by 10 minutes.'})).ok, 'Support ticket create failed');
  const supReply = await call('replySupportTicket', support.idToken, {ticketId: tktId, message: 'Sorry about that, reviewing now.'});
  must(supReply.ok && supReply.data.result.status === 'in_progress', 'Support reply failed');
  must((await call('updateSupportTicketStatus', support.idToken, {ticketId: tktId, status: 'escalated', note: 'Checking credit'})).ok, 'Support status update failed');
  must(!(await call('issueSupportCredit', a.idToken, {ticketId: tktId, userId: a.localId, amountPaise: 2500, reason: 'Self credit'})).ok, 'Customer issued support credit');
  const credit = await call('issueSupportCredit', support.idToken, {ticketId: tktId, userId: a.localId, amountPaise: 2500, reason: 'Delay goodwill'});
  must(credit.ok && /^CARE[A-Z0-9]{6}$/.test(credit.data.result.code), 'CARE credit generation failed');
  const careCode = credit.data.result.code;
  const wrongUserQuote = await call('requestSandboxCartQuote', b.idToken, {
    recipient: 'Other User',
    phone: '9999999999',
    address: '12 Example Street, Sample City',
    couponCode: careCode,
    items: [{productId: fullProdId, quantity: 1}],
  });
  must(wrongUserQuote.ok && wrongUserQuote.data.result.breakdown.couponDiscountPaise === 0, 'Other user used personal CARE coupon');
  const ownerQuote = await call('requestSandboxCartQuote', a.idToken, {
    recipient: 'Care User',
    phone: '9999999999',
    address: '12 Example Street, Sample City',
    couponCode: careCode,
    items: [{productId: fullProdId, quantity: 1}],
  });
  must(ownerQuote.ok && ownerQuote.data.result.breakdown.couponCode === careCode && ownerQuote.data.result.breakdown.couponDiscountPaise === 2500, 'Owner CARE coupon quote failed');
  must((await call('setStaffRole', admin.idToken, {targetUid: support.localId, role: 'support', enabled: false})).ok, 'Revoke support failed');

  // 12. updatePlatformConfig, upsertCoupon, adminSetProductStatus
  must(!(await call('updatePlatformConfig', a.idToken, {bannerMessage: 'Hack'})).ok, 'Customer updated platform config');
  const cfg = await call('updatePlatformConfig', admin.idToken, {bannerMessage: 'Monsoon express live', handlingFeePaise: 500});
  must(cfg.ok && cfg.data.result.bannerMessage === 'Monsoon express live' && cfg.data.result.handlingFeePaise === 500, 'updatePlatformConfig failed');
  // Restore defaults after verifying so subsequent runs stay clean.
  must((await call('updatePlatformConfig', admin.idToken, {bannerMessage: '', handlingFeePaise: 0})).ok, 'Reset platform config failed');

  const couponCode = `PROMO${String(tag).slice(-5)}`;
  must(!(await call('upsertCoupon', a.idToken, {code: couponCode, type: 'flat', value: 1000, active: true})).ok, 'Customer upserted coupon');
  must((await call('upsertCoupon', admin.idToken, {code: couponCode, type: 'flat', value: 1000, minOrderPaise: 5000, active: true, description: 'Smoke coupon'})).ok, 'upsertCoupon failed');
  must((await db.doc(`coupons/${couponCode}`).get()).get('value') === 1000, 'Coupon doc missing');

  must(!(await call('adminSetProductStatus', a.idToken, {productId: fullProdId, status: 'paused'})).ok, 'Customer paused product');
  must((await call('adminSetProductStatus', admin.idToken, {productId: fullProdId, status: 'paused', reason: 'QA check'})).ok, 'Admin pause product failed');
  must((await db.doc(`products/${fullProdId}`).get()).get('status') === 'paused', 'Product not paused');
  must((await call('adminSetProductStatus', admin.idToken, {productId: fullProdId, status: 'active'})).ok, 'Admin reactivate product failed');

  // 13. processAccountDeletion
  await db.doc(`customer_profiles/${delUser.localId}`).set({name: 'Delete Me', phone: '9111111111', address: '12 Street, City', instructions: ''});
  const delQuote = await call('requestSandboxCartQuote', delUser.idToken, {
    recipient: 'Delete Me',
    phone: '9111111111',
    address: '12 Example Street, Sample City',
    items: [{productId: fullProdId, quantity: 1}],
  });
  must(delQuote.ok, 'Deletion user quote failed');
  const delOrder = await call('placeSandboxCartCodOrder', delUser.idToken, {quoteId: delQuote.data.result.quoteId, paymentMethod: 'cash_on_delivery'});
  must(delOrder.ok, 'Deletion user order failed');
  must((await call('requestAccountDeletion', delUser.idToken, {})).ok, 'Deletion user request failed');
  must(!(await call('processAccountDeletion', a.idToken, {userId: delUser.localId, decision: 'completed'})).ok, 'Customer processed account deletion');
  must(!(await call('processAccountDeletion', admin.idToken, {userId: admin.localId, decision: 'completed'})).ok, 'Admin deleted own account');
  const delDone = await call('processAccountDeletion', admin.idToken, {userId: delUser.localId, decision: 'completed', note: 'Verified'});
  must(delDone.ok && delDone.data.result.status === 'completed' && delDone.data.result.cancelledOrders === 1, 'processAccountDeletion failed');
  must((await db.doc(`customer_profiles/${delUser.localId}`).get()).get('name') === 'Deleted User', 'Profile not anonymized');
  must((await db.doc(`orders/${delOrder.data.result.orderId}`).get()).get('status') === 'cancelled', 'Pending order not cancelled on deletion');

  // 14. adminProcessRefund (demo_online + razorpay_test emulator fallback)
  const refOrderId = `refund-demo-${tag}`;
  await db.doc(`orders/${refOrderId}`).set({
    customerId: a.localId,
    merchantId: merchant.localId,
    status: 'refund_pending',
    paymentMethod: 'demo_online',
    paymentStatus: 'refund_pending',
    totalPaise: 12000,
  });
  must(!(await call('adminProcessRefund', a.idToken, {orderId: refOrderId})).ok, 'Customer processed refund');
  const refDemo = await call('adminProcessRefund', admin.idToken, {orderId: refOrderId, note: 'Approved'});
  must(refDemo.ok && refDemo.data.result.paymentStatus === 'simulated_refund' && refDemo.data.result.status === 'cancelled', 'Demo refund failed');

  const rzpRefId = `refund-rzp-${tag}`;
  await db.doc(`orders/${rzpRefId}`).set({
    customerId: a.localId,
    merchantId: merchant.localId,
    status: 'refund_pending',
    paymentMethod: 'razorpay_test',
    paymentStatus: 'refund_pending',
    razorpayPaymentId: 'pay_smoke123456',
    totalPaise: 15000,
  });
  const refRzp = await call('adminProcessRefund', admin.idToken, {orderId: rzpRefId, note: 'Test refund'});
  must(refRzp.ok && ['test_refunded_simulated', 'test_refunded'].includes(refRzp.data.result.paymentStatus), 'Razorpay test refund failed');

  // 15. getAdminOverview
  must(!(await call('getAdminOverview', a.idToken, {})).ok, 'Customer accessed admin overview');
  const overview = await call('getAdminOverview', admin.idToken, {});
  must(overview.ok && typeof overview.data.result.totalOrders === 'number' && typeof overview.data.result.totalGmvPaise === 'number', 'getAdminOverview failed');

  // 16. markAllNotificationsRead
  const readAll = await call('markAllNotificationsRead', a.idToken, {});
  must(readAll.ok && readAll.data.result.updated >= 1, 'markAllNotificationsRead did not mark unread notifications');
  const readAllAgain = await call('markAllNotificationsRead', a.idToken, {});
  must(readAllAgain.ok && readAllAgain.data.result.updated === 0, 'markAllNotificationsRead second call not 0');

  // 17. razorpayWebhook bad-signature & wrong-method rejection
  const getWebhook = await fetch('http://127.0.0.1:5001/demo-flashdrop/us-central1/razorpayWebhook', {method: 'GET'});
  must(getWebhook.status === 405, `razorpayWebhook GET expected 405, got ${getWebhook.status}`);
  const badWebhook = await fetch('http://127.0.0.1:5001/demo-flashdrop/us-central1/razorpayWebhook', {
    method: 'POST',
    headers: {'Content-Type': 'application/json', 'x-razorpay-signature': '0'.repeat(64)},
    body: JSON.stringify({event: 'payment.captured'}),
  });
  if (badWebhook.status === 503) {
    console.log('razorpayWebhook returned 503 (RAZORPAY_WEBHOOK_SECRET not configured in emulator); bad-signature call failed closed.');
  } else {
    must([400, 401, 403].includes(badWebhook.status), `razorpayWebhook bad signature expected 400/401/403, got ${badWebhook.status}`);
  }

  console.log('Extended RBAC, merchant sync, picker/rider handoff, reviews, support credits, admin ops, refunds, notifications and webhook checks passed.');
}
main().catch((error) => { console.error(error); process.exitCode = 1; });
