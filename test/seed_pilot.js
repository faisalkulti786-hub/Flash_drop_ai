// Disposable local emulator fixture. Never point this script at production.
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) throw Error('Firebase emulators are required');
const {createRequire} = require('node:module');
const backendRequire = createRequire(require('node:path').resolve('functions/package.json'));
const {initializeApp} = backendRequire('firebase-admin/app');
const {getFirestore} = backendRequire('firebase-admin/firestore');
initializeApp({projectId: 'demo-flashdrop'});
async function signup(email) {
  let response = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test`, {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({email,password:'sandbox-only-123',returnSecureToken:true})});
  if (!response.ok && (await response.clone().json()).error?.message === 'EMAIL_EXISTS') {
    response = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=test`, {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({email,password:'sandbox-only-123',returnSecureToken:true})});
  }
  if (!response.ok) throw Error(await response.text());
  return response.json();
}
async function call(name, token, data) {
  const response = await fetch(`http://127.0.0.1:5001/demo-flashdrop/us-central1/${name}`, {method:'POST',headers:{'Content-Type':'application/json',Authorization:`Bearer ${token}`},body:JSON.stringify({data})});
  if (!response.ok) throw Error(await response.text());
  return (await response.json()).result;
}
async function main() {
  const merchant = await signup('merchant@example.test');
  await signup('shopper@example.test');
  const demoNeighbour = await signup('shopper2@example.test');
  const admin = await signup('admin@example.test');
  await getFirestore().doc(`merchant_accounts/${merchant.localId}`).set({status:'approved'});
  await getFirestore().doc(`admin_accounts/${admin.localId}`).set({status:'active'});
  const samples = require('../assets/demo_catalog.json');
  const db = getFirestore();
  const originalRice = await db.collection('products').where('merchantId', '==', merchant.localId).where('name', '==', 'Pilot basmati rice').get();
  for (const doc of originalRice.docs) await doc.ref.update({sampleAsset:'assets/products/9.png', description:'Sample long-grain basmati rice for everyday meals.'});
  for (const [name, category, unit, pricePaise, image, description] of samples) {
    const existing = await db.collection('products').where('merchantId', '==', merchant.localId).where('name', '==', name).get();
    let productId = existing.docs[0]?.id;
    if (!productId) {
      ({productId} = await call('saveMerchantProduct', merchant.idToken, {name, category, unit, description, pricePaise, availableStock:20, status:'active'}));
    }
    await db.collection('products').doc(productId).update({...(typeof image === 'number' ? {sampleAsset:`assets/products/${image}.png`} : {sampleIcon:image}), description});
    if (typeof image === 'number' && image < 3 && !(await db.collection('group_offers').doc(`sample-offer-${image}`).get()).exists) {
      await call('createGroupOffer', merchant.idToken, {requestId:`sample-offer-${image}`,productId,groupPricePaise:Math.floor(pricePaise * 0.8),target:2,deadlineMillis:Date.now()+86400000,terms:'One item per shopper; 24 hours to complete checkout after success.'});
    }
    if ([3, 4, 9].includes(image)) {
      const offerId = `interview-offer-${image}`;
      const offerRef = db.collection('group_offers').doc(offerId);
      if (!(await offerRef.get()).exists) {
        await call('createGroupOffer', merchant.idToken, {requestId:offerId,productId,groupPricePaise:Math.floor(pricePaise * 0.8),target:2,deadlineMillis:Date.now()+7*86400000,terms:'Demo offer: one item per shopper. Checkout within 24 hours after success.'});
      }
      const offer = await offerRef.get();
      const membership = await offerRef.collection('members').doc(demoNeighbour.localId).get();
      if (offer.get('status') === 'open' && !membership.exists) await call('joinGroupOffer', demoNeighbour.idToken, {offerId});
    }
  }
  console.log('Local sandbox ready: shopper@example.test, shopper2@example.test, merchant@example.test and admin@example.test; password sandbox-only-123');
}
main().catch(error => {console.error(error);process.exitCode=1});
