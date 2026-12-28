# Data service gateway

NetUtils uses the `AppServices` product from [app-services-swift](https://github.com/twodayslate/app-services-swift) to send WhoisXML and Google Web Risk requests through `https://gateway-service.app` (Cloudflare Worker `gateway`). User-provided keys use the SDK's token header; default keys remain encrypted Worker secrets.

`GatewayDataFeedEndpoint` builds routing requests with Foundation and omits optional device-identifier telemetry, avoiding synchronous UIKit lookups during concurrent tool requests. `GatewayClient` authenticates the completed requests with App Attest. The cache regression test executes the full default catalog twice with mocked responses and no wallet access.

| Tools | Upstream host | Worker secret |
| --- | --- | --- |
| WHOIS, DNS | `www.whoisxmlapi.com` | `WWW_WHOISXMLAPI_COM_API_KEY` |
| Product balances | `user.whoisxmlapi.com` | `USER_WHOISXMLAPI_COM_API_KEY` |
| Reputation | `domain-reputation.whoisxmlapi.com` | `DOMAIN_REPUTATION_WHOISXMLAPI_COM_API_KEY` |
| Contacts | `website-contacts.whoisxmlapi.com` | `WEBSITE_CONTACTS_WHOISXMLAPI_COM_API_KEY` |
| Geolocation | `ip-geolocation.whoisxmlapi.com` | `IP_GEOLOCATION_WHOISXMLAPI_COM_API_KEY` |
| Website Categorization | `website-categorization.whoisxmlapi.com` | `WEBSITE_CATEGORIZATION_WHOISXMLAPI_COM_API_KEY` |
| Google Web Risk | `webrisk.googleapis.com` | `WEBRISK_GOOGLEAPIS_COM_API_KEY` |

## Additional Host tools

The Host catalog also includes Domain Availability, Reverse IP, Reverse MX, Reverse NS, Reverse DNS, Reverse WHOIS, Subdomains, Domains & Subdomains Discovery, IP Netblocks, SSL Certificates, Threat Intelligence, Website Screenshot, Domain Info, VPN & Proxy Detection, Website Technologies (TechRecon), and Typosquatting (Bulk Registration Risk).

All tools are enabled by default. Turn off individual tools in **Host → Filter Tools → Manage Tools**. Upgrading enables the previously opt-in services when their entire saved catalog is still disabled. Partially enabled selections and disabled original tools are preserved. Hiding an enabled tool only changes presentation; disabling it stops requests. Service descriptions explain server-name inputs and larger credit costs. Results, including unrecognized response fields, survive copy, sharing, and saved history. Multi-record APIs fetch a single response without automatically paging through more credits.

The shared gateway configuration registers these hosts for both existing NetUtils app identities with `authMode: enforce`. Its `GATEWAY_KEY_ALIASES` environment setting maps the following host-specific binding names to the existing encrypted `WWW_WHOISXMLAPI_COM_API_KEY` secret. No duplicate secret values are needed. An optional host-specific secret overrides the alias, and a personal key supplied in the app overrides both. The registration and alias manifest is recorded in `gateway-netutils.json`; changes must also be deployed from the gateway repository.

| Tool | Upstream host | Optional host-specific secret |
| --- | --- | --- |
| Domain Availability | `domain-availability.whoisxmlapi.com` | `DOMAIN_AVAILABILITY_WHOISXMLAPI_COM_API_KEY` |
| Reverse IP | `reverse-ip.whoisxmlapi.com` | `REVERSE_IP_WHOISXMLAPI_COM_API_KEY` |
| Reverse MX | `reverse-mx.whoisxmlapi.com` | `REVERSE_MX_WHOISXMLAPI_COM_API_KEY` |
| Reverse NS | `reverse-ns.whoisxmlapi.com` | `REVERSE_NS_WHOISXMLAPI_COM_API_KEY` |
| Reverse DNS | `reverse-dns.whoisxmlapi.com` | `REVERSE_DNS_WHOISXMLAPI_COM_API_KEY` |
| Reverse WHOIS | `reverse-whois.whoisxmlapi.com` | `REVERSE_WHOIS_WHOISXMLAPI_COM_API_KEY` |
| Subdomains | `subdomains.whoisxmlapi.com` | `SUBDOMAINS_WHOISXMLAPI_COM_API_KEY` |
| Domains & Subdomains Discovery | `domains-subdomains-discovery.whoisxmlapi.com` | `DOMAINS_SUBDOMAINS_DISCOVERY_WHOISXMLAPI_COM_API_KEY` |
| IP Netblocks | `ip-netblocks.whoisxmlapi.com` | `IP_NETBLOCKS_WHOISXMLAPI_COM_API_KEY` |
| SSL Certificates | `ssl-certificates.whoisxmlapi.com` | `SSL_CERTIFICATES_WHOISXMLAPI_COM_API_KEY` |
| Threat Intelligence | `threat-intelligence.whoisxmlapi.com` | `THREAT_INTELLIGENCE_WHOISXMLAPI_COM_API_KEY` |
| Website Screenshot | `website-screenshot.whoisxmlapi.com` | `WEBSITE_SCREENSHOT_WHOISXMLAPI_COM_API_KEY` |
| Domain Info | `domain-info.whoisxmlapi.com` | `DOMAIN_INFO_WHOISXMLAPI_COM_API_KEY` |
| VPN & Proxy Detection | `vpn-proxy-detection.whoisxmlapi.com` | `VPN_PROXY_DETECTION_WHOISXMLAPI_COM_API_KEY` |
| Website Technologies | `techrecon.whoisxmlapi.com` | `TECHRECON_WHOISXMLAPI_COM_API_KEY` |
| Typosquatting | `bulk-registration-risk.whoisxmlapi.com` | `BULK_REGISTRATION_RISK_WHOISXMLAPI_COM_API_KEY` |

Reverse DNS, Reverse WHOIS, and Domains & Subdomains Discovery use JSON POST bodies. The app sets their bodies before AppServices signs the request; the gateway injects the upstream `apiKey` query parameter. No API key is placed in the app's JSON body or URL. Cache identities include both the request body and the user's selected key. Added products use the signed `/user-service/account-balance` endpoint and select credits by product name; legacy products retain their numeric balance IDs.

Reverse IP and VPN & Proxy Detection resolve the first IPv4 address before querying. IP Netblocks uses the first resolved IPv4 or IPv6 address. Reverse MX and Reverse NS use the entered server hostname, rather than discovering the domain's mail/name servers. Website Screenshot preserves the page path and query while removing URL credentials and fragments.

Reverse IP, Reverse MX, Reverse NS, and Reverse DNS each use 5 DRS credits with `includeAdditionalChecks=0`, which the app sets explicitly. Enabling additional checks would cost 7 credits ([vendor request documentation](https://reverse-dns.whoisxmlapi.com/api/documentation/making-requests)). Subdomains costs 10 DRS credits per lookup ([vendor pricing](https://subdomains.whoisxmlapi.com/api/pricing)).

Domains & Subdomains Discovery takes a registered domain, such as `example.com` or `example.co.uk`. It filters the domain zone by that input and uses `*` for the subdomain zone, so ordinary records such as `www.example.com` remain eligible. Both filters together cost 11 DRS credits per lookup ([vendor request documentation](https://domains-subdomains-discovery.whoisxmlapi.com/api/documentation/making-requests)). Domain Info costs 5 DRS credits per lookup ([vendor request documentation](https://domain-info.whoisxmlapi.com/api/documentation/making-requests)). Balance checks require the full provider cost before sending any of these lookups. NetUtils wallet charges use the separate app credit units documented in [CreditPricing.md](CreditPricing.md).

The screenshot image's Copy and Share actions export the image itself, including after history restoration. The saved result and whole-section export retain the complete JSON payload.

`WhoisXMLHostTests` uses an injected App Attest service and mocked network responses to exercise all 16 APIs and their balances with hosted and personal keys, POST bodies, credit boundaries, image exports after history restoration, credential isolation, errors, caching, saved payloads, cancellation, default-enabled tools, and preference migration. `WhoisXMLHostUITests` checks that the Tools picker and host card start enabled. These tests do not consume vendor credits or verify deployed service registrations.

WHOIS History and DNS History are excluded. Use the existing WHOIS/DNS tools and Time Machine to compare saved lookups.

### Additional service deployment, December 22, 2026

[Gateway PR #30](https://github.com/twodayslate/gateway/pull/30) was deployed to `gateway-service.app` as Worker version `67c5f3ce-ea69-430a-a3f3-28d39745314e`. Production settings contain 23 enforced service registrations for each NetUtils identity and 16 key aliases. All 13 existing encrypted secrets were preserved.

Live requests through the gateway returned HTTP 200 for all 16 added services using the existing app-scoped simulator credential and the hosted upstream key. The checks included all three JSON POST APIs, empty-result responses, and a valid PNG screenshot returned as a `data:image/png;base64` URI. All 16 unsigned requests returned HTTP 401 with `code: missing`. These checks consumed vendor credits; the added endpoints have not yet been exercised with real device App Attest.

The app's 34 targeted unit tests and one Tools picker UI test passed after removing the history tools. Gateway validation passed 22 unit tests, 17 Worker integration tests, TypeScript checking, and lint.

## Treg Host tools

Mail Security, Domain Authority, Backlink Summary, and Search Traffic use the deployed `treg.to` `/call` route, with `HEADER` authentication and upstream key `X-Treg-Token`. The gateway aliases `TREG_TO_API_KEY` to its encrypted `TREG_TOKEN`. These tools require NetUtils credits for hosted live lookups. See [Treg.md](Treg.md) for endpoint contracts, prices, and verification.

## App Attest

The release gateway app ID is `netutils`, registered to Apple App ID `C6L3992RFB.com.twodayslate.ec3730` for the `gateway` audience. The [registration and service definitions](gateway-netutils.json) protect each listed host with `authMode: enforce`, including balance checks. Other gateway apps and unrelated services retain their existing policy.

Device and release builds use `GatewayClient` with `.appAttest` and `.fail`. Every tool shares the persistent `twodayslate.production` enrollment and the SDK's serialized assertion queue. The app requests the production App Attest entitlement. An API key supplied by a user still requires app authentication.

Debug physical-device builds use the separate logical app ID `netutils-development`, registered to the same Apple App ID with `allowedValidationCategories: [3]` (development signing). They still require real App Attest and use Apple's production attestation environment. The SDK isolates persisted keys by logical app ID. The production `netutils` registration retains its default distribution policy and rejects development signatures when the validation category is present. The development identity requires that category, available on iOS 27 and later.

Debug simulator builds can read `NETUTILS_GATEWAY_DEVELOPER_KEY` from their launch environment. The app-scoped credential is an encrypted `APP_ATTEST_DEVELOPER_KEYS` entry on the private App Attest Worker; it is not embedded in the app or committed here. Device and release builds ignore the variable. Other apps need separate credentials registered under their own logical app IDs.

The local credential is in `~/.codex/secrets/netutils-gateway-simulator.key` with owner-only file permissions. Pass it to the UI test runner's environment; live tests forward it to the app only on the simulator. The simulator denial test explicitly launches without the credential.

Unsigned requests to WHOIS, DNS, balances, Reputation, Contacts, Geolocation, Categorization, and Web Risk return HTTP 401. Older app versions using unsigned gateway requests must update.

`GatewayTests` checks routing, URL encoding, user-key isolation, signed balance transport, HTTP errors, optional WHOIS name-server text, and failure without an App Attest service. Injected App Attest test doubles are confined to the unit-test target.

`GatewayUITests` requires `NETUTILS_LIVE_GATEWAY=1` in the test runner environment for live lookups and consumes API credits. On a simulator it also needs the developer credential; without one, it verifies the app's rejection. Live tests use StoreKit test purchases, check every Host tool with `example.com`, verify saved history, and check Google's harmless malware test URL. Screenshots are retained in the XCTest result bundle. Other Host tools continue using their existing local or public services.

`GatewayDeviceIntegrationTests` uses the real device identity with no developer credential or StoreKit test purchases. Opt in with `NETUTILS_LIVE_GATEWAY=1`; it checks all six WhoisXML products and balances, plus safe and malware-test Web Risk responses. Build the hosted test target for the connected device with testability enabled (`ENABLE_TESTABILITY=YES` when testing Release). This does not change the production App Attest environment.

The legacy Worker source remains for older app versions; it is not used by these migrated services.

## App Attest verification, December 22, 2026

All eight gateway unit tests passed on both the simulator and the Duo. All three simulator UI tests passed: rejection without a credential, live results for all ten Host tools with the simulator credential, saved history, and Google's harmless malware test URL.

The Duo passed the live integration test with real App Attest under `netutils-development`, with no developer credential. All six WhoisXML tool responses, six balance responses, and both Web Risk responses succeeded. Cloudflare recorded all 14 requests as `auth_result: app_attest`, `auth_mode: enforce`, and HTTP 200. The safe URL had no threat and Google's test URL reported `MALWARE`.

The production gateway rejected unsigned requests for all eight lookup/balance paths with HTTP 401. Unsigned WHOIS and Web Risk requests under the development identity also returned HTTP 401 with `code: missing`.

A Release configuration signed with an Apple Development identity enrolled using real production App Attest, then received `build_not_allowed` (HTTP 403) on its first balance request. Server evidence recorded development signing category 3 and build 28. Debug device builds use the separate development identity; no production policy exception was added. A distribution-signed TestFlight/App Store build has not been tested on the device.

The signed Release device build uses the production App Attest entitlement. Neither built app contains the developer credential, and the Release binary excludes the simulator credential environment setting.

The migration also corrected two response/request compatibility issues: WHOIS name-server `rawText` can be absent, and IP Geolocation expects the `domain` query parameter.

Screenshots: [without the credential](ui-previews/gateway/app-verification-required.png), [WHOIS with the credential](ui-previews/gateway/whois.png), [Google malware test with the credential](ui-previews/gateway/google-malware-test.png).
