# FlashDrop AI

FlashDrop is under development. **Do not use it for real orders, payments or personal information.** The original app contains sample products and order previews. The newer marketplace backend and screens are available only in a disposable Firebase emulator sandbox; they have not been deployed or approved for a real pilot.

## Run the local sandbox

Requirements: Flutter, Firebase CLI, Java, Node.js 22 and npm. The emulator test project is `demo-flashdrop`, separate from the real `flashdrop-ai` project. Demo data is saved locally on normal shutdown; unexpected shutdowns can lose recent changes.

```sh
cd /Users/user/Documents/flutter_project/flashdrop_ai
flutter pub get
cd functions && npm ci && cd ..
firebase emulators:start --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop --import .demo-data --export-on-exit .demo-data
```

In another terminal, seed disposable accounts and a test offer. Run this once per fresh emulator session:

```sh
cd /Users/user/Documents/flutter_project/flashdrop_ai
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 node test/seed_pilot.js
flutter run -d chrome --dart-define=PILOT_SANDBOX=true
```

The script prints the sandbox-only accounts and password. Never use a real password or personal information in the emulator. Android emulators use `10.0.2.2`; physical devices need an appropriate reachable emulator host and additional setup.

To enable the Gemini demo assistant, run `./scripts/configure_gemini_test.sh` and enter the Gemini API key at its hidden local prompt; then restart the emulators. The server sends the shopping question and approved in-stock demo catalogue to Gemini. It validates returned product IDs and displays prices from the catalogue. Requests are limited per demo account. Voice input uses the browser's speech service, may require internet access and microphone permission, and is not available in every browser. Do not enter real personal data into the demo.

## Current implementation

- Sandbox: approved merchant products, product-image uploads and group offers; transactional stock reservation; joining and leaving; success drafts and expiry; simulated delivery quotes and cash-on-delivery orders; merchant acceptance, packing and cancellation; private profile, support and in-app updates.
- The test-only quote uses a simulated fee and no real delivery is dispatched. Regular basket checkout can open Razorpay in test mode after local credential setup; a test order was created, but the full Razorpay payment flow still needs end-to-end verification. Group checkout uses simulated payment only. No live money is collected.
- The legacy non-sandbox app remains a prototype with sample inventory, community-interest groups and saved order previews. It is not a live purchasing system. Customer profile changes and the new backend rules are not deployed to `flashdrop-ai`.
- The local emulator does not automatically run the scheduled expiry job. Maintenance logic is tested directly; real scheduling, alerting and operations remain to be configured.
- The application has not completed production security review, account-deletion processing, payment reconciliation, merchant verification, delivery integration, legal review or end-to-end release testing.

## Checks

```sh
flutter analyze
flutter test
cd functions && npm test && npm audit --omit=dev
cd ..
firebase emulators:exec --config firebase.emulator.json --only auth,firestore --project demo-flashdrop 'node test/group_rules_smoke.js'
firebase emulators:exec --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop 'node test/group_backend_smoke.js'
```

Firebase Functions deployment and secret management require appropriate project configuration and may incur charges. Never put real Razorpay secrets in source code, client apps, test fixtures or chat. Production payment activation requires explicit approval.
