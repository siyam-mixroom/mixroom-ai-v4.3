# Annual subscription release handoff

## Ready configuration

Production catalog configuration was applied and read-back verified at 2026-10-14T06:32:53.905518+00:00. Eight records were written atomically in `mixroom-catalog-mappings-prod`: two yearly product definitions/prices, two annual Paddle offers, two replacement Apple offers, and two direct Apple purchase lookup mappings. Monthly products, existing subscriptions, historical store IDs and other tiers were not changed.

| Tier | KRW/month | KRW/year | USD/year | Apple annual ID | Google annual ID |
| --- | ---: | ---: | ---: | --- | --- |
| Starter | 6,600 | 71,000 | 54 | `mixroom_starter_yearly_apple` | `mixroom_starter_yearly` |
| Producer | 29,000 | 310,000 | 214.99 | `mixroom_producer_yearly_apple` | `mixroom_producer_yearly` |

Production Paddle annual IDs:

- Starter: `pri_01m4w0a24kz0fw30apm8q72h44`
- Producer: `pri_01m4w08kbxnkc8tyqaw5cv2x9a`

Live provider checks completed without purchases:

- Paddle: all four monthly/yearly prices are active, use the correct billing cycles, and have KR overrides matching the table. The KR pricing-preview API returned final tax-inclusive totals of 6600, 29000, 71000 and 310000 KRW.
- Google Play: all four product IDs have ACTIVE base plans, South Korea availability enabled, P1M/P1Y durations, and matching KRW prices.
- Apple: product IDs and KRW prices match the user's App Store Connect confirmation. Store purchases and Apple approval have not been verified through a purchase. The new Apple products still need review submission.
- Backend: all eight production records were read back and matched the prepared values. Existing historical Apple and Google purchase lookup records were preserved.

## Code behavior

The app account page and home plan carousel display each exact product's localized StoreKit/Google Play price. Store prices take priority over language, region hints and catalog estimates. If a mobile store price is missing, no web-price estimate appears and store purchase actions wait until that price loads. Account refresh retries product loading. Current subscription management remains available.

The root website, /home, /app-home, /tablet-app-home, /web2.0 and pricing preview use the table's web prices. Language and region are independent. KR monthly routes to Toss; KR yearly routes to Paddle. Other regions route to Paddle. Toss annual checkout, confirmation and plan changes remain rejected. Missing annual Paddle configuration cannot fall back to a monthly price.

Starter KR saves 10.35%; Producer KR saves 10.92%. Annual cards calculate rounded 10%/11% labels and cross out twelve monthly payments. The billing pill retains its historical generic Save badge. USD prices remain unchanged; Producer USD savings are 10.42%.

Existing Paddle subscribers can preview and confirm a same-tier interval change with immediate proration and payment-failure protection. Google retains the existing deferred interval-change policy; Apple timing follows the subscription group. Existing Toss/store subscriptions cannot create a concurrent Paddle subscription. Legacy Apple yearly IDs remain restorable.

## Remaining release actions

1. Deploy the backend code from this branch. Catalog configuration is already applied; no additional catalog-dashboard edits are needed.
2. Publish the website branch from the sibling Mixroom-website repository.
3. Build/upload the updated iOS and Android app versions. Keep the current bundle/package IDs and product IDs. Check build arguments do not override the Apple yearly IDs or disable purchases/account billing.
4. Submit both new Apple annual subscriptions for review with the appropriate app submission and their required metadata/screenshots. Keep the configured subscription group, one-year durations, territories and current offer policy. Do not advertise approved availability before Apple accepts the products.

No code deployment, app upload, Apple submission or purchase was performed by this agent. Earlier automated checks passed; the latest user-requested completion used direct provider/catalog inspection rather than rerunning suites. End-to-end purchase/restore behavior still depends on the deployed build and provider acceptance.

## Catalog maintenance

`backend/app_api/scripts/configure_yearly_paddle_prices.py` now prepares all eight annual records above. The default is a local dry run. `--apply` performs an atomic transaction, compares inspected records to prevent overwriting concurrent edits, and preserves unrelated settings. It does not create provider products, deploy code or migrate existing subscribers. It requires the declared boto3 dependency for writes.

Production configuration is already applied. To regenerate the same local preview:

```sh
python3.12 backend/app_api/scripts/configure_yearly_paddle_prices.py \
  --table mixroom-catalog-mappings-prod \
  --starter-price-id pri_01m4w0a24kz0fw30apm8q72h44 \
  --producer-price-id pri_01m4w08kbxnkc8tyqaw5cv2x9a
```

Sandbox uses separate Paddle price IDs and credentials. Production price IDs cannot be used with sandbox test cards.

## App UI completion, 2026-10-25

