# Host tool settings

Settings → Host → Tools stores defaults for all 26 Host tools. The sliders button on Host opens Query Settings. Those edits override individual defaults for the next completed lookup, then reset. Blocked lookups retain their overrides. Changing a default later affects options that the query has not overridden. Each tool and the complete list can be reset independently.

Defaults use the versioned `host.tools.defaults.v1` UserDefaults key with stable tool IDs. Unsupported values fall back to valid defaults. Query overrides belong to the Host page draft and never write to UserDefaults. Manage Tools still controls which tools are enabled and their order. Hiding a tool only changes its visibility; hidden tools still run. “Include in Lookup” can exclude an enabled tool for a query or by default. Excluded tools clear previous results before the next history entry is saved.

Paid requests use shared **NetUtils credits**. Every paid charge has a **10-credit minimum** and rounds up to a multiple of 10. The pricing catalog, request estimates, aggregate affordability check, and actual wallet reservations all use `CreditCatalog.charge(for:configuration:)`. Provider quota units remain separate and are used only for provider preflight checks.

| Tool | Endpoint settings besides Include in Lookup | NetUtils credits per request |
| --- | --- | --- |
| Simple IP Lookup | Returned address family | Free |
| WHOIS | Protocol, record freshness, omit raw text, exact IP range match | 60; Freshest Available: 300 |
| DNS | One or more DNS record types | 20 |
| Reputation | Fast or full analysis | Fast: 780; Full: 2,340 |
| Contacts | Refresh contacts | 80 |
| Geolocation | Include associated domains | 10 |
| Website Categorization v3 | Minimum confidence | 50 |
| Google Web Risk | Threat types | 10 |
| NSFW Check, Parse URL | Include in Lookup | Free |
| Reverse IP, Reverse MX, Reverse NS, Reverse DNS | Additional checks | 300; Additional Checks: 420 |
| SSL Certificates | Include certificate chain | 40 |
| Domain Availability | Include in Lookup | 60 |
| Reverse WHOIS | Include in Lookup | 60 |
| Subdomains | Include in Lookup | 600 |
| Domains & Subdomains Discovery | Include in Lookup | 660 |
| IP Netblocks | Include in Lookup | 20 |
| Threat Intelligence | Include in Lookup | 60 |
| Website Screenshot | Include in Lookup | 60 |
| Domain Info | Include in Lookup | 300 |
| VPN & Proxy Detection | Include in Lookup | 10 |
| Website Technologies | Include in Lookup | 20 |
| Typosquatting | Include in Lookup | 60 |

The full default catalog costs 4,160 credits for a live hosted lookup. Selecting Full Reputation changes that estimate to 5,720. An allowlisted server-cached lookup costs zero, and a personal API key or legacy entitlement awaiting conversion preserves its existing billing behavior. Failed requests release their reservation; validated successful responses are charged once before being cached. No client-controlled billing parameter is sent to the gateway.

WHOIS freshness selects mutually exclusive provider parameters: standard uses `maxCacheAgeHours=168`, fresh uses `48`, freshest uses `_hardRefresh=1`, database only uses `_dbOnly=1`, and any age uses `maxCacheAgeHours=-1`. Freshest Available respects the provider’s minimum 24-hour refresh window. Omit Raw Text supports missing raw text in nested contacts and name servers as well as the main record.

Each request captures one validated configuration for endpoint parameters, credit charge, provider balance check, and cache policy. The existing provider reserve is retained while accounting for additional provider units. Both callback and async request paths use the same logic. The service cache includes the complete URL and POST body, including options. The old section caches keyed only by hostname have been removed. WHOIS freshest requests and contact refresh requests bypass the local service cache. Ordinary cache hits do not issue a paid request.

Focused tests in `HostToolSettingsTests` use a URLProtocol stub and an in-memory wallet without spending provider credits. They cover persistence, inheritance, all 26 tool mappings, invalid values, endpoint parameters, 10-credit minimum pricing, estimates, actual wallet charges, insufficient funds, provider reserve boundaries, failed-request refunds, mode-specific cache entries, refresh cache bypass, callbacks, excluded tools, and decoding records without raw text. Existing gateway, cached lookup, wallet, provider, and cancellation regression tests are also retained.

See [Credit pricing](CreditPricing.md) for the current price basis. Screenshots in `ui-previews/host-tool-settings/` show saved defaults and query settings using shared NetUtils credit prices.
