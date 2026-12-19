# FlashDrop launch readiness

Status: **development sandbox — not ready for real orders, live payments, or public release.**
The disposable local emulator project is `demo-flashdrop`; the separate cloud project is `flashdrop-ai`. Do not import emulator fixtures, fictional reviews, or `@example.test` accounts into production.

## Implemented in sandbox (not yet deployed or production-certified)

- **6-role RBAC architecture**: server-verified access for `customer`, `merchant`, `picker`, `rider`, `support`, and `admin` across Firestore account docs, Cloud Functions guards, and client `RoleSessionController` / `RoleAccessDeniedView` mid-session revocation handling.
- **Quick-commerce checkout & fulfillment**: shared cart, coupons (`WELCOME50`, `FLASH10`, `FREESHIP`), itemized fees (delivery, handling, small-cart, surge, tip), substitution preferences, favorites/restock alerts, live tracking timeline, separated pickup code vs delivery OTP handoff, picker packing queue, rider dispatch & COD ledger.
- **Operations & governance UI**: threaded support console (with goodwill credits), 7-tab admin console (`Overview`, `Approvals`, `Staff RBAC`, `Config`, `Orders`, `Deletions`, `Audit`), deletion execution callable, refund flows, and audit log.
- **Composite indexes**: `firestore.indexes.json` includes `group_offers (merchantId ASC, createdAt DESC)` alongside existing order, product, group, support, approval, deletion, dispatch, and review indexes.

## Required before any real pilot or public launch

- **Firebase & environments**: separate staging and production configs, deploy and verify Firestore rules, Storage rules, `firestore.indexes.json`, and Cloud Functions on `flashdrop-ai` without disrupting existing data. Enable scheduled group-expiry jobs, backups, and alerting.
- **Marketplace & inventory**: onboard verified merchants with real identity/licensing checks, genuine stock, pricing, images, and reviews. Load-test inventory and group-offer reservation transactions under concurrency.
- **Payments & reconciliation**: complete end-to-end verification of Razorpay checkout (regular and group orders), server webhooks, idempotency/duplicate handling, settlement reconciliation, cancellation, and refund workflows. `razorpay_gateway.js` intentionally rejects live keys today; production payment activation requires explicit approval and secure secret management.
- **Delivery & safety**: replace simulated delivery quotes and local tracking with merchant-configured service zones, fees disclosed pre-checkout, real-time rider location privacy controls, and SLA/failed-delivery escalation procedures.
- **Operations & compliance**: complete end-to-end testing of account deletion across Auth/Firestore/Storage, notification delivery, retention policies, incident response, privacy notices, tax/GST invoicing, consumer disclosures, and merchant/rider agreements with qualified professionals.
- **Quality gates**: run `flutter analyze`, `flutter test`, `cd functions && npm test && npm audit --omit=dev`, `node test/group_rules_smoke.js`, and `node test/group_backend_smoke.js` (plus device signing/build checks) in a CI environment equipped with Flutter SDK, Java, Node.js 22, and Firebase CLI.

## Commercial decisions (draft)

Intended first launch city is Kolkata (initial neighbourhood TBD). Merchants fulfill delivery with fees shown prior to confirmation. Group participants complete checkout after a group reaches target (24-hour checkout window; expired reservations release stock automatically once scheduling is enabled). Prices include applicable taxes.
