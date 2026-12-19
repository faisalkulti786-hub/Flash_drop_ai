# FlashDrop launch readiness

Status: development demo, not ready for real orders or public release. The demo Firebase project is `demo-flashdrop`; the separate cloud project is `flashdrop-ai`. Do not move demo products, fictional reviews or local test accounts to the cloud as real data.

## Required work

- **Firebase:** prepare separate staging and production configurations, deploy and verify the trusted backend and access rules, and test the existing cloud project without disrupting its current data. Configure scheduled group expiry and monitoring.
- **Marketplace:** onboard real merchants and verify their identity and product information. Replace sample products, stock, prices and fictional reviews with genuine data. Test inventory and group transactions under concurrency.
- **Payments:** finish and verify Razorpay test checkout for regular and group orders, callbacks, webhooks, duplicate handling, reconciliation, cancellation and refunds. Confirm merchant account activation and use secure server-side secret management. The current gateway rejects live keys; test checkout is local and is not production-ready.
- **Delivery:** merchants arrange delivery. Implement merchant-defined service areas and delivery charges presented before confirmation, authorised assignment and fulfilment status updates, failed-delivery handling and access controls for customer information. The current demo delivery quote and status are simulated.
- **Operations:** complete merchant and rider access, admin controls, support, account deletion, notifications, monitoring, backups, retention and incident response. The current deletion feature records a manual request only.
- **Release:** conduct security and end-to-end testing, check mobile signing and distribution, review tax and invoicing, consumer obligations, privacy, merchant agreements and any category-specific licensing with qualified professionals.

## Current commercial decisions

The intended first city is Kolkata; the initial neighbourhood is not yet selected. Each merchant arranges delivery and provides the delivery charge before customer confirmation. Group participants pay or choose cash on delivery after a group succeeds. If it fails, no orders are created. Successful shoppers have 24 hours to check out; after that their own reserved item is released. Merchant prices include applicable taxes.
