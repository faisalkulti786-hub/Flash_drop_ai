// Runs against the Firebase emulators, never against the live database.
const project = 'demo-flashdrop';
const base = `http://127.0.0.1:8080/v1/projects/${project}/databases/(default)/documents`;
async function signup(email) {
  const response = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test', {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({email, password: 'testing-password', returnSecureToken: true})
  });
  if (!response.ok) throw new Error(`sign up: ${await response.text()}`);
  return response.json();
}
async function commit(token, writes, expected) {
  const result = await fetch(`${base}:commit`, {method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token}`}, body: JSON.stringify({writes})});
  if (result.ok !== expected) throw new Error(`commit returned ${result.status}: ${await result.text()}`);
}
const resource = `projects/${project}/databases/(default)/documents`;
const group = `${resource}/groups/test-group`;
const timestamp = {fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'};
async function main() {
  const a = await signup('one@example.com');
  const b = await signup('two@example.com');
  const profile = `${resource}/customer_profiles/${a.localId}`;
  const profileFields = {name: {stringValue: 'Sample Person'}, phone: {stringValue: '9999999999'}, address: {stringValue: 'Sample address'}, instructions: {stringValue: ''}};
  await commit(a.idToken, [{update: {name: profile, fields: profileFields}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], true);
  const profileRead = async (token) => fetch(`${base}/customer_profiles/${a.localId}`, {headers: {Authorization: `Bearer ${token}`}});
  if (!(await profileRead(a.idToken)).ok || (await profileRead(b.idToken)).ok) throw new Error('Profile privacy check failed');
  await commit(a.idToken, [{update: {name: profile, fields: {...profileFields, role: {stringValue: 'admin'}}}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], false);
  await commit(b.idToken, [{update: {name: profile, fields: profileFields}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], false);
  const savedAddress = `${profile}/addresses/home`;
  const addressFields = {label:{stringValue:'Home'},address:{stringValue:'12 Sample Street, Sample City'},instructions:{stringValue:'Test note'}};
  await commit(a.idToken, [{update:{name:savedAddress,fields:addressFields},updateTransforms:[{fieldPath:'updatedAt',setToServerValue:'REQUEST_TIME'}]}], true);
  const addressRead = (token) => fetch(`${base}/customer_profiles/${a.localId}/addresses/home`, {headers:{Authorization:`Bearer ${token}`}});
  if (!(await addressRead(a.idToken)).ok || (await addressRead(b.idToken)).ok) throw Error('Saved address privacy check failed');
  await commit(b.idToken, [{delete:savedAddress}], false);
  await commit(a.idToken, [{delete:savedAddress}], true);
  await commit(a.idToken, [
    {update: {name: group, fields: {name: {stringValue: 'Neighbour pantry'}, target: {integerValue: '3'}, ownerId: {stringValue: a.localId}}}, updateTransforms: [timestamp]},
    {update: {name: `${group}/members/${a.localId}`, fields: {}}, updateTransforms: [{fieldPath: 'joinedAt', setToServerValue: 'REQUEST_TIME'}]},
  ], true);
  await commit(b.idToken, [{update: {name: `${group}/members/${b.localId}`, fields: {}}, updateTransforms: [{fieldPath: 'joinedAt', setToServerValue: 'REQUEST_TIME'}]}], true);
  await commit(b.idToken, [{delete: `${group}/members/${a.localId}`}], false);
  await commit(b.idToken, [{delete: `${group}/members/${b.localId}`}], true);
  await commit(b.idToken, [{update: {name: group, fields: {name: {stringValue: 'Changed'}}}}], false);
  const order = `${resource}/users/${a.localId}/order_previews/test-order`;
  const fields = {status: {stringValue: 'preview'}, recipient: {stringValue: 'Sample Person'}, phone: {stringValue: '9999999999'}, address: {stringValue: '12 Sample Street, Sample City'}, payment: {stringValue: 'Cash on delivery'}, total: {integerValue: '49'}, items: {arrayValue: {values: [{mapValue: {fields: {name: {stringValue: 'Bananas'}, price: {integerValue: '49'}, quantity: {integerValue: '1'}}}}]}}};
  await commit(a.idToken, [{update: {name: order, fields}, updateTransforms: [timestamp]}], true);
  const read = async (token) => fetch(`${base}/users/${a.localId}/order_previews/test-order`, {headers: {Authorization: `Bearer ${token}`}});
  if (!(await read(a.idToken)).ok || (await read(b.idToken)).ok) throw new Error('Order privacy check failed');
  await commit(b.idToken, [{update: {name: `${resource}/users/${a.localId}/order_previews/forged`, fields}, updateTransforms: [timestamp]}], false);
  await commit(a.idToken, [{update: {name: order, fields: {status: {stringValue: 'delivered'}}}}], false);
  console.log('Group creation, joining, leaving and access restrictions passed.');
  console.log('Order preview creation, privacy and status restrictions passed.');
  await verifyRbacAndCollections();
}
async function seed(path, fields) {
  const res = await fetch(`${base}:commit`, {
    method: 'POST',
    headers: {'Content-Type': 'application/json', Authorization: 'Bearer owner'},
    body: JSON.stringify({writes: [{update: {name: `${resource}/${path}`, fields}}]}),
  });
  if (!res.ok) throw new Error(`seed ${path} returned ${res.status}: ${await res.text()}`);
}
async function expectRead(path, token, allowed, label) {
  const res = await fetch(`${base}/${path}`, {headers: {Authorization: `Bearer ${token}`}});
  if (allowed ? !res.ok : res.status !== 403) {
    throw new Error(`RBAC read check failed [${label}] (${path}): expected ${allowed ? '200' : '403'}, got ${res.status}`);
  }
}
async function verifyRbacAndCollections() {
  const tag = Date.now();
  const [admin, support, otherSupport, merchant, otherMerchant, pendingMerchant, picker, rider, otherRider, pendingRider, customer, otherCustomer] =
    await Promise.all([
      'admin', 'support', 'support2', 'merchant', 'merchant2', 'merchantp',
      'picker', 'rider', 'rider2', 'riderp', 'cust', 'cust2',
    ].map((prefix) => signup(`${prefix}-${tag}@example.com`)));

  const s = (v) => ({stringValue: v});
  const b = (v) => ({booleanValue: v});
  const n = (v) => ({integerValue: String(v)});

  await Promise.all([
    seed(`admin_accounts/${admin.localId}`, {status: s('active')}),
    seed(`support_accounts/${support.localId}`, {status: s('active')}),
    seed(`support_accounts/${otherSupport.localId}`, {status: s('active')}),
    seed(`merchant_accounts/${merchant.localId}`, {status: s('approved'), storeName: s('Main Store')}),
    seed(`merchant_accounts/${otherMerchant.localId}`, {status: s('approved'), storeName: s('Other Store')}),
    seed(`merchant_accounts/${pendingMerchant.localId}`, {status: s('pending'), storeName: s('Pending Store')}),
    seed(`picker_accounts/${picker.localId}`, {status: s('active'), merchantId: s(merchant.localId)}),
    seed(`rider_accounts/${rider.localId}`, {status: s('approved'), fullName: s('Rider One')}),
    seed(`rider_accounts/${otherRider.localId}`, {status: s('approved'), fullName: s('Rider Two')}),
    seed(`rider_accounts/${pendingRider.localId}`, {status: s('pending'), fullName: s('Pending Rider')}),
    seed(`store_directory/${merchant.localId}`, {status: s('approved'), storeName: s('Main Store')}),
    seed(`products/pub-${tag}`, {merchantId: s(merchant.localId), status: s('active'), merchantApproved: b(true), pricePaise: n(1000)}),
    seed(`products/unapp-${tag}`, {merchantId: s(merchant.localId), status: s('active'), merchantApproved: b(false), pricePaise: n(1000)}),
    seed(`products/paused-${tag}`, {merchantId: s(merchant.localId), status: s('paused'), merchantApproved: b(true), pricePaise: n(1000)}),
    seed(`orders/ord-${tag}`, {customerId: s(customer.localId), merchantId: s(merchant.localId), riderId: s(rider.localId), status: s('out_for_delivery')}),
    seed(`order_secrets/ord-${tag}`, {customerId: s(customer.localId), deliveryOtp: s('1234')}),
    seed(`order_pickup_codes/ord-${tag}`, {merchantId: s(merchant.localId), code: s('5678')}),
    seed(`delivery_dispatch/ord-${tag}`, {merchantId: s(merchant.localId), status: s('open')}),
    seed(`support_tickets/tkt-${tag}`, {userId: s(customer.localId), status: s('open'), subject: s('Help')}),
    seed(`support_tickets/tkt-${tag}/messages/m1`, {senderId: s(support.localId), message: s('Working on it')}),
    seed(`deletion_requests/${customer.localId}`, {status: s('pending')}),
    seed(`coupons/ACT${tag}`, {active: b(true), type: s('flat'), value: n(500)}),
    seed(`coupons/OFF${tag}`, {active: b(false), type: s('flat'), value: n(500)}),
    seed(`platform_config/default`, {defaultDeliveryFeePaise: n(3500)}),
    seed(`reviews/rev-${tag}`, {orderId: s(`ord-${tag}`), rating: n(5)}),
    seed(`audit_logs/log-${tag}`, {action: s('test_action')}),
  ]);

  // products visibility & write denial
  await expectRead(`products/pub-${tag}`, customer.idToken, true, 'public active approved product');
  await expectRead(`products/unapp-${tag}`, customer.idToken, false, 'unapproved product hidden from customer');
  await expectRead(`products/unapp-${tag}`, otherMerchant.idToken, false, 'unapproved product hidden from other merchant');
  await expectRead(`products/unapp-${tag}`, merchant.idToken, true, 'owner sees unapproved product');
  await expectRead(`products/unapp-${tag}`, admin.idToken, true, 'admin sees unapproved product');
  await expectRead(`products/unapp-${tag}`, support.idToken, true, 'support sees unapproved product');
  await expectRead(`products/unapp-${tag}`, picker.idToken, true, 'picker sees unapproved product');
  await expectRead(`products/paused-${tag}`, customer.idToken, false, 'paused product hidden from customer');
  await expectRead(`products/paused-${tag}`, rider.idToken, false, 'paused product hidden from rider');
  await expectRead(`products/paused-${tag}`, merchant.idToken, true, 'owner sees paused product');
  await expectRead(`products/paused-${tag}`, picker.idToken, true, 'picker sees paused product');
  await expectRead(`products/paused-${tag}`, support.idToken, true, 'support sees paused product');
  await expectRead(`products/paused-${tag}`, admin.idToken, true, 'admin sees paused product');
  await commit(admin.idToken, [{update: {name: `${resource}/products/pub-${tag}`, fields: {status: s('paused')}}}], false);

  // admin_accounts
  await expectRead(`admin_accounts/${admin.localId}`, admin.idToken, true, 'admin reads own');
  await expectRead(`admin_accounts/${admin.localId}`, support.idToken, false, 'support denied admin_accounts');
  await expectRead(`admin_accounts/${admin.localId}`, customer.idToken, false, 'customer denied admin_accounts');
  await commit(admin.idToken, [{update: {name: `${resource}/admin_accounts/${customer.localId}`, fields: {status: s('active')}}}], false);

  // support_accounts
  await expectRead(`support_accounts/${support.localId}`, support.idToken, true, 'support reads own');
  await expectRead(`support_accounts/${support.localId}`, admin.idToken, true, 'admin reads support');
  await expectRead(`support_accounts/${support.localId}`, otherSupport.idToken, false, 'support denied peer support');
  await expectRead(`support_accounts/${support.localId}`, customer.idToken, false, 'customer denied support_accounts');
  await commit(admin.idToken, [{update: {name: `${resource}/support_accounts/${customer.localId}`, fields: {status: s('active')}}}], false);

  // picker_accounts
  await expectRead(`picker_accounts/${picker.localId}`, picker.idToken, true, 'picker reads own');
  await expectRead(`picker_accounts/${picker.localId}`, merchant.idToken, true, 'owner merchant reads picker');
  await expectRead(`picker_accounts/${picker.localId}`, admin.idToken, true, 'admin reads picker');
  await expectRead(`picker_accounts/${picker.localId}`, otherMerchant.idToken, false, 'other merchant denied picker');
  await expectRead(`picker_accounts/${picker.localId}`, customer.idToken, false, 'customer denied picker');
  await commit(merchant.idToken, [{update: {name: `${resource}/picker_accounts/${customer.localId}`, fields: {status: s('active'), merchantId: s(merchant.localId)}}}], false);

  // rider_accounts
  await expectRead(`rider_accounts/${rider.localId}`, rider.idToken, true, 'rider reads own');
  await expectRead(`rider_accounts/${rider.localId}`, admin.idToken, true, 'admin reads rider');
  await expectRead(`rider_accounts/${rider.localId}`, support.idToken, true, 'support reads rider');
  await expectRead(`rider_accounts/${rider.localId}`, customer.idToken, false, 'customer denied rider_accounts');
  await expectRead(`rider_accounts/${rider.localId}`, merchant.idToken, false, 'merchant denied rider_accounts');
  await commit(rider.idToken, [{update: {name: `${resource}/rider_accounts/${rider.localId}`, fields: {status: s('approved')}}}], false);

  // merchant_accounts
  await expectRead(`merchant_accounts/${merchant.localId}`, merchant.idToken, true, 'merchant reads own');
  await expectRead(`merchant_accounts/${merchant.localId}`, admin.idToken, true, 'admin reads merchant');
  await expectRead(`merchant_accounts/${merchant.localId}`, support.idToken, true, 'support reads merchant');
  await expectRead(`merchant_accounts/${merchant.localId}`, customer.idToken, false, 'customer denied merchant_accounts');
  await expectRead(`merchant_accounts/${merchant.localId}`, rider.idToken, false, 'rider denied merchant_accounts');
  await commit(merchant.idToken, [{update: {name: `${resource}/merchant_accounts/${merchant.localId}`, fields: {status: s('approved')}}}], false);

  // store_directory
  await expectRead(`store_directory/${merchant.localId}`, customer.idToken, true, 'customer reads store_directory');
  await commit(merchant.idToken, [{update: {name: `${resource}/store_directory/${merchant.localId}`, fields: {storeName: s('Hacked')}}}], false);

  // orders
  await expectRead(`orders/ord-${tag}`, customer.idToken, true, 'customer reads own order');
  await expectRead(`orders/ord-${tag}`, merchant.idToken, true, 'merchant reads own order');
  await expectRead(`orders/ord-${tag}`, rider.idToken, true, 'assigned rider reads order');
  await expectRead(`orders/ord-${tag}`, picker.idToken, true, 'assigned picker reads order');
  await expectRead(`orders/ord-${tag}`, admin.idToken, true, 'admin reads order');
  await expectRead(`orders/ord-${tag}`, support.idToken, true, 'support reads order');
  await expectRead(`orders/ord-${tag}`, otherCustomer.idToken, false, 'other customer denied order');
  await expectRead(`orders/ord-${tag}`, otherMerchant.idToken, false, 'other merchant denied order');
  await expectRead(`orders/ord-${tag}`, otherRider.idToken, false, 'other rider denied order');
  await expectRead(`orders/ord-${tag}`, pendingMerchant.idToken, false, 'pending merchant denied order');
  await commit(customer.idToken, [{update: {name: `${resource}/orders/ord-${tag}`, fields: {status: s('delivered')}}}], false);

  // order_secrets: customer ALLOWED, rider DENIED!
  await expectRead(`order_secrets/ord-${tag}`, customer.idToken, true, 'customer reads own order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, admin.idToken, true, 'admin reads order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, rider.idToken, false, 'rider denied order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, merchant.idToken, false, 'merchant denied order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, picker.idToken, false, 'picker denied order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, support.idToken, false, 'support denied order_secrets');
  await expectRead(`order_secrets/ord-${tag}`, otherCustomer.idToken, false, 'other customer denied order_secrets');
  await commit(customer.idToken, [{update: {name: `${resource}/order_secrets/ord-${tag}`, fields: {deliveryOtp: s('0000')}}}], false);

  // order_pickup_codes: merchant/picker ALLOWED, rider DENIED!
  await expectRead(`order_pickup_codes/ord-${tag}`, merchant.idToken, true, 'merchant reads pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, picker.idToken, true, 'picker reads pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, admin.idToken, true, 'admin reads pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, rider.idToken, false, 'rider denied pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, customer.idToken, false, 'customer denied pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, support.idToken, false, 'support denied pickup code');
  await expectRead(`order_pickup_codes/ord-${tag}`, otherMerchant.idToken, false, 'other merchant denied pickup code');
  await commit(picker.idToken, [{update: {name: `${resource}/order_pickup_codes/ord-${tag}`, fields: {code: s('0000')}}}], false);

  // delivery_dispatch: rider ALLOWED, customer DENIED!
  await expectRead(`delivery_dispatch/ord-${tag}`, rider.idToken, true, 'approved rider reads dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, admin.idToken, true, 'admin reads dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, customer.idToken, false, 'customer denied dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, merchant.idToken, false, 'merchant denied dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, picker.idToken, false, 'picker denied dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, support.idToken, false, 'support denied dispatch');
  await expectRead(`delivery_dispatch/ord-${tag}`, pendingRider.idToken, false, 'pending rider denied dispatch');
  await commit(rider.idToken, [{update: {name: `${resource}/delivery_dispatch/ord-${tag}`, fields: {status: s('assigned')}}}], false);

  // support_tickets + messages
  await expectRead(`support_tickets/tkt-${tag}`, customer.idToken, true, 'customer reads own ticket');
  await expectRead(`support_tickets/tkt-${tag}`, support.idToken, true, 'support reads ticket');
  await expectRead(`support_tickets/tkt-${tag}`, admin.idToken, true, 'admin reads ticket');
  await expectRead(`support_tickets/tkt-${tag}`, otherCustomer.idToken, false, 'other customer denied ticket');
  await expectRead(`support_tickets/tkt-${tag}/messages/m1`, customer.idToken, true, 'customer reads ticket message');
  await expectRead(`support_tickets/tkt-${tag}/messages/m1`, support.idToken, true, 'support reads ticket message');
  await expectRead(`support_tickets/tkt-${tag}/messages/m1`, admin.idToken, true, 'admin reads ticket message');
  await expectRead(`support_tickets/tkt-${tag}/messages/m1`, rider.idToken, false, 'rider denied ticket message');
  await commit(customer.idToken, [{update: {name: `${resource}/support_tickets/tkt-${tag}/messages/m2`, fields: {message: s('Spoof')}}}], false);

  // deletion_requests
  await expectRead(`deletion_requests/${customer.localId}`, customer.idToken, true, 'customer reads own deletion request');
  await expectRead(`deletion_requests/${customer.localId}`, admin.idToken, true, 'admin reads deletion request');
  await expectRead(`deletion_requests/${customer.localId}`, support.idToken, false, 'support denied deletion request');
  await expectRead(`deletion_requests/${customer.localId}`, otherCustomer.idToken, false, 'other customer denied deletion request');
  await commit(customer.idToken, [{update: {name: `${resource}/deletion_requests/${customer.localId}`, fields: {status: s('completed')}}}], false);

  // coupons
  await expectRead(`coupons/ACT${tag}`, customer.idToken, true, 'signed-in reads active coupon');
  await expectRead(`coupons/OFF${tag}`, customer.idToken, false, 'customer denied inactive coupon');
  await expectRead(`coupons/OFF${tag}`, admin.idToken, true, 'admin reads inactive coupon');
  await commit(admin.idToken, [{update: {name: `${resource}/coupons/ACT${tag}`, fields: {value: n(99999)}}}], false);

  // platform_config
  await expectRead('platform_config/default', customer.idToken, true, 'signed-in reads platform_config');
  await commit(admin.idToken, [{update: {name: `${resource}/platform_config/default`, fields: {defaultDeliveryFeePaise: n(0)}}}], false);

  // reviews
  await expectRead(`reviews/rev-${tag}`, customer.idToken, true, 'signed-in reads reviews');
  await commit(customer.idToken, [{update: {name: `${resource}/reviews/rev-${tag}`, fields: {rating: n(1)}}}], false);

  // audit_logs
  await expectRead(`audit_logs/log-${tag}`, admin.idToken, true, 'admin reads audit_logs');
  await expectRead(`audit_logs/log-${tag}`, support.idToken, false, 'support denied audit_logs');
  await expectRead(`audit_logs/log-${tag}`, merchant.idToken, false, 'merchant denied audit_logs');
  await expectRead(`audit_logs/log-${tag}`, picker.idToken, false, 'picker denied audit_logs');
  await expectRead(`audit_logs/log-${tag}`, rider.idToken, false, 'rider denied audit_logs');
  await expectRead(`audit_logs/log-${tag}`, customer.idToken, false, 'customer denied audit_logs');
  await commit(admin.idToken, [{update: {name: `${resource}/audit_logs/log-${tag}`, fields: {action: s('tamper')}}}], false);

  // favorites & restock_alerts
  for (const sub of ['favorites', 'restock_alerts']) {
    const pid = `pub-${tag}`;
    const docPath = `customer_profiles/${customer.localId}/${sub}/${pid}`;
    await commit(
      customer.idToken,
      [{update: {name: `${resource}/${docPath}`, fields: {productId: s(pid)}}, updateTransforms: [timestamp]}],
      true,
    );
    await expectRead(docPath, customer.idToken, true, `owner reads ${sub}`);
    await expectRead(docPath, otherCustomer.idToken, false, `other denied ${sub}`);
    await commit(
      customer.idToken,
      [{update: {name: `${resource}/${docPath}`, fields: {productId: s(pid)}}, updateTransforms: [timestamp]}],
      false,
    );
    await commit(
      customer.idToken,
      [{update: {name: `${resource}/customer_profiles/${customer.localId}/${sub}/bad-${tag}`, fields: {productId: s('mismatch')}}, updateTransforms: [timestamp]}],
      false,
    );
    await commit(otherCustomer.idToken, [{delete: `${resource}/${docPath}`}], false);
    await commit(customer.idToken, [{delete: `${resource}/${docPath}`}], true);
  }

  console.log('RBAC rules across products, staff, orders, secrets, pickup codes, dispatch, support, config, reviews, audit_logs, favorites and restock_alerts passed.');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
