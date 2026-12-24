# Host tool settings

Settings → Host → Tools uses the existing Tools screen to store defaults for all 27 Host tools. Tap a tool name to edit its options; its switch continues to enable or disable it. On Host, the **slider icon** beside credits in the query bar opens **Query Tools**. Its switches include or exclude tools for this lookup, and tapping a tool edits its options. The editor labels the scope as Saved Defaults or Next Lookup. Query edits override individual defaults for the next completed lookup, then reset. Blocked lookups retain their overrides. Changing a default later affects options that the query has not overridden. Each tool and the complete list can be reset independently. There is one Tools entry in Host settings, and no separate query-settings toolbar icon.

Defaults use the versioned `host.tools.defaults.v1` UserDefaults key with stable tool IDs. Unsupported values fall back to valid defaults. Query overrides belong to the Host page draft and never write to UserDefaults. Filter Tools → Manage Tools edits saved defaults and controls which tools are enabled and their order. Query Tools lists those enabled tools and changes only their inclusion and options for the next lookup. Hiding a tool only changes its visibility; hidden tools still run. The Filter Tools menu stays open when toggling visibility or choosing Show All Tools; tap outside to close it. Manage Tools closes the menu and opens saved tool settings. “Include in Lookup” in the Next Lookup editor shares the query list’s switch. Excluded tools clear previous results before the next history entry is saved.

Paid requests use shared **NetUtils credits**. Every paid charge has a **10-credit minimum** and rounds up to a multiple of 10. The pricing catalog, request estimates, aggregate affordability check, and actual wallet reservations all use `CreditCatalog.charge(for:configuration:)`. Provider quota units remain separate and are used only for provider preflight checks.

| Tool | Endpoint settings besides Include in Lookup | NetUtils credits per request |
| --- | --- | --- |
| Simple IP Lookup | Returned address family | Free |
| WHOIS (Direct) | Include in Lookup | Free |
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

The full default catalog costs 4,160 credits for a live hosted lookup. Selecting Full Reputation changes that estimate to 5,720. On allowlisted URLs, only each tool’s built-in request options qualify for the free shared server cache. Custom saved defaults and per-query options use normal pricing, even when the option does not increase the tool’s base price. Unchanged tools stay free: selecting Full Reputation on an allowlisted URL costs 2,340 credits, while restoring Fast makes that tool eligible for free caching again. Explicitly selecting the factory options also qualifies. The cached DNS dependency for IP tools always uses factory DNS options independently of saved settings. A personal API key or legacy entitlement awaiting conversion preserves its existing billing behavior. Failed requests release their reservation; validated successful responses are charged once before being cached. No client-controlled billing parameter is sent to the gateway.

WHOIS freshness selects mutually exclusive provider parameters: standard uses `maxCacheAgeHours=168`, fresh uses `48`, freshest uses `_hardRefresh=1`, database only uses `_dbOnly=1`, and any age uses `maxCacheAgeHours=-1`. Freshest Available respects the provider’s minimum 24-hour refresh window. Omit Raw Text supports missing raw text in nested contacts and name servers as well as the main record.

Each request captures one validated configuration for endpoint parameters, credit charge, provider balance check, and cache policy. The existing provider reserve is retained while accounting for additional provider units. Both callback and async request paths use the same logic. The service cache includes the complete URL and POST body, including options. The old section caches keyed only by hostname have been removed. WHOIS freshest requests and contact refresh requests bypass the local service cache. Ordinary cache hits do not issue a paid request.

Focused tests in `HostToolSettingsTests` use a URLProtocol stub and an in-memory wallet without spending provider credits. They cover persistence, inheritance, all 27 tool mappings, invalid values, endpoint parameters, 10-credit minimum pricing, estimates, actual wallet charges, insufficient funds, provider reserve boundaries, failed-request refunds, mode-specific cache entries, refresh cache bypass, callbacks, excluded tools including direct WHOIS, and decoding records without raw text. Existing gateway, cached lookup, wallet, provider, and cancellation regression tests are also retained.

See [Credit pricing](CreditPricing.md) for the current price basis. Screenshots in `ui-previews/host-tool-settings/` show saved defaults and query settings using shared NetUtils credit prices. The current screenshots include the slider button and direct WHOIS tool after rebasing onto master. The walkthrough video predates the final icon styling.
