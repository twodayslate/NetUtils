# Credit usage

Settings → Credits → Credit Usage shows credit spending for a calendar day, week,
month, or year. Move between periods, inspect individual graph bars, and open a
tool for its own graph. Totals, charged lookup counts, and the most recent 20
charges use the selected period. Empty buckets remain visible. Calendar boundaries
and daylight-saving changes follow the user's calendar and time zone.

The spending card uses stacked bars for the three leading tools and an Other
tools group for the remaining spending. Its legend, detail chart, and tool list
use matching colors. A dashed line shows the average per calendar bucket;
daily and monthly averages include elapsed zero-spend days or months, excluding
future buckets in the current period.

Tap a bar or scrub horizontally to keep a selection after lifting your finger.
Other bars become muted while the headline, legend, tool list, and recent charges
follow the selected hour, day, or month. A selected day opens its hourly graph;
a selected month in Year opens its daily graph. Show Day/Week/Month/Year clears
the selection. Changing periods or choosing Current also clears it. Vertical
gestures on the chart remain available to scroll the page. VoiceOver users can
adjust the overview to move through buckets, including those with no spending.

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

| Weekly overview | Selected day | Selected day · dark |
| --- | --- | --- |
| <img src="ui-previews/credit-usage/overview.png" width="250" alt="Stacked weekly credit spending, daily average, and totals"> | <img src="ui-previews/credit-usage/selected.png" width="250" alt="Selected day with muted overview bars and hourly spending"> | <img src="ui-previews/credit-usage/selected-dark.png" width="250" alt="Selected day with hourly spending in dark appearance"> |

Additional previews: [Settings](ui-previews/credit-usage/settings.png),
[tool spending](ui-previews/credit-usage/tool.png), and
[weekly overview in dark appearance](ui-previews/credit-usage/overview-dark.png).
