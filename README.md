# NetUtils

The all-in-one Network Utility application!

NetUtils is a Network Utility application that can do a whole lot, including:
- Network connectivity status
- Network interface information
   - WiFi information
   - VPN information
- Host information
- Local scheduled queries with saved tool settings and optional completion notifications ([details](docs/ScheduledQueries.md))
- Direct WHOIS registration lookups using [SwiftWhois](https://github.com/isaced/SwiftWhois), including the raw response
- WHOIS information from WhoisXML API
- DNS information from WhoisXML API
- Web Risk information from Google
- Free NSFW host check using Cloudflare (adult content and malware filtering)
- Ping utility
- TCP/UDP port scanner and Bonjour service discovery ([capabilities](docs/Scanner.md))
- View page source

## Additional WhoisXML Host tools

Host includes Domain Availability, reverse IP/MX/NS/DNS/WHOIS, Subdomains, Domains & Subdomains Discovery, IP Netblocks, SSL Certificates, Threat Intelligence, Website Screenshot, Domain Info, VPN & Proxy Detection, Website Technologies, and Typosquatting. All tools are enabled by default. Turn off individual tools under **Host → Filter Tools → Manage Tools**. New results support copy, sharing, demos, and saved history.

All WhoisXML requests and balances use the shared AppServices gateway with App Attest. See [Gateway integration](docs/Gateway.md#additional-host-tools) for the deployed host registrations, shared key aliases, and verification results.

## Query history and changes

Open **Host → History** to see one thread per exact URL, sorted by the latest lookup. Each thread shows its latest date, result count, and number of saved lookups. Open a thread to view its latest saved result in the regular result view.

Tap **Time Machine** to browse a stack of saved results, with older snapshots receding behind the selected result. Drag the timeline to travel through lookups, swipe up/down on the date header, or use **Older** and **Newer**. Tap the date to choose a lookup from the timeline list. **Latest** returns to the newest snapshot within Time Machine. Tap **Back** to leave Time Machine and return to the regular latest result. Reduce Motion removes the travel animation, and accessibility text sizes use a flat result window.

Tap the **Full Screen** expansion button on a Time Machine card to open that snapshot in a full-screen result view. Its saved date and results scroll together. Tap **Back** to return to the same place in Time Machine.

Tap **Compare** from a result or Time Machine to compare two saved snapshots. It starts with the selected lookup and its previous lookup; the oldest lookup compares with its next newer neighbor. Choose **Later lookup** and **Earlier lookup** to compare any two historical events, without including the latest result. Changing the later date keeps the earlier selection when possible, otherwise it selects the preceding lookup. Changed fields show their earlier and later values, grouped by service; unchanged services can also be shown. Comparison is unavailable when there is only one saved lookup.

See the [before/after screenshots and interaction guide](docs/ui-previews/time-machine/README.md).

Delete a thread from History to remove all its lookups, or delete individual snapshots from the timeline. Both actions confirm how many lookups will be deleted.

Choose **Inline** for stacked earlier/later values or **Side by Side** for aligned columns. The layout control stays visible while scrolling, and the app remembers your choice. Both layouts show the same complete values, with −/+ markers and tinted backgrounds.

Comparisons use saved results, so they need no new requests. A service recorded in only one lookup may have been skipped or failed in the other lookup. Arrays are shown as complete before-and-after values, including changes in order.

## Requirements

Use Xcode 27 or later to open `ec3730.xcworkspace`. The project uses the [JSON project format](https://developer.apple.com/documentation/xcode/updating-your-xcode-project-configuration-file-format).

### In-app purchases

NetUtils requires iOS 26 or later and uses StoreKit 2. StoreKit verifies purchases on the device. Building the app requires no App Store shared secret.

Hosted paid tools share a credit balance. Consumable packs and weekly, monthly, or annual subscriptions add credits; unused credits roll over. Existing lifetime purchases receive a one-time conversion, and existing subscriptions receive credits for their paid periods. Purchases and hosted credit lookups require iCloud. See [Credits](docs/Credits.md) for migration, billing rules, CloudKit setup, and release checks, and [Credit pricing](docs/CreditPricing.md) for allowances and cost assumptions.

Users can enter their own service API keys under **Settings → Data Feeds** to run lookups without spending NetUtils credits. The default service keys are stored as secrets on the [shared Cloudflare gateway](https://gateway-service.app). WhoisXML lookups, product balances, and Google Web Risk use [AppServices](https://github.com/twodayslate/app-services-swift) to route requests through that gateway. User-provided keys override the hosted key through a request header.

Open `ec3730.xcworkspace` and run the `ec3730` scheme to test purchases locally with `ec3730/Store.storekit`. The `ec3730Tests` target uses the same catalog for its StoreKit tests.

See [Gateway integration](docs/Gateway.md) for upstream secrets and live verification tests. [Treg Host tools](docs/Treg.md) add paid Mail Security, Domain Authority, Backlink Summary, and Search Traffic checks.

WhoisXML and Google Web Risk require App Attest for NetUtils. Device and release builds fail if app verification is unavailable. Debug physical-device builds use the separate `netutils-development` App Attest identity. Debug simulator runs use `netutils` and can use an app-scoped credential injected through `NETUTILS_GATEWAY_DEVELOPER_KEY`; keep its value outside the repository.

### Releasing

[Successful pushes to `master` publish to TestFlight](docs/TestFlight.md) using
the `testflight` GitHub environment. [fastlane](https://fastlane.tools/) is used
for screenshots.

## Credits

Icons by [Nucleo](https://nucleoapp.com/)
