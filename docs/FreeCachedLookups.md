# Free cached lookups

The following URLs use a shared seven-day server cache and cost no NetUtils credits:

- `https://zac.gorak.us/`
- `https://zac.gorak.us/ios`
- `https://google.com/`
- `https://apple.com/`
- `https://amazon.com/`

The URL field and lookup execution share `CachedLookupPolicy`, so the credit estimate updates while editing. Scheme-less input gains HTTPS; an empty field uses the existing `google.com` default. The query bar displays **0 credits (cached)**, with a zero-use progress ring. Its summary explains the seven-day snapshot age and lists enabled tools at no charge. These queries work without an iCloud balance. Purchases and other hosted credit lookups retain their iCloud requirement.

Empty tool cards omit purchase prompts while a free cached URL is selected.

Only the listed URLs qualify. Different paths, query strings, fragments, subdomains, HTTP, non-default ports, and embedded credentials follow normal credit rules. The root and `/ios` page remain distinct, including screenshots and Google Web Risk lookups.

The app owns this allowlist and the decision to make these lookups free. All 23 hosted tools send their normal provider request with `x-gateway-cache-ttl: 604800`, including when a personal API key is configured. Personal keys are omitted from free cache requests. Other URLs keep the existing live/personal-key behavior. Local DNS, URL parsing, and free DNS-based tools continue to run normally.

The app requires generic gateway cache protocol version 2 before dispatch, then requires a confirmed, unexpired snapshot with the requested seven-day lifetime. Version 2 supports server-configured response validation before a new snapshot is saved. HTTP-200 JSON error envelopes, malformed JSON, and invalid screenshot encodings are rejected by the configured services and leave the next request free to retry. Validation does not reclassify existing fresh cache hits or change their identity. The app supplies no validation rules in request headers.

It skips provider balance checks, credit reservations, and live device caches on this path. Unavailable or unconfirmed data produces an error without a paid live fallback. Cached mode has a separate request identity from live mode, and each new query consults the server so device caches cannot extend the seven-day TTL.

Cached provider requests use canonical URL inputs and fixed application headers across devices. The three IP-based tools obtain their first sorted valid address from the shared cached WhoisXML DNS snapshot instead of device DNS. The gateway does not resolve domains or know which providers or URLs are free.

## Server dependency

Server implementation: [gateway #31](https://github.com/twodayslate/gateway/pull/31), with server-owned response validation and protocol version 2 from [gateway #32](https://github.com/twodayslate/gateway/pull/32).

Deploy the generic gateway cache implementation and its D1 migration before releasing the app. The server fingerprints the normal upstream request (including application headers, body, credentials, app/service scope, and requested TTL), stores shared snapshots, and coordinates a short global fill lease. The first cache miss runs the lookup and returns its result after the snapshot is committed. Later callers reuse that result for seven days. Concurrent callers may need to retry while it fills. Failed lookups are not saved as cached responses and release their lease immediately so a later request can try again. Interrupted fills recover after a lease of at most two minutes, independently of the seven-day data lifetime.

See the gateway's `CACHING.md` for protocol, deployment, and targeted inspection of errors saved by an older cache implementation. This app change alone does not enable the feature on an older gateway: it fails before sending a free lookup when `GET /_gateway/cache` does not return version 2, including a version 1 gateway that supports only HTTP-status validation.

## Native UI captures

| Query bar | Credit summary |
| --- | --- |
| <img src="ui-previews/credits/free-cached-query.png" width="280" alt="Free cached lookup with no purchase prompts"> | <img src="ui-previews/credits/free-cached-summary.png" width="280" alt="Free cached lookup summary"> |
