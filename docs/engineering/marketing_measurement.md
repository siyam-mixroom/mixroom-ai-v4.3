# Marketing measurement

The mobile app uses Firebase Analytics and Meta App Events alongside PostHog. Firebase apps in project `mixroom-marketing` use the Android package and iOS bundle ID `com.mixroom.mixroomapp`. `MarketingService` initializes both providers on mobile and follows the existing analytics and diagnostics preference, including when that preference changes. Meta automatic event logging and advertiser-ID collection remain disabled; app activation and completed registration are sent explicitly. Firebase's automatically collected events include `first_open` and eligible `in_app_purchase` events.

A completed profile signup sends Firebase `sign_up` and Meta `fb_mobile_complete_registration` once per provider and account on the device. The event fires only after the profile update succeeds. It does not send email, name, or purchase tokens. The Android Google Services plugin processes `google-services.json` into native resources so Analytics can identify the app at startup. The iOS target bundles `GoogleService-Info.plist`. Explicit Flutter Firebase options match those registered apps.

## Release verification still required

- Confirm the Meta app's Android package, iOS bundle ID, app-store URLs, and ad account settings in its developer dashboard. The business portfolio listed no assigned app administrator during the initial check.
- GA4 DebugView received `first_open`, `session_start`, and a completed `sign_up` from the corrected Android emulator build. An iOS simulator launch with `-FIRDebugEnabled` produced `screen_view` and a completed `sign_up` in GA4 DebugView. The iOS Meta signup call returned successfully, but its delivery was not confirmed. Still verify iOS install in GA4, the app events in Meta Test Events, and that events stop when analytics is turned off.
- Paid subscription conversion tracking has a local app implementation for user-initiated Apple and Google mobile purchases. The backend evidence lookup was deployed on 2026-10-27, but the app changes are not released and the path has not been verified end to end. The backend requires store-verified initial paid evidence, and the app sends `paid_subscription` to Firebase and `Subscribe` to Meta in the background. Restore callbacks, plan changes, zero-value charges, sandbox and stale events are excluded. The current delivery has device-local deduplication only and no durable retry of a failed evidence lookup; it does not yet cover web billing. Do not treat it as complete until those limits are addressed and the real store-to-provider flow is tested.
- `sign_up` is marked as a GA4 key event with no default monetary value. Confirm Google Ads conversion actions and deduplication for first opens, signups, and paid subscriptions with the campaign owner. Google Ads account `502-718-4448` was already linked to the Firebase project and GA4 property `G-K3YWYV43N3` when checked.
- Verify store privacy disclosures and complete the repository release checklist before submission. Play Console showed version code 70 as the latest uploaded bundle on 2026-10-27; the local Android release uses code 71. Recheck availability before uploading because another release could use it first. The owner handles store updates and submission.

The website's GA4, Google Ads, and Meta Pixel tags load after the visitor accepts optional cookies; cookie settings remain available in the footer. The public `robots.txt` and `sitemap.xml` are deployed, but Search Console and Naver submission and indexing status still require access to the existing properties. The Windows website download serves the supplied unsigned CircleCI tester installer; see `docs/WINDOWS_DISTRIBUTION.md`.

The mobile Firebase and Meta SDK implementation above does not send desktop app
events. Website download clicks include macOS and Windows, subject to the
website cookie choice; a website download click must not be counted as a
completed desktop install.

## Paid transaction evidence

The billing service already verifies store purchases, but its active entitlement
and client-supplied list price are not proof of payment. For Apple signed
transactions, use the verified transaction's `price`, `currency`,
`offerDiscountType`, `transactionId`, environment and revocation fields. For
Google Play, use the verified subscription line item's
`latestSuccessfulOrderId`, then retrieve that order with `orders.get`; match
the order, purchase token and product and inspect its processed state and line
item total. Do not infer a successful charge from the deprecated
`latestOrderId`, which can refer to a pending or declined order. The existing
production service-account credentials authenticated to the Orders API during
a non-existent-order probe on 2026-10-27; a 404 does not prove access to a real
order or validate the order data.

Before relying on conversions, verify first paid subscriptions, restores,
refunds, deferred changes and renewals in the actual store sandboxes. Production
conversion events must exclude sandbox transactions. Use durable,
transaction-scoped idempotency across devices and preserve the user's current
analytics preference; never put provider secrets or raw purchase tokens in
events. The current background lookup is best effort and may miss events if the
app exits or the provider is unavailable.

The catalog's Starter entries contain a 30-day trial field; that metadata does
not establish whether Apple, Google or Paddle actually offers a trial. Check
the provider's live offer configuration before describing it as available.

`initial_paid_transaction_evidence` extracts an initial paid Apple signed
transaction and its store-reported value, excluding sandbox, zero-value,
revoked and renewal transactions.

`fetch_paid_order_evidence` retrieves and validates a processed Google Play
order and its paid amount. `fetch_first_paid_order_evidence` accepts an initial
charge and excludes renewals and linked plan changes. These helpers reject sandbox
purchases, absent successful-order IDs, refunds and mismatched orders. They
are connected to the background mobile evidence lookup but not verified with
actual store orders; they do not themselves deduplicate or emit a conversion.

The existing PostHog `subscription_started` event is generated on entitlement
verification and can include client-supplied list price. It is not evidence of
a new paid subscription and must not be used as the marketing conversion.

## Billing deployment on 2026-10-27

Only production `BillingApiFunction` was updated, using the current production
package as the baseline. The update preserved all package contents except the
three paid-evidence files and did not update the CloudFormation stack, function
configuration, IAM or the other functions. The original package was rebuilt
with the exact deployed SHA-256 and retained locally as a rollback copy. The
candidate passed 70 billing tests against the production baseline; Lambda
reported a successful update and the expected package hash, and unauthenticated
Lambda and API Gateway smoke requests returned 401. Authenticated purchases,
store orders and conversion delivery were not exercised in production.

This targeted Lambda code update is outside CloudFormation's stored artifact.
A subsequent stack deployment can overwrite it unless the equivalent changes
are included in that deployment. The production handler contained other changes
that were preserved in the targeted package; reconcile those changes before any
full-stack deployment.
