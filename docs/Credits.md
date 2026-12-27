# Shared credit accounting

Implements the app portion of [#200](https://github.com/twodayslate/NetUtils/issues/200). Prices, grants, and service charges are centralized in `CreditCatalog.swift`; USD assumptions are documented in [CreditPricing.md](CreditPricing.md).

Settings uses native inset grouped sections and starts with a Credits section showing the wallet balance and a direct Balance & Plans link to the shared store. That store includes packs, subscriptions, migration details, and restore/manage actions without selecting a provider. Settings → Usage includes the provider-specific history and API key editors. Removing a key warns about enabled schedules that can spend credits for that provider.

## Purchases and migration

Only verified StoreKit transactions enter the grant planner. Pack receipts use individual transaction IDs. Subscription installments use the individual renewal transaction ID plus installment index, so renewal transactions sharing an original ID still grant independently. Lifetime conversion uses the original purchase ID. Each receipt retains its original amount if future catalog configuration changes.

The fixed migration cutover is December 23, 2026, 00:00 UTC. Completed subscription periods before that date receive no historical backfill. A paid interval spanning cutover receives its current installment. Annual subscriptions grant on the purchase anniversary each month in UTC, anchored to the original day to handle month ends. Launch, foreground refresh, restore, live updates, and an anniversary timer reconcile eligible installments. Reopening after a gap catches up installments from all eligible renewals, including expired paid periods.

Purchased and granted credits do not expire after cancellation or subscription expiration. Billing failures do not create a new verified renewal and therefore do not create extra credits. A refund or revocation reverses its grants; if already spent, the wallet can be negative and future purchases repay that amount. Annual refunds also record revocation for future installments. Stale transaction delivery cannot undo a recorded refund.

A deferred duration change returns the existing plan's transaction. A verified result for a different plan in the requested subscription group and the same wallet completes checkout. The app reconciles the old plan through the normal receipt refresh. The new plan receives credits at renewal. An unavailable subscription status during this change cannot create an approval request for the new plan.

The app includes finished consumables in StoreKit history using `SKIncludeConsumableInAppPurchaseHistory`. A transaction is finished only after its grant is durably stored. Pending purchases receive no credits. Unverified transactions receive no credits. Failed saves leave transactions unfinished for later reconciliation.

A new credit purchase requires a verified purchase result, [transaction update](https://developer.apple.com/documentation/storekit/product/purchaseresult/pending) or [unfinished transaction](https://developer.apple.com/documentation/storekit/transaction/unfinished). StoreKit testing can expose a signed history entry before approval. Losing the pending request or reaching its timeout never makes that entry sufficient to issue credits. The wallet already holds the balance from finished packs. History still reconciles refunds, legacy conversions and renewals. Later installments on an initial annual purchase require the first grant in the wallet.

### Checkout and delivery

`PurchaseRequestCoordinator` coordinates checkout for each wallet and product. It claims the product in CloudKit before opening StoreKit, even if two devices both show an enabled Buy button. The claim has three possible states.

| State | When it applies | Deadline from checkout |
| --- | --- | --- |
| Checking out | StoreKit has the purchase sheet open | 10 minutes |
| Awaiting approval | StoreKit returned pending | [24 hours](https://support.apple.com/en-us/105055) |
| Verifying | StoreKit returned a signed purchase and the app is still checking subscription status or wallet delivery | 24 hours |

The deadline controls repeat requests only. The app can deliver an approved purchase after the deadline. StoreKit sends no callback for a declined Ask to Buy request.

The device Keychain stores pending requests, requests awaiting upload and outstanding releases. Preferences retain a fallback until the Keychain write succeeds. During an upgrade, the app checks finished receipts first, then publishes unresolved date-only markers for the current wallet with their original deadlines. Only these migrations can create a missing claim. Once checkout confirms an ID, a pending or verification update can only modify that ID. If another device has already removed it, the local receipt check can continue without recreating the shared request, even after relaunch.

When delivery completes, the app saves the release in the same journal update that clears the local request. Even if the shared read failed, it can release the matching local checkout ID. It retries an interrupted release immediately, on refresh and after relaunch. The wallet checks the original checkout ID and, for a delivery, any verification ID on the shared claim. A retry cannot cancel a replacement or a different transaction.

### Reconciling purchases

The app serializes checkout claims, results and cancellations with live updates, foreground refreshes, polling and Restore. The StoreKit sheet runs outside the queue so that updates can arrive while it is open. Each reconciliation combines verified unfinished transactions, current entitlements and history by transaction ID. A refund or upgrade takes precedence over older copies. The app refreshes the wallet and its shared requests before deciding which receipts match a request. It publishes purchase history, owned products and pending requests together in one `PurchaseState` after completing the wallet work.

Every shared read or write returns the wallet's entire request list. If an observed request disappears or changes identity, another device may have finished a purchase since the balance was read. The app checks StoreKit and the wallet again before clearing the pending indicator. This includes a change discovered while starting, cancelling or settling a different product. Only the exact release the app just performed is exempt. When a shared read fails during delivery, the app retries once and keeps polling if the outage continues. This works even on a device that never held the original checkout ID.

If the initial wallet read fails while processing receipts, the app retries once unless signed out. An unidentified wallet leaves the purchase queued. Each receipt produces a `DeliveryOutcome` that controls checkout, transaction completion and the next refresh. A signed purchase with a durable grant reports success even if the shared release needs a retry.

Each confirmed grant or reversal updates an in-memory `DeliveryRecord` keyed by wallet and StoreKit transaction ID. The checkout keeps a reference to that identity after its claim is released. A callback that arrives after foreground delivery can return the recorded result without another wallet read. A newer refund takes precedence, including when approval and refund both precede an Ask to Buy callback. The record tracks which installments were applied, so a new installment still goes through the ledger. The wallet changes its generation on an iCloud account reset, which clears these records. A transient read error preserves the generation. After relaunch the ledger provides durable payment evidence.

If StoreKit still lists a delivery after `finish()`, the app retries immediately and checks again after short delays while it remains queued. Only the acknowledged transaction, product, wallet token and refund or upgrade state qualify. A newer version must go through reconciliation before the app can finish it.

| Outcome | Action |
| --- | --- |
| Granted or already granted | Clear matching requests and finish the delivery. A repeat leaves the balance unchanged. |
| Reversed | Clear matching requests and finish after the wallet records the reversal. |
| Reversal pending | A verified refund cancels the purchase result immediately. Show the balance as unavailable until the ledger records the reversal. Keep the receipt for retry with exponential backoff up to five minutes. A stale grant cannot report success while the reversal is outstanding. |
| Deferred | Leave the transaction unfinished and retry at the first eligible installment. This covers a device clock behind the signed purchase date. |
| Unresolved | Retain the signed checkout for verification, including its shared claim. A failed read or write leaves the delivery available for retry. |
| Rejected | Leave a foreign or ineligible receipt untouched. Release only the associated interactive checkout. |
| History only | Use verified history for display without issuing a new grant or clearing an outstanding request. |

An unresolved read for a current annual plan preserves the next installment date. The app also retries with exponential backoff up to five minutes so that a failure on the due date cannot postpone delivery until the following month. Each retry checks the receipt and wallet again.

StoreKit testing can expose a signed subscription before approval. The app checks subscription status before the first grant, even for direct purchase results. If status is unavailable, an existing, unrevoked grant for that exact receipt in the selected wallet proves prior payment. If reading the grant also fails, history remains unresolved unless another receipt proves a purchase. The app can retain an active indicator only for a verified, unexpired current entitlement whose grant it previously confirmed in the same wallet. A matching balance alone proves nothing about that receipt.

`SubscriptionDelivery` evaluates each paid period independently. A verified renewal or resubscription in the same App Store chain can confirm an earlier unfinished period. For a resubscription or a change of iCloud wallet, the earlier period must have ended by the later purchase date. Each wallet may credit and finish only its own token-bound receipts. A refund reverses only the refunded transaction. Expired periods never restore current access.

A verification request with a known transaction ID matches only that ID in the same wallet and product, even when device and receipt clocks differ. The app matches local and shared requests independently by checkout ID. A migrated date cannot clear a different verification. Approval requests without an ID still check the purchase time to exclude older receipts. Ordinary renewals cannot clear a new request.

While a request is pending, the app also checks for changes to the shared request. If another device already finished the transaction, the app checks for its exact, unrevoked grant in the same wallet, even if the other device never cleared the request. A match clears the request and restores purchase history without adding credits again. Active subscriptions regain their ownership indicator during that refresh. A verified refund clears its matching request after the wallet records the reversal, even when approval and refund both happened while the app was closed. If approval arrives before the purchase sheet returns, the caller sees a completed purchase.

Restore checks verified purchase history independently of the remaining balance. Fully spent credit packs are still recognized as previous purchases without replenishing their spent credits.

Existing access remains available until the conversion grant is durable. The app records completion locally for this access transition; that marker is not the balance or the source of grant deduplication. Existing WHOIS and monapi subscriptions remain honored with affordable allowances at their existing prices; new purchase screens only offer the shared subscriptions. Customers can manage old plans from the credit screen.

## Persistence and accounts

Credit purchases and hosted spending require iCloud and an internet connection. Personal API keys and local/public tools do not require a credit wallet. Existing access awaiting conversion is retained during an iCloud outage.

CloudKit private database custom zones are separated by StoreKit environment. `CloudKitCreditLedgerStorage` atomically saves the wallet balance and each ledger receipt with `ifServerRecordUnchanged`. Concurrent clients re-read after conflicts, so a second reservation cannot consume funds already reserved on another device. Monotonic revisions prevent a delayed response from replacing a newer displayed balance. No iCloud Key-Value Storage balance is used: its conflict model cannot enforce this invariant.

A shared, randomly generated wallet UUID is passed as StoreKit `appAccountToken` on new purchases. Restoring a token-bound purchase into a different iCloud wallet does not regrant it. An iCloud account change clears the visible balance and in-flight generation, creates a fresh storage binding, and reconciles the selected account. Legacy purchases without account tokens can only be deduplicated within their iCloud wallet; monitor migration abuse through the existing gateway controls. Reinstalling preserves the private CloudKit receipts and debits; restore does not replenish previously spent credits.

Restore and background reconciliation skip receipts bound to another wallet without reporting an account-change error. They leave foreign unfinished purchases available for their original wallet to fulfill. Interactive purchases still require a transaction bound to the current wallet; ledger and account-access failures continue to surface as errors.

CloudKit accounting coordinates the app's clients. Existing gateway App Attest and usage monitoring remain in place; the gateway does not independently validate this credit balance. No authentication policy or provider key handling is weakened.

## Charging rules

The glass URL control places its credit indicator and send button below the text field. The indicator shows only the lookup credit cost (for example, “397 credits”) beside a progress ring representing the maximum charge divided by the available balance. The balance and maximum-cost explanation are in the summary sheet; the indicator has no chevron. The ring is green when the balance covers at least two lookups at the estimated cost, yellow when it covers this lookup but not the next, and red when it cannot cover this lookup. A zero or negative paid balance uses the red `exclamationmark.triangle.fill` SF Symbol instead. The ring is empty for a free lookup and dashed when the paid balance is unavailable. Tapping the indicator opens a summary sheet with a native zoom transition. The sheet includes the balance remaining or shortfall, per-tool costs, balance refresh, and a link to credit packs and plans. Send is unavailable when the displayed balance cannot cover the enabled tools; keyboard submission opens the summary instead. Free lookups do not require a credit balance.

The lookup screen shows the maximum cost of enabled hosted tools, including hidden enabled tools, and checks that budget before starting. Each uncached billable operation reserves its configured amount atomically. The reservation becomes a debit only after the response passes HTTP/vendor validation and decoding. A successful empty result is a billable success. Failed responses and decoding failures release reservations. Service cache hits incur no new charge. Preflight still requires the maximum enabled-tool budget even when some responses may be cached.

Concurrent delivery of an identical uncached request shares the provider balance check, provider operation, and reservation. Cache checks and registration of pending requests are serialized, and validated response data enters the cache after payment completes, before the pending request is removed. A later explicit uncached lookup is a new operation. Requests already dispatched can finish successfully after the caller cancels; such validated successes remain charged. A network cancellation or other failed operation releases its reservation. Abandoned reservations expire after 20 minutes. A late failure cannot reverse a committed charge, including when a successful commit's response was lost.

Each shared lookup tracks its active callers. Cancelling one caller preserves the lookup for the others. If all callers cancel before provider dispatch, preflight is cancelled and any unused credit reservation is released. A new caller can start a fresh lookup while an abandoned preflight finishes; its completion cannot remove the replacement's pending request. Once provider dispatch begins, cancellation of callers does not interrupt validation, charging, or caching, but cancelled callers discard the result.

Lost CloudKit confirmations are reconciled using the same operation receipt. If reservation creation fails, the app attempts to release any hold the server may have saved before failing the lookup. If a debit confirmation is lost, reconciliation delivers the validated provider result when the receipt confirms it was committed; otherwise it releases the reservation and reports the error. If CloudKit also prevents reconciliation, abandoned-reservation cleanup remains the fallback.

Queries rejected during credit preflight preserve the previous visible results and do not create history entries. Queries that run tools can still save partial results when an individual tool fails.

Provider balance checks are uncharged. Personal API keys bypass NetUtils credit accounting while retaining existing App Attest and provider balance checks. Provider credits and NetUtils credits are separate units.

## CloudKit schema and release validation

Use the existing container `iCloud.com.twodayslate.netutils`, private custom zone `NetUtilsCredits-<StoreKit environment>`.

- `NetUtilsCreditWallet`: `balance` (Int64), `revision` (Int64), `accountToken` (String), `reservations` (Bytes).
- `NetUtilsCreditEntry`: `payload` (Bytes, encoded `CreditLedgerEntry`).

The `purchaseRequests` record uses the existing `NetUtilsCreditWallet.reservations` bytes field in the same private zone. Conditional saves coordinate checkouts separately from the `wallet` record, so they leave the balance, lookup reservations, revision and spending history unchanged. No new CloudKit fields or indexes are required for checkout coordination.

Deploy these record types and fields from CloudKit development to production before shipping. All access uses deterministic record IDs; no query indexes are needed. Never delete a deployed ledger zone as a migration step.

Production deployment completed on December 24, 2026 (UTC) for team `C6L3992RFB`. Both credit record types and all five field names/types above were verified in Production after CloudKit Console reported success. The deployment also included the previously pending optional `CD_PingItem.CD_error` String field and its three indexes, matching the existing Core Data model. No records or balances were edited. TestFlight restore and physical-device validation remain to be completed.

`Configuration/CloudKitCredits.json` is the required credit schema contract, and `Configuration/CloudKitProduction.ckdb` is the full reference export from this deployment. A storage test compares the app's actual saved record types, keys, and value types with the contract. When adding credit fields, update the contract together with the code that writes those fields. The TestFlight workflow generates a complete schema covering credits and every current Core Data model, validates and deploys safe additions, and verifies Production before publishing. See [CloudKit automation](CloudKit.md) for the generator, deployment safeguards, and required credentials. A checked-in export alone cannot validate the live server.

CloudKit credit failures log the operation and all nested numeric CloudKit error codes under subsystem `com.twodayslate.ec3730`, category `CreditCloudKit`. Logs omit error descriptions, record IDs, account tokens, and payloads. Expected missing records do not produce failure logs. Customer-facing errors distinguish authentication, connection, and temporary account failures while keeping raw CloudKit details out of the purchase screen.

### Credit balance unavailable in TestFlight

`CKErrorDomain` code 2 is `partialFailure`: inspect `CKPartialErrorsByItemIDKey` for the underlying record errors. It does **not** establish that the customer is signed out of iCloud. In particular, missing production record types or fields can reject wallet creation even with an available iCloud account. The app now distinguishes nested authentication and network failures from other storage failures rather than showing the raw batch error.

TestFlight uses the **production CloudKit schema**, even though its StoreKit purchases use **Sandbox**. The `NetUtilsCredits-Sandbox` zone name separates test purchases from production purchases; it does not select CloudKit's development environment. Successful local tests with an injected ledger or a development-signed build do not validate this deployment.

To check and repair the release configuration:

1. Sign in to [CloudKit Console](https://icloud.developer.apple.com/) with the app's Apple Developer team and open CloudKit Database for `iCloud.com.twodayslate.netutils`.
2. Inspect **Production → Record Types** for both types and every field listed above. Check their field types, including `revision` and `accountToken`, which can be easy to miss when only exercising initial grants.
3. If anything is missing, create the missing types/fields in **Development**, or exercise a development build that creates the wallet, grants credits, and reserves a lookup. Saving only a new wallet does not initialize the entry type or every wallet field.
4. Choose **Deploy Schema Changes** and review the additive changes before deploying. Preserve existing types, fields, permissions, and ledger records. Deployment copies schema, not balances or purchase data.
5. Reopen the TestFlight build and tap **Restore** using the same test purchase account and iCloud account. Verify that `googlewebrisk.onetime` receives its one-time 10,000-credit grant, then repeat Restore and verify the balance is unchanged.
6. If it still fails, inspect the nested CloudKit errors in device logs for permissions, container association, or another service failure. Confirm the distributed app's iCloud container entitlement before changing account settings.

The app retains verified legacy access until its conversion grant is saved. It leaves transactions unfinished after a failed grant so reconciliation can retry. A CloudKit error is not a reason to repurchase an existing unlock. An expired TestFlight subscription is different from a non-consumable Web Risk unlock; its sandbox paid period may already have ended.

See Apple's [partial-failure documentation](https://developer.apple.com/documentation/cloudkit/ckerror/code/partialfailure), [production-schema troubleshooting](https://developer.apple.com/documentation/technotes/tn3164-debugging-the-synchronization-of-nspersistentcloudkitcontainer), and [schema deployment instructions](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema).

Validate on two physical devices using the same iCloud account, then sign out and change accounts. Check simultaneous reservations, relaunch with an unfinished purchase, annual anniversary catch-up, refund delivery, and reinstall/restore. Unit tests inject memory storage and mocked gateway transport. Verify live CloudKit configuration and production StoreKit availability separately. Test and production transactions remain isolated.

- Start the same pack or subscription on both devices at once. Confirm only one Ask to Buy request appears, the balance stays unchanged and the new plan stays inactive until approval.
- Keep the requesting device open while the second device finishes the approval. Check that the first device updates automatically. Repeat with a refund before the first refresh and verify the pack can be bought again with no net grant.
- Delay the first refresh until after renewal, then repeat with a lapse and resubscription. Confirm both paid periods appear once, only the current plan is active and Restore leaves the balance unchanged. Refund just the replacement before first refresh and verify the earlier paid credits remain.
- Repeat the lapse using the same App Store account and two different iCloud wallets. Leave the monthly receipt unfinished on the first wallet and buy weekly on the second. Confirm the weekly wallet receives 800 credits and the original wallet receives 11,000 on its first Restore. Repeat Restore to check both balances stay unchanged.
- Observe a pending pack on the second device. Approve and finish the pack on the first. The second device should see the funded balance and purchase history on its first Restore.
- Upgrade with a pending pack request and refresh the first device before attempting the same purchase on a second device. Confirm one approval adds one pack.
- Cancel checkout while disconnected, then reconnect and relaunch. Verify the pack becomes available on both devices. Check that a deferred plan change during a status outage has no approval prompt and the new plan grants once at renewal.

The shared subscription drafts are configured in App Store Connect under [NetUtils Credits](https://appstoreconnect.apple.com/apps/1434360325/distribution/subscription-groups/22747168), group ID `22747168`. English (U.S.) allowance descriptions, all 175 storefronts plus future storefronts, individual App Store purchases, and USD prices are saved. Family Sharing and multiseat purchases are off. The annual product uses upfront billing; monthly billing with a 12-month commitment is not enabled.

| Product | Apple ID | USD price |
| --- | --- | ---: |
| `credits.weekly` | 6851285351 | $0.99 |
| `credits.monthly` | 6851286212 | $9.99 |
| `credits.yearly` | 6851286827 | $99.99 |

The annual plan grants 12,000 credits each month at $99.99/year (144,000 credits per paid year). Its App Store Connect draft USD starting price and English (U.S.) description, `12,000 credits each month. Billed annually.`, are saved and verified. Regional starting prices were recalculated from the $99.99 USD base.

**Release blocker: assign all three shared subscriptions to level 1 in App Store Connect.** The local StoreKit catalog uses this grouping. The App Store Connect level editor rejected automated drag and keyboard interactions, so its saved draft levels remain weekly 1, monthly 2, annual 3. Equal levels with different durations make changes effective at the next renewal, preventing immediate upgrades and prorated refunds from overlapping full credit grants. See [Apple's plan-change timing](https://developer.apple.com/app-store/subscriptions/). Verify this timing in sandbox before release.

The largest consumable grants 130,000 credits for $99.99. Its App Store Connect English display name and description are saved as `130,000 NetUtils Credits` and `130,000 shared credits for paid NetUtils lookups.` The unchanged $99.99 USD pack price is verified. The same-priced annual plan grants 10.77% more credits over the paid year. Review screenshots, physical-device account/concurrency checks, and a new app version are still required. Coordinate removal of legacy products from new sale with the credit release while preserving existing subscription renewals. No app release or review submission was performed.

## Automated validation

The affected suite covers grants, concurrent CloudKit compare-and-swap through an injected record database, lost save responses, account binding, abandoned reservations, annual catch-up, refund debt, StoreKit purchases and missed renewals, pending/failed purchases, lifetime conversion, cache hits, decoding errors, and personal API keys. A UI test checks the shared catalog and iCloud explanation. Simulator UI runs require signing with the iCloud entitlements (`CODE_SIGN_IDENTITY=-` for local ad-hoc simulator signing); an unsigned app cannot initialize CloudKit.
