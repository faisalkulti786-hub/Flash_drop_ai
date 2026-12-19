# FlashDrop AI

FlashDrop is a quick-commerce and group-buying marketplace app built with Flutter and Firebase. **It is currently under active development — do not use it for real orders, live payments, or real personal information.**

The guest demo runs completely offline with sample inventory and order previews. The full multi-role marketplace backend, RBAC workflows, and operations studios run in a disposable local Firebase emulator sandbox (`demo-flashdrop`), separate from the `flashdrop-ai` cloud project.

## Run the local sandbox

Requirements: Flutter SDK, Firebase CLI, Java, Node.js 22, and npm. Emulator state is stored in `.demo-data` on normal shutdown.

```sh
flutter pub get
cd functions && npm ci && cd ..
firebase emulators:start --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop --import .demo-data --export-on-exit .demo-data
```

In a second terminal, seed the 7 disposable accounts, sample catalogue, coupons, and demo group offers, then launch the app:

```sh
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 node test/seed_pilot.js
flutter run -d chrome --dart-define=PILOT_SANDBOX=true
```

Android emulators connect via `10.0.2.2`; physical devices require a reachable emulator host.

### Seeded sandbox accounts (password: `sandbox-only-123`)

These accounts are **emulator-only fixtures**. Never reuse real passwords or personal data.

| Role | Email | Access granted by server document |
| --- | --- | --- |
| Customer | `shopper@example.test` | Shop, group buys, checkout, orders, saved addresses, support |
| Customer (Group Neighbour) | `shopper2@example.test` | Pre-joins select open group offers |
| Merchant | `merchant@example.test` | Approved store studio (`FlashDrop Central Dark Store`) |
| Picker | `picker@example.test` | Active store picker workbench scoped to the seeded store |
| Rider | `rider@example.test` | Approved online EV delivery partner studio |
| Support | `support@example.test` | Active support ticket console |
| Admin | `admin@example.test` | Active 7-tab admin console |

Client UI selections never grant privileged roles. `RoleSessionController` resolves access exclusively from server-managed Firestore account docs (`merchant_accounts`, `picker_accounts`, `rider_accounts`, `support_accounts`, `admin_accounts`) and `Hub` guards revoked roles mid-session with `RoleAccessDeniedView`.

### Optional Gemini demo assistant

Run `./scripts/configure_gemini_test.sh` to supply a local Gemini API key for the sandbox shopping copilot, then restart the emulators. Requests are rate-limited per account, and returned product IDs are validated against the approved in-stock catalogue. Voice input uses browser speech APIs where available.

## Quick-commerce & multi-role capabilities

- **Shopper (`Customer`)**: ETA badge, dynamic category chips, store selector, voice search / copilot, product favorites and restock alerts, live group-buy countdown cards, shared `CartController` with cart count badge on `Shop`, coupon pills (`WELCOME50`, `FLASH10`, `FREESHIP`), itemized bill breakdown (MRP savings, delivery/handling/surge fees, small-cart fee, rider tip), substitution preferences (`replace_similar`, `refund`, `call_me`), live order tracking timeline, separate delivery OTP display, and saved addresses/support/notifications.
- **Merchant (`MerchantStudio`)**: Store status & prep controls, order desk (accept/reject/hand off/cancel), product catalog CRUD with image uploads, low-stock thresholds, aisle/bin metadata, and group-offer creation.
- **Picker (`PickerStudio`)**: Merchant-scoped picking queue (`accepted`, `picking`, `ready_for_pickup`) with aisle/bin guidance and pickup-code handoff separation.
- **Rider (`RiderStudio`)**: Online/offline availability toggle, optional GPS updates, open dispatch acceptance, pickup-code verification and delivery OTP completion, failed-delivery handling, earnings view, and cash-on-delivery (COD) ledger tracking.
- **Support (`SupportConsole`)**: Ticket filtering/search, threaded replies, status management, and goodwill credit actions (admin-gated where restricted).
- **Admin (`AdminStudio`)**: 7-tab console — `Overview`, `Approvals` (merchant/rider review), `Staff RBAC` (admin/support/picker provisioning), `Config` (platform fees, surge, banner & coupons), `Orders` (moderation, refunds & open group offers), `Deletions` (account deletion request execution), and `Audit` (audit log feed).
- **Guest demo**: Non-sandbox offline preview keeps sample `CustomerShop`, static preview mockups (clearly labelled `Preview mockup`) for Merchant/Rider UI, and in-memory order previews.

## Honest status & limitations

- **No live money or real fulfillment**: Regular checkout supports Razorpay **test mode** only (live keys are rejected in `razorpay_gateway.js`); group checkout uses simulated payment / COD only. Delivery quotes and tracking statuses are simulated in the sandbox.
- **Not production-deployed**: The updated backend rules, Cloud Functions, composite indexes, and multi-role UI have not been deployed to or approved on `flashdrop-ai`.
- **Operations pending**: Scheduled group-expiry jobs, real alerting/monitoring, webhook reconciliation, merchant/rider KYC verification, tax invoicing, and legal/security reviews are still required before any real pilot.

## Checks & verification

```sh
flutter analyze
flutter test
cd functions && npm test && npm audit --omit=dev && cd ..
firebase emulators:exec --config firebase.emulator.json --only auth,firestore --project demo-flashdrop "node test/group_rules_smoke.js"
firebase emulators:exec --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop "node test/group_backend_smoke.js"
```

Note on this environment: Flutter/Dart SDK is not installed on the current Windows machine, so `flutter analyze` and `flutter test` must be run on a workstation or CI runner with Flutter SDK installed. Backend Node.js unit tests (`cd functions && npm test`) and JSON/structural checks can run locally with Node.js 22. Emulator smoke tests require Java and Firebase CLI.

Never commit real secrets or live Razorpay keys to source control, client bundles, test fixtures, or chat.
