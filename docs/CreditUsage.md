# Usage

Settings → Credits → Usage replaces the separate Data Feeds entry. Switch between
Tool Uses and Credits, choose a calendar Day, Week, Month, or Year, and open a tool
for its own graph. Both metrics share the same period and persistent selection.
Totals, tool rankings, and the most recent 20 events follow the selected range.
Calendar boundaries and daylight-saving changes follow the user's calendar and
time zone. Empty buckets remain visible.

The card uses stacked bars for the three leading tools by the chosen metric and
an Other tools group for the rest. Its legend, detail chart, and tool list use
matching colors. Daily and monthly averages include elapsed zero-usage buckets
and exclude future buckets in the current period.

Tap a bar or scrub horizontally to retain a selection. Other bars become muted
while the headline, legend, tool list, and recent activity follow the selected
hour, day, or month. Selecting a day opens an hourly graph; selecting a month in
Year opens a daily graph. Changing metrics preserves selection. Show
Day/Week/Month/Year, changing periods, or Current clears it. Vertical gestures
scroll the page. VoiceOver users can adjust the overview through all buckets,
including those with no activity.

## Tool uses

One completed `Service.query` invocation adds one dated event, including cached
results, personal keys, free tools, and successful empty results. Joining a shared
lookup counts each completed invocation as a use, while the credit ledger still
records only its actual charge. Validation failures, denied purchases, failed
lookups, and reopening saved results do not create new uses. Tracked tools are
Host's WhoisXML services, Google Web Risk, local IP lookup, URL parsing, and
Cloudflare's NSFW check. This does not count packets, pings, or scanner probes.

The existing `ServiceUsage` Core Data events are read directly, retaining their
dates and counts without a schema migration or copying/backfilling events.
Exact known service names map to the same tool IDs as credit charges; retired or
unrecognized names keep their own label. No counts are inferred from charges or
current tool prices. Legacy Google Web Risk events retain their original behavior
(which recorded attempts); new events consistently record completions. Previously
untracked free tools start accumulating history with this update.

Events persist locally and the existing CloudKit-backed store syncs them when
available. Reads use background contexts, refresh after local saves and remote
changes, and reject stale in-flight results. Tool history works independently of
wallet availability. A read error does not become an empty successful history.

The Data Feeds section and toolbar menu on Usage open the existing personal API
key editors. Older feed-specific purchase screens link to this shared history.
Clear Tool Use History requires confirmation, removes all dates for the selected
tool (or all tools in the overview), and leaves credit charges and balances alone.

## Credits

Confirmed private CloudKit ledger receipts remain the source of credit spending,
shared across devices and separated by App Store environment and iCloud account.
A charged lookup stores its service ID when reserving credits and its charge time
when committing, in the same atomic receipt/balance update. Retries keep the
original receipt and timestamp. There is no independent analytics write for
credit spending.

Only committed spending counts. Grants, purchases, reservations, released holds,
failed lookups, cache hits, personal keys, and legacy unmetered access add no
spending. The historical receipt amount is used even if tool prices change.
Tool uses and charges sync independently and may temporarily reflect different
snapshots. An unavailable secondary history is labeled instead of showing a
fabricated zero.

Old receipts remain readable. Their reservation date is used when no charge time
exists; missing tool IDs appear as Unknown tool and are never guessed from
amounts. No URL, hostname, provider key, or lookup result is added to either usage
source.

Credit history uses paginated zone changes with an in-memory incremental cursor,
expired-token recovery, and account-change isolation. Failed pages never publish
a partial report. New confirmed local charges remain visible while the change
feed catches up. No new CloudKit record type or query index is required.

## Previews

Simulator previews use sample events, not real purchases or live paid lookups.
The fixture is available only in debug builds with both `UI-Testing` and
`CreditUsage-Demo` launch arguments.

| Tool uses | Credit spending | Selected day |
| --- | --- | --- |
| <img src="ui-previews/credit-usage/uses.png" width="250" alt="Tool use graph including free tools"> | <img src="ui-previews/credit-usage/overview.png" width="250" alt="Stacked weekly credit spending and daily average"> | <img src="ui-previews/credit-usage/uses-selected.png" width="250" alt="Selected day with hourly tool uses"> |

Additional previews: [Settings](ui-previews/credit-usage/settings.png),
[tool credit spending](ui-previews/credit-usage/tool.png),
[free tool usage](ui-previews/credit-usage/free-tool.png), and
[dark appearance](ui-previews/credit-usage/uses-selected-dark.png).