Merged current app main into `pro-97-yearly-subs` before completing the UI. Account and Home each have one fixed Monthly/Yearly glass pill beneath the carousel. Switching it updates the displayed total, cadence and purchase action for both Starter and Producer together. Prices align with the left edge of the card content. Other tiers retain their existing billing options. The saving badge uses the matching store products' numeric prices and currency on mobile, and regional catalog prices on desktop; it rounds down and disappears when a reliable comparison is unavailable. Storefront product loading now starts on Home, before Account has been opened.

Home carries the chosen product into the account billing screen, preserving its interval and revealing its card. That screen reuses the existing account purchase, subscription-change, restore and verification handlers. iOS uses the replacement Apple annual IDs above; Android uses the published Google annual IDs. Desktop creates a web checkout session with the selected product code. Regional web estimates now follow region rather than UI language.

The sibling website PRO-97 branch also includes current website main. Its merge preserves the latest device/manual theme behavior and below-card billing pill. The root and `/home` each have one billing selector; the annual “coming soon” guard introduced on main was removed, and both annual Paddle price IDs were filled in. Annual checkout still requires backend-provided transaction/items and cannot fall back to a monthly price.

Verification during this pass: all 930 app API tests, 35 Flutter IAP/service tests, the account UI suite, phone/desktop rendering at normal and 200% text, and 92 website annual/project-link tests passed. Flutter analysis reports existing unused declarations and async-context/style findings in these large screens; no compile errors were reported. Test purchases use fake store/provider adapters. No authenticated store sandbox purchase, release build upload, backend deployment, website publication or remote branch push was performed during this pass. Apple review submission and device sandbox purchase/restore checks remain release requirements.

## Purchase-to-entitlement audit, 2026-10-25

Read-only production inspection confirmed that the four annual Apple/Google purchase lookup records resolve to the correct `starter_yearly` or `producer_yearly` product and plan. Apple replacement offers are enabled. Google uses the built-in offers plus its existing direct purchase mappings. Billing/IAP/enforcement feature flags are enabled, the projection worker is enabled, and its queue reported no visible or in-flight backlog. The deployed billing/projector functions still date from September 9; this branch's backend changes are not deployed.

New tests run the actual purchase-verification API, provider normalization and entitlement projector for both yearly tiers on both stores, faking only provider signature/network responses and persistence. They check the exact product, plan, provider expiry, storage/AI access, replay idempotency, revoked Apple purchases, pending Google purchases and cross-account rejection. Flutter tests now exercise all four store product IDs through the real entitlement client, including delayed activation and projection timeouts.

The audit found and fixed two edge cases: the app previously announced success before asynchronous projection necessarily finished; it now waits for the verified personal entitlement, or reports that access is still syncing and retains the verification retry. Google purchases awaiting payment previously normalized to a status that could grant access; verification now rejects pending payment before writing billing events/links. Google purchase completion now waits for successful verification/access synchronization.

All 103 affected Flutter tests and 934 backend tests passed. These checks do not replace an authenticated store purchase: no store checkout, real receipt signature validation or provider renewal was exercised in this audit. Deploy the updated backend and app, submit/approve the Apple annual products, and keep real sandbox purchase/restore verification on the release checklist.

