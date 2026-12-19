# FlashDrop interview demo

This demo uses temporary local data. Reviews, online payment and delivery quotes are simulated; no money is collected or delivery dispatched. The assistant searches the catalogue using keywords and is not connected to an AI service.

## Start the demo

Open Terminal and run:

```sh
cd /Users/user/Documents/flutter_project/flashdrop_ai
firebase emulators:start --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop --import .demo-data --export-on-exit .demo-data
```

Wait for “All emulators ready”. Open a second Terminal window and run:

```sh
cd /Users/user/Documents/flutter_project/flashdrop_ai
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 node test/seed_pilot.js
flutter run -d chrome --dart-define=PILOT_SANDBOX=true
```

Keep both windows open. Use `shopper@example.test` and password `sandbox-only-123` to sign in. These are disposable demo credentials; do not enter real personal information.

## Suggested presentation

1. Browse products, open their details, and show that reviews are labelled as samples. Try search and the demo shopping assistant.
2. Open Groups. Some demo offers already have one sample shopper: joining a 1/2 offer completes it. Open Orders and select the group checkout.
3. Enter fictional delivery details, choose cash on delivery or simulated online payment, review the test delivery quote, and confirm. Show the order in Orders.
4. Sign out and sign in as `merchant@example.test` with the same password, selecting Sell. Show the merchant's order acceptance and packing, then sign back in as the shopper to see its updated status.

The emulator exports demo data on a normal shutdown and reloads it on the next start. An unexpected shutdown can lose changes since the last export. The seed command can be repeated. Expiry scheduling and real delivery tracking are not active; Razorpay test checkout is available only for regular baskets, not group orders.
