# Credit usage

Settings → Credits → Credit Usage shows credit spending for a calendar day, week,
month, or year. Move between periods, inspect individual graph bars, and open a
tool for its own graph. Totals, charged lookup counts, and the most recent 20
charges use the selected period. Empty buckets remain visible. Calendar boundaries
and daylight-saving changes follow the user's calendar and time zone.

The source is the existing private CloudKit credit ledger, shared across devices
and separated by App Store environment and iCloud account. A charged lookup stores
its service ID when reserving credits and the charge time when committing. These
fields are saved in the same atomic receipt/balance update, with no independent
analytics write. Retries keep the original receipt and charge timestamp.

Only committed spending counts. Grants, purchases, reservations, released holds,
failed lookups, cache hits, personal API keys, and legacy unmetered access do not
add spending. The historical receipt amount is used even if tool prices change.
Existing request counts in Data Feeds remain separate and clearing those counters
does not alter credit history or the wallet.

Old receipts remain readable. Their original reservation date is used when no
charge timestamp exists; missing tool IDs are shown as Unknown tool and are never
guessed from the amount or request counters. No URL, hostname, provider key, or
lookup result is added to spending receipts.

History reads use paginated CloudKit zone changes, with an in-memory incremental
cursor. No new record type or query index is required. A failed page does not
publish a partial report; an expired cursor causes a complete resync. Account
changes clear visible history and reject old in-flight loads. Pull to refresh or
foreground the screen to retrieve other-device charges. New local charges update
the screen through the wallet's spending revision.

Simulator previews below use sample spending receipts, not real purchases or
live paid lookups. The UI test fixture is available only in debug builds when
both `UI-Testing` and `CreditUsage-Demo` launch arguments are present.

| Settings | Overall spending | Tool spending |
| --- | --- | --- |
| <img src="ui-previews/credit-usage/settings.png" width="250" alt="Credit Usage in the top Credits section of Settings"> | <img src="ui-previews/credit-usage/overview.png" width="250" alt="Weekly credit spending graph and totals"> | <img src="ui-previews/credit-usage/tool.png" width="250" alt="WHOIS spending graph and recent charges"> |
