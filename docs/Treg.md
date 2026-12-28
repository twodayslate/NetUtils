# Treg Host tools

Host includes four single-domain checks through the existing authenticated Treg gateway route. They are enabled in the full tool catalog and can be disabled in **Tools → Manage Tools**. The Basic preset keeps its existing free tools. Upgrading a saved selection with every previous paid tool disabled also leaves the new Treg tools disabled; later choices are preserved.

| Tool | Provider / Treg endpoint | Request limit | NetUtils credits |
| --- | --- | --- | ---: |
| Mail Security | Crawl4AI / `crawl4ai.domains.mail.security` | One domain; common DKIM selectors | 10 |
| Domain Authority | Moz / `moz.web.url.metrics` | One hostname’s home page; `distributions=false`, no history | 20 |
| Backlink Summary | DataForSEO / `dataforseo.web.backlinks.summary` | One task, one summary, `internal_list_limit=10` | 50 |
| Search Traffic | SpyFu / `spyfu.google.domain.overview` | United States, `pastNMonths=1` | 10 |

These tools accept domain names and URLs. Only the hostname is sent: URL credentials, paths, queries, and fragments are discarded. IP literals and single-label names are rejected before a request. Search traffic is an estimate for the latest available month, not a real-time count. Missing common DKIM selectors do not establish that a domain has no DKIM keys.

Requests use `https://gateway-service.app/call/<endpoint-id>`, `x-gateway-service-host: treg.to`, `HEADER` authentication, and `X-Treg-Token` as the upstream authentication key. The gateway injects its encrypted hosted token. A user’s own Treg token can be entered under **Settings → Usage → Data Feeds → Treg API Key**, or through **Usage options → API Keys → Treg API Key**, and uses no NetUtils credits. App authentication is still required. See [gateway PR #34](https://github.com/twodayslate/gateway/pull/34) and [Treg’s API reference](https://treg.to/docs).

Hosted requests reserve credits through `PaidLookupCoordinator` and commit only after HTTP and provider-level result validation. DataForSEO task errors can arrive with HTTP 200; those fail without charging. Malformed responses, pending responses, transport errors, and provider failures release the reservation. Successful empty responses are charged. Concurrent identical requests share one operation; successful results are cached locally for ten minutes. Credit purchases never confer legacy unmetered access to Treg.

The standard `example.com` lookup follows the existing free example policy: it requires a confirmed gateway cache response and omits personal tokens. Failure to confirm the cache does not fall back to a paid lookup. Saved history, copy, and share retain the complete provider JSON, including unknown fields; visible rows emphasize the returned records. Tool settings, schedules, and usage reporting use stable `treg-<endpoint-id>` credit identifiers.

## Pricing evidence, December 28, 2026

Charges use the existing $0.0005 provider budget per NetUtils credit, rounded up to multiples of ten. Treg’s public endpoint catalog reports:

- [Mail Security](https://treg.to/catalog/endpoints/crawl4ai.domains.mail.security): $0.00045 per successful call.
- [Domain Authority](https://treg.to/catalog/endpoints/moz.web.url.metrics): $0.006667 per quota row with distributions disabled. The request explicitly disables distributions and supplies one target without history options.
- [Backlink Summary](https://treg.to/catalog/endpoints/dataforseo.web.backlinks.summary): $0.024 per call plus $0.000036 per returned row, budgeted at $0.024036 for one summary.
- [Search Traffic](https://treg.to/catalog/endpoints/spyfu.google.domain.overview): $0.0005 per monthly row. The request explicitly limits the result to one month.

One live request per tool returned HTTP 200 through the production gateway using its hosted Treg token and the existing app-scoped simulator credential. Mail Security returned `rows`, Moz and SpyFu returned `results`, and DataForSEO returned a successful task with one summary. This consumed provider credits. Real device App Attest and personal Treg tokens were not exercised live.

`TregHostTests` covers routing and bounded inputs, payment, local caching, insufficient credits, personal tokens, free shared examples, provider errors, malformed and empty results, and history/usage attribution. Network and wallet boundaries use fixtures.