Read-only Sentry check: [MIXROOM-APP-EY](https://mixroom.sentry.io/issues/7806757679/) recorded two production Google verification failures on October 22. The inspected event requested `mixroom_producer_monthly` for the correct Android package and Google returned HTTP 400 (`Invalid Value`) before normalization/projector access changes. The purchase token is filtered from Sentry, so the exact rejected input and whether it came from a genuine checkout cannot be established. This is a verification failure, not evidence of an incorrect yearly entitlement. No Sentry issue state was changed.


## Selective production deployment, 2026-10-25

The user authorized deploying only this PR's yearly billing changes while preserving other backend work. The deployment starts from each function's freshly downloaded production ZIP, then applies the nine yearly-related source-file diffs from `origin/main..d9484dd3`. It excludes feedback pagination and all other branch/backend changes. Every other archive entry retains identical contents. The live September 9 and October 13 package baselines each passed 131 focused billing/provider/projector tests with the patch applied.

The target functions are Billing API, Billing Catalog API, Webhooks, Projector, Reconcile, Entitlement API and Admin Billing API. Deployment uses fresh AWS revision guards, checks that source/configuration still match the inspected baseline, and retains immutable AWS rollback versions plus the original ZIPs under `/tmp/pro97-selective-deploy`. It changes code only; it does not deploy the SAM stack, change environment variables/IAM/routes/tables, or rewrite billing catalog records. The two live Paddle yearly prices were independently verified as active annual USD prices of 5400 and 21499 minor units.

### EY production investigation and follow-up

The deeper trace supersedes the initial token-replay limitation above. Both [MIXROOM-APP-EY](https://mixroom.sentry.io/issues/7806757679/) events came from Android `1.4.1+68` on one account requesting `mixroom_producer_monthly`. CloudWatch shows three verification attempts on October 22 at 13:17:11, 13:17:37 and 13:17:41 UTC. Each failed at Google's subscription lookup with HTTP 400 `Invalid Value`, before purchase linking, event persistence or entitlement projection. Two attempts reached Sentry; all three appeared in request logs.

The account has its default Free entitlement (`source_subscription_id=free-default`), zero admin override records, zero subscriptions, zero purchase-token links and zero billing events. `free_entitlement()` itself sets `source_provider=admin_grant`, so that label does not indicate an employee-provided paid plan. There is no recorded admin-paid grant supporting that hypothesis. No Google webhook appeared in the inspected 20-minute request window. These records do not prove whether the customer was charged.

Although Sentry filtered the named token fields, an HTTP URL breadcrumb retained the token. The token was recovered privately and replayed through Google's current subscription API, legacy subscription API and one-time-product API. All three returned HTTP 400 `Invalid Value`. The real production service account can read all four Starter/Producer monthly/yearly products and each base plan is ACTIVE. The configured package matches Android, and the Flutter adapter supplies `purchase.purchaseToken`. Thus the observed failure is Google's rejection of the supplied proof, not a failure to project an already verified purchase. Google's generic rejection does not establish precisely why the token is invalid or whether a charge occurred. No valid Google order number was available.

Two reproducible backend defects were fixed: recognized invalid-token/mismatch responses now return actionable HTTP 422 rather than retryable 502, and purchase tokens in Google API URL paths are scrubbed from Sentry events. Unknown upstream errors, authentication/permission errors, throttling and server failures retain their existing gateway-error visibility. Production Sentry initialization also disables local-variable capture and request-body capture on the three patched functions. The client regression confirms that 422 does not queue endless verification retries, acknowledge the purchase or announce success. Successful verified purchases still use the existing activation path.

The follow-up deployment changes only `common/google_play.py` and targeted Sentry handling in the exact live Billing API, Webhooks and Reconcile packages. All 24 other app API functions and every function configuration remain unchanged; rollback version 2 retains the annual-billing baseline for each function. The source branch preserves main's broader Sentry filtering and adds the URL scrub there. Tests passed: 939 backend tests, 42 Flutter purchase-flow tests, and 83 focused tests against the actual production-based candidate plus Sentry initialization checks.

After deployment, the original rejected token was replayed through the live billing handler. It returned 422 with restore/support guidance; the entitlement stayed identical and no purchase link was created. No purchase, acknowledgment, refund, manual grant or Sentry issue-state change occurred. [Sanitized follow-up evidence](evidence/pro97_ey_trace_20261025.json) contains no account identifiers, purchase tokens or credentials. A valid order number or fresh recognized store proof remains necessary to settle the individual customer's charge status. Successful real store checkout/restore remains untested.

Deployment completed successfully: exactly seven code packages changed, all 20 other app API functions remained unchanged, and every function configuration hash stayed identical. Live smoke checks passed: unauthenticated billing requests return 401; the catalog returns the six correct annual Apple/Google/Paddle offers; annual Toss offers stay disabled; the projector accepts an empty batch. [Sanitized deployment evidence](evidence/pro97_billing_deployment_20261025.json) records hashes and rollback versions. Merge this PR before the next full backend deployment so main retains these changes. App release, Apple approval and real store purchase/restore validation remain outstanding.

Google error-code reference: [SubscriptionPurchaseV2 errors](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptionsv2#errors).


### Direct Google Play order check, 2026-10-25

The signed-in company Play Console Order management page was inspected directly. With an empty search, no additional filters and the all-time date range January 1, 2008 through October 25, 2026, it showed exactly 10 orders and disabled next-page navigation. Every order was explicitly labeled `Test:` and dated May 5, 2026. There were no October orders, including October 22. The Monetize dashboard also displayed zero revenue for the recent 28-day period. No refund, cancellation or other account setting was changed.

This provides stronger evidence than the earlier API-only trace: there is no recognized October Google order supporting a successful payment followed by missing entitlement. Existing Producer/admin-granted access also does not explain Google's invalid-token response, which occurs before Mixroom plan lookup. The leading interpretation is rejected purchase proof, potentially stale, malformed or otherwise invalid; Google's generic error does not identify which. No fraud or modified-client allegation is established. Bank-side temporary authorizations were not inspected. Google's [order status documentation](https://support.google.com/googleplay/android-developer/answer/2741495?hl=en) distinguishes processed charges from pending/cancelled orders, and its [API reference](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptionsv2#errors) documents invalid-value errors as commonly associated with invalid/malformed tokens.
