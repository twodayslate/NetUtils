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

All 23 hosted tools use the dedicated gateway cache protocol, including when a personal API key is configured. Personal keys are omitted from cache requests. Other URLs keep the existing live/personal-key behavior. Local DNS, URL parsing, and free DNS-based tools continue to run normally.

The app verifies cache protocol support before dispatch, then requires a confirmed, unexpired server snapshot for the matching URL. It skips provider balance checks, credit reservations, and live device caches on this path. Unavailable or unconfirmed data produces an error without a paid live fallback. Cached mode has a separate request identity from live mode, and each new query consults the server so device caches cannot extend the seven-day TTL.

## Server dependency

Server implementation: [gateway #31](https://github.com/twodayslate/gateway/pull/31).

Deploy the gateway cache implementation and its D1 migration before releasing the app. The server owns the allowlist, canonical provider parameters, shared snapshots, and a global refresh claim. Each target/tool gets at most one provider attempt per seven days, including failed fills. The first request can populate a snapshot; it returns only after that snapshot is committed. Concurrent callers may need to retry while it fills. Failed fills remain unavailable until the budget window ends or an administrator explicitly resets the affected entry.

See the gateway's `NETUTILS_CACHE.md` for protocol and deployment details. This app change alone does not enable the feature on an older gateway: it fails before sending a free lookup when the capability check is unsupported.

## Native UI captures

| Query bar | Credit summary |
| --- | --- |
| <img src="ui-previews/credits/free-cached-query.png" width="280" alt="Free cached lookup with no purchase prompts"> | <img src="ui-previews/credits/free-cached-summary.png" width="280" alt="Free cached lookup summary"> |
