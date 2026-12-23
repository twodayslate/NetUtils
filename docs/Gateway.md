# Data service gateway

NetUtils uses the `AppServices` product from [app-services-swift](https://github.com/twodayslate/app-services-swift) to send WhoisXML and Google Web Risk requests through `https://gateway-service.app` (Cloudflare Worker `gateway`). User-provided keys use the SDK's token header; default keys remain encrypted Worker secrets.

| Tools | Upstream host | Worker secret |
| --- | --- | --- |
| WHOIS, DNS | `www.whoisxmlapi.com` | `WWW_WHOISXMLAPI_COM_API_KEY` |
| Product balances | `user.whoisxmlapi.com` | `USER_WHOISXMLAPI_COM_API_KEY` |
| Reputation | `domain-reputation.whoisxmlapi.com` | `DOMAIN_REPUTATION_WHOISXMLAPI_COM_API_KEY` |
| Contacts | `website-contacts.whoisxmlapi.com` | `WEBSITE_CONTACTS_WHOISXMLAPI_COM_API_KEY` |
| Geolocation | `ip-geolocation.whoisxmlapi.com` | `IP_GEOLOCATION_WHOISXMLAPI_COM_API_KEY` |
| Website Categorization | `website-categorization.whoisxmlapi.com` | `WEBSITE_CATEGORIZATION_WHOISXMLAPI_COM_API_KEY` |
| Google Web Risk | `webrisk.googleapis.com` | `WEBRISK_GOOGLEAPIS_COM_API_KEY` |

## App Attest

The release gateway app ID is `netutils`, registered to Apple App ID `C6L3992RFB.com.twodayslate.ec3730` for the `gateway` audience. The [deployed registration and service definitions](gateway-netutils.json) protect each listed host with `authMode: enforce`, including balance checks. Other gateway apps and unrelated services retain their existing policy.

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
