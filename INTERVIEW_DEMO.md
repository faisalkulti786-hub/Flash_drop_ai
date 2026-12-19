# FlashDrop interview demo

This demo runs on disposable local Firebase emulator data (`demo-flashdrop`). Reviews, group payments, and delivery quotes are simulated — no live money is collected and no real delivery is dispatched.

## 1. Start the local emulators & seed all 7 accounts

Terminal 1:

```sh
firebase emulators:start --config firebase.emulator.json --only auth,firestore,functions,storage --project demo-flashdrop --import .demo-data --export-on-exit .demo-data
```

Wait until all emulators report ready, then in Terminal 2:

```sh
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 node test/seed_pilot.js
flutter run -d chrome --dart-define=PILOT_SANDBOX=true
```

### Demo accounts (password: `sandbox-only-123`)

- `shopper@example.test` — Customer
- `shopper2@example.test` — Customer (pre-joined neighbour for sample group offers)
- `merchant@example.test` — Approved Merchant (`FlashDrop Central Dark Store`)
- `picker@example.test` — Active Store Picker (scoped to the dark store)
- `rider@example.test` — Approved Online EV Rider
- `support@example.test` — Active Support Agent
- `admin@example.test` — Active Admin

## 2. Suggested walkthrough (6 RBAC roles)

1. **Shopper (`shopper@example.test`, or tap `Explore demo` in sandbox mode)**
   - Show the ETA badge, dynamic category chips, product search/copilot, favorites, and restock alerts.
   - Add items to the shared basket (live count badge on the `Shop` tab), apply a coupon (`WELCOME50`, `FLASH10`, or `FREESHIP`), adjust tip/substitution preference, and inspect the itemized bill breakdown (MRP savings, delivery/handling/surge fee).
   - Open **Groups** to show live countdown offers where `shopper2@example.test` already holds 1/2 seats; joining completes the drop and creates a checkout draft in **Orders**.
   - Place a COD or simulated online order, then show the live order tracking timeline and delivery OTP (distinct from the merchant/rider pickup code).
2. **Merchant (`merchant@example.test`)**
   - Sign in; `RoleSwitcherStrip` unlocks **Sell** automatically from the server-verified `merchant_accounts` document.
   - Accept the incoming order, show catalog stock/aisle/bin metadata, and inspect group campaigns.
3. **Picker (`picker@example.test`)**
   - Switch to **Pick** to walk through the merchant-scoped packing queue (`accepted` → `picking` → `ready_for_pickup`) with pickup-code handoff readiness.
4. **Rider (`rider@example.test`)**
   - Show online availability, open dispatch acceptance, pickup-code verification vs customer delivery OTP handoff, and COD ledger / earnings view.
5. **Support (`support@example.test`)**
   - Open **Support** to view ticket threads, filter status, reply to a shopper ticket, and review resolution actions.
6. **Admin (`admin@example.test`)**
   - Open **Admin** and tour the 7 tabs: `Overview`, `Approvals`, `Staff RBAC`, `Config` (fees/surge/coupons/banner), `Orders` (moderation/refunds/group offers), `Deletions` (account deletion execution), and `Audit`.

## Notes

- Role switching is strictly server-verified: signing in never accepts a client-chosen role, and revoking a role mid-session shows `RoleAccessDeniedView`.
- Non-sandbox `Explore demo` runs an offline guest preview with sample `CustomerShop` data and clearly labelled `Preview mockup` views for Merchant/Rider.
- Razorpay test mode applies only to regular basket checkout when test credentials are configured locally; live keys are rejected.
- Scheduled group expiry and production deployment/monitoring are not active in the local emulator demo.
