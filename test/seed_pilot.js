// Disposable local emulator fixture. Never point this script at production.
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw Error('Firebase emulators are required');
}
const {createRequire} = require('node:module');
const backendRequire = createRequire(require('node:path').resolve('functions/package.json'));
const {initializeApp} = backendRequire('firebase-admin/app');
const {getFirestore, FieldValue, Timestamp} = backendRequire('firebase-admin/firestore');
initializeApp({projectId: 'demo-flashdrop'});

const FUNCTIONS_HOST = process.env.FUNCTIONS_EMULATOR_HOST || '127.0.0.1:5001';
const DEMO_PASSWORD = 'sandbox-only-123';

async function signup(email) {
  let response = await fetch(
    `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test`,
    {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({email, password: DEMO_PASSWORD, returnSecureToken: true}),
    },
  );
  if (!response.ok && (await response.clone().json()).error?.message === 'EMAIL_EXISTS') {
    response = await fetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=test`,
      {
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({email, password: DEMO_PASSWORD, returnSecureToken: true}),
      },
    );
  }
  if (!response.ok) throw Error(await response.text());
  return response.json();
}

async function call(name, token, data) {
  const response = await fetch(`http://${FUNCTIONS_HOST}/demo-flashdrop/us-central1/${name}`, {
    method: 'POST',
    headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token}`},
    body: JSON.stringify({data}),
  });
  if (!response.ok) throw Error(await response.text());
  return (await response.json()).result;
}

function enrichProductMeta(name, category, pricePaise, index) {
  const discountRate = index % 3 === 0 ? 0.18 : index % 2 === 0 ? 0.12 : 0;
  const mrpPaise = discountRate > 0
    ? Math.round((pricePaise / (1 - discountRate)) / 100) * 100
    : pricePaise;
  const aisleMap = {
    'Fruits & vegetables': 'A1',
    'Dairy & breakfast': 'B1',
    'Snacks & drinks': 'C2',
    Pantry: 'D1',
    'Home care': 'E1',
  };
  const brandMap = {
    'Fruits & vegetables': 'FarmDirect',
    'Dairy & breakfast': 'MorningFresh',
    'Snacks & drinks': 'CrispCo',
    Pantry: 'PantryCraft',
    'Home care': 'PureHome',
  };
  return {
    mrpPaise: Math.max(pricePaise, mrpPaise),
    brand: brandMap[category] || 'FlashDrop Select',
    aisle: aisleMap[category] || 'A1',
    bin: String((index % 12) + 1).padStart(2, '0'),
    lowStockThreshold: 5,
    merchantApproved: true,
    isVeg: name !== 'Farm fresh eggs',
  };
}

async function main() {
  const db = getFirestore();
  const [shopper, demoNeighbour, merchant, picker, rider, support, admin] = await Promise.all([
    signup('shopper@example.test'),
    signup('shopper2@example.test'),
    signup('merchant@example.test'),
    signup('picker@example.test'),
    signup('rider@example.test'),
    signup('support@example.test'),
    signup('admin@example.test'),
  ]);

  const merchantProfile = {
    storeName: 'FlashDrop Central Dark Store',
    status: 'approved',
    isOpen: true,
    prepTimeMinutes: 8,
    serviceRadiusKm: 8,
    latitude: 22.5726,
    longitude: 88.3639,
    openingHours: '07:00 - 23:00',
    baseDeliveryFeePaise: 3500,
    freeDeliveryAbovePaise: 49900,
    handlingFeePaise: 0,
    submittedAt: FieldValue.serverTimestamp(),
    reviewedAt: FieldValue.serverTimestamp(),
    reviewedBy: admin.localId,
    updatedAt: FieldValue.serverTimestamp(),
  };

  await Promise.all([
    db.doc(`merchant_accounts/${merchant.localId}`).set(merchantProfile, {merge: true}),
    db.doc(`store_directory/${merchant.localId}`).set({
      merchantId: merchant.localId,
      storeName: merchantProfile.storeName,
      status: 'approved',
      isOpen: true,
      prepTimeMinutes: 8,
      serviceRadiusKm: 8,
      latitude: 22.5726,
      longitude: 88.3639,
      openingHours: '07:00 - 23:00',
      baseDeliveryFeePaise: 3500,
      freeDeliveryAbovePaise: 49900,
      handlingFeePaise: 0,
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
    db.doc(`picker_accounts/${picker.localId}`).set({
      status: 'active',
      merchantId: merchant.localId,
      displayName: 'Demo Picker',
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
    db.doc(`rider_accounts/${rider.localId}`).set({
      fullName: 'Demo EV Rider',
      phone: '9876543210',
      status: 'approved',
      online: true,
      isOnline: true,
      vehicleType: 'ev',
      vehicleNumber: 'WB01EV1234',
      activeOrderId: null,
      completedDeliveries: 14,
      earningsPaise: 52500,
      codCashOnHandPaise: 0,
      latitude: 22.5740,
      longitude: 88.3652,
      submittedAt: FieldValue.serverTimestamp(),
      reviewedAt: FieldValue.serverTimestamp(),
      reviewedBy: admin.localId,
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
    db.doc(`support_accounts/${support.localId}`).set({
      status: 'active',
      displayName: 'Demo Support Lead',
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
    db.doc(`admin_accounts/${admin.localId}`).set({
      status: 'active',
      displayName: 'Demo Admin',
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
    db.doc('platform_config/default').set({
      defaultDeliveryFeePaise: 3500,
      freeDeliveryThresholdPaise: 49900,
      handlingFeePaise: 0,
      smallCartThresholdPaise: 0,
      smallCartFeePaise: 0,
      surgeFeePaise: 0,
      surgeReason: '',
      basePrepMinutes: 6,
      bannerMessage: 'Express 10-minute delivery across Central Kolkata (sandbox).',
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true}),
  ]);

  const expiryMs = Date.now() + 90 * 86400000;
  const seedCoupons = [
    {
      code: 'WELCOME50',
      type: 'flat',
      value: 5000,
      minOrderPaise: 19900,
      maxDiscountPaise: 5000,
      usageLimit: 1000,
      active: true,
      description: 'Rs 50 off on orders of Rs 199 or more.',
    },
    {
      code: 'FLASH10',
      type: 'percent',
      value: 10,
      minOrderPaise: 14900,
      maxDiscountPaise: 10000,
      usageLimit: 1000,
      active: true,
      description: '10% off up to Rs 100 on orders of Rs 149+.',
    },
    {
      code: 'FREESHIP',
      type: 'free_delivery',
      value: 0,
      minOrderPaise: 9900,
      maxDiscountPaise: null,
      usageLimit: 1000,
      active: true,
      description: 'Free delivery on orders of Rs 99 or more.',
    },
  ];
  for (const c of seedCoupons) {
    const ref = db.collection('coupons').doc(c.code);
    const snap = await ref.get();
    await ref.set({
      ...c,
      usedCount: snap.exists && Number.isSafeInteger(snap.get('usedCount')) ? snap.get('usedCount') : 0,
      expiresAtMillis: expiryMs,
      expiresAt: Timestamp.fromMillis(expiryMs),
      createdAt: snap.exists ? snap.get('createdAt') : FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true});
  }

  const samples = require('../assets/demo_catalog.json');
  const originalRice = await db.collection('products')
    .where('merchantId', '==', merchant.localId)
    .where('name', '==', 'Pilot basmati rice')
    .get();
  for (const doc of originalRice.docs) {
    await doc.ref.update({
      sampleAsset: 'assets/products/9.png',
      description: 'Sample long-grain basmati rice for everyday meals.',
      merchantApproved: true,
      lowStockThreshold: 5,
    });
  }

  for (let i = 0; i < samples.length; i++) {
    const [name, category, unit, pricePaise, image, description] = samples[i];
    const existing = await db.collection('products')
      .where('merchantId', '==', merchant.localId)
      .where('name', '==', name)
      .get();
    let productId = existing.docs[0]?.id;
    const meta = enrichProductMeta(name, category, pricePaise, i);
    if (!productId) {
      ({productId} = await call('saveMerchantProduct', merchant.idToken, {
        name,
        category,
        unit,
        description,
        pricePaise,
        availableStock: 20,
        status: 'active',
        mrpPaise: meta.mrpPaise,
        brand: meta.brand,
        aisle: meta.aisle,
        bin: meta.bin,
        lowStockThreshold: meta.lowStockThreshold,
        isVeg: meta.isVeg,
      }));
    }
    await db.collection('products').doc(productId).update({
      ...(typeof image === 'number' ? {sampleAsset: `assets/products/${image}.png`} : {sampleIcon: image}),
      description,
      ...meta,
    });
    if (typeof image === 'number' && image < 3 && !(await db.collection('group_offers').doc(`sample-offer-${image}`).get()).exists) {
      await call('createGroupOffer', merchant.idToken, {
        requestId: `sample-offer-${image}`,
        productId,
        groupPricePaise: Math.floor(pricePaise * 0.8),
        target: 2,
        deadlineMillis: Date.now() + 86400000,
        terms: 'One item per shopper; 24 hours to complete checkout after success.',
      });
    }
    if ([3, 4, 9].includes(image)) {
      const offerId = `interview-offer-${image}`;
      const offerRef = db.collection('group_offers').doc(offerId);
      if (!(await offerRef.get()).exists) {
        await call('createGroupOffer', merchant.idToken, {
          requestId: offerId,
          productId,
          groupPricePaise: Math.floor(pricePaise * 0.8),
          target: 2,
          deadlineMillis: Date.now() + 7 * 86400000,
          terms: 'Demo offer: one item per shopper. Checkout within 24 hours after success.',
        });
      }
      const offer = await offerRef.get();
      const membership = await offerRef.collection('members').doc(demoNeighbour.localId).get();
      if (offer.get('status') === 'open' && !membership.exists) {
        await call('joinGroupOffer', demoNeighbour.idToken, {offerId});
      }
    }
  }

  // Keep local reference to shopper uids explicit so lint never flags unused bindings.
  void shopper;
  console.log('Local sandbox ready! All 7 demo accounts (password: ' + DEMO_PASSWORD + '):');
  console.log('  1. shopper@example.test  (Customer)');
  console.log('  2. shopper2@example.test (Customer / Group Neighbour)');
  console.log('  3. merchant@example.test (Approved Merchant)');
  console.log('  4. picker@example.test   (Active Store Picker)');
  console.log('  5. rider@example.test    (Approved Online EV Rider)');
  console.log('  6. support@example.test  (Active Support Agent)');
  console.log('  7. admin@example.test    (Active Administrator)');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
