# Consumable credit pricing

Pricing decision for [issue #200](https://github.com/twodayslate/NetUtils/issues/200), December 23, 2026, with provider costs checked against the highest published unit rates on December 24, 2026. The App Store Connect products below are saved drafts. The app implementation uses the configurable catalog in `CreditCatalog.swift`. See [credit accounting](Credits.md) for persistence, migration, charging rules, and release checks.

## Packs

| Product ID | Credits granted | USD base price | Extra credits per dollar versus the 10,000-credit base pack | App Store Connect ID |
| --- | ---: | ---: | ---: | --- |
| `credits.tier1` | 500 | $0.99 | Small top-up | 6851272247 |
| `credits.tier2` | 10,000 | $9.99 | — | 6851272948 |
| `credits.tier3` | 60,000 | $49.99 | 19.90% | 6851273447 |
| `credits.tier4` | 130,000 | $99.99 | 29.88% | 6851273889 |

All four are consumables with English (U.S.) display names and descriptions, availability in all 175 current storefronts and future storefronts, and Apple-calculated regional prices. The bonus comparison uses USD; regional price rounding can change the effective comparison.

Product IDs and internal reference names (`NetUtils Credits Tier 1` through `NetUtils Credits Tier 4`) intentionally omit quantities and prices so they can remain stable when pack values change. Customer display names currently include the quantity, such as `10,000 NetUtils Credits`, and descriptions use `10,000 shared credits for paid NetUtils lookups.` Update this editable text when changing a pack's grant.

The implementation must map each stable product ID to its configured credit grant; do not parse quantities from product IDs. Record the granted quantity with each fulfilled transaction so later configuration changes do not recalculate credits already granted. Coordinate future grant changes with the quantities shown to customers.

The earlier quantity-based drafts below are set to **Remove from Sale** and must be excluded from the app's new purchase catalog. They are retained as drafts rather than deleted.

| Retired product ID | App Store Connect ID |
| --- | --- |
| `credits.500` | 6851271427 |
| `credits.1000` | 6851242876 |
| `credits.5000` | 6851243443 |
| `credits.10000` | 6851244648 |
| `credits.55000` | 6851260778 |
| `credits.60000` | 6851269844 |
| `credits.125000` | 6851261642 |
| `credits.150000` | 6851270250 |

The first consumables require review screenshots and submission with a new app version. None has been submitted for review.

## Cost model

Use one shared NetUtils credit balance. One NetUtils credit budgets **$0.0005 of provider cost**. Convert a service's cost to credits and round up to the next multiple of **10**, with a minimum charge of **10 credits** for a billable operation. For example, 79 becomes 80, 14 becomes 20, and 1 becomes 10; existing multiples of 10 stay the same. Provider credits and NetUtils credits are different units. Use the highest published paid unit rate for each provider product, with any higher owner-confirmed rate retained as a conservative budget. Compare all published pack sizes and subscription periods; annual provider prices are divided by twelve monthly allowances. Subscriptions assume their full allowance is consumed. Custom quotes and unused allowances are outside this unit-cost comparison.

The selected USD prices are $9.99, $49.99, and $99.99 with 10,000, 60,000, and 130,000 credits, plus a 500-credit top-up for $0.99. The largest pack leaves room for the same-priced annual plan to offer more credits while both meet the 10% margin floor. Correcting provider charges changes how many lookups each pack funds; pack quantities, purchase prices, subscription allowances, and previously granted credits are unchanged.

The owner confirmed a DRS replenishment rate of **$30 per 1,000 credits**, or **$0.03 per DRS credit**, on December 24, 2026. At the $0.0005 provider budget per NetUtils credit, charge **60 NetUtils credits per DRS credit**. This replaces the earlier $29 estimate. Provider units must also match the exact endpoint and request mode: a reverse IP/MX/NS/DNS lookup uses five DRS credits, and Subdomains uses ten, rather than the one unit previously budgeted for each.

The base pack budgets $5.00 in provider cost. With the owner's confirmed 15% Apple commission, its $9.99 price yields $8.4915 before other costs and taxes: a 69.83% markup over the provider budget. The 60,000-credit pack budgets $30.00 and yields $42.4915, a 41.64% markup. The largest pack budgets $65.00 and yields $84.9915, a 30.76% markup. The 500-credit top-up budgets $0.25 and yields $0.8415, a 236.60% markup. The requirement is at least 10% of the USD customer price remaining after the 15% Apple commission and provider budget. The 130,000-credit pack leaves $19.9915, or 19.99% of its price. Gateway overhead, taxes, refunds, and unused subscription allowances remain additional costs.

The annual plan has the lowest receipts per credit among the new paid products: $99.99 × 0.85 / 144,000 = **$0.00059021875**. A tool whose cost fits the $0.0005 credit budget therefore leaves at least **12.99% of the USD customer price** after Apple and the provider. The service-cost regression test checks all 27 paid tools against independent provider purchase quotes and endpoint unit counts; the product-margin test checks the budget against configured StoreKit prices and grants.

## Planned service charges

These charges are configured in `CreditCatalog.swift`. A complete lookup means one invocation of each of the 27 current paid tools, without extra pages or retries. Some tools require a different kind of input, so this budget sums the catalog even when every tool would not be applicable to the same hostname.

| Tool | Provider cost basis per invocation (USD) | NetUtils credits |
| --- | ---: | ---: |
| WHOIS | $0.03000 | 60 |
| Domain Availability (WHOIS balance) | $0.03000 | 60 |
| DNS | $0.00700 | 20 |
| Reputation (current `fast` mode) | $0.39000 | 780 |
| Contacts | $0.03950 | 80 |
| Website Categorization | $0.02500 | 50 |
| Geolocation | $0.00049 | 10 |
| Reverse IP (5 DRS credits) | $0.15000 | 300 |
| Reverse MX (5 DRS credits) | $0.15000 | 300 |
| Reverse NS (5 DRS credits) | $0.15000 | 300 |
| Reverse DNS (5 DRS credits) | $0.15000 | 300 |
| Reverse WHOIS (1 DRS credit) | $0.03000 | 60 |
| Subdomains (10 DRS credits) | $0.30000 | 600 |
| Domains & Subdomains Discovery (11 DRS credits) | $0.33000 | 660 |
| IP Netblocks | $0.00690 | 20 |
| SSL Certificates | $0.01700 | 40 |
| Threat Intelligence (current 100-result limit) | $0.02580 | 60 |
| Website Screenshot (1 DRS credit) | $0.03000 | 60 |
| Domain Info (5 DRS credits) | $0.15000 | 300 |
| VPN & Proxy Detection | $0.00010 | 10 |
| Website Technologies (TechRecon) | $0.00690 | 20 |
| Typosquatting (`checkDomain`, 1 DRS credit) | $0.03000 | 60 |
| Google Web Risk (Lookup API) | $0.00050 | 10 |
| Mail Security (Crawl4AI via Treg) | $0.00045 | 10 |
| Domain Authority (Moz via Treg) | $0.006667 | 20 |
| Backlink Summary (DataForSEO via Treg) | $0.024036 | 50 |
| Search Traffic (SpyFu via Treg, one month) | $0.00050 | 10 |
| **Complete catalog lookup** | **$2.080843** | **4,250** |

Five complete lookups cost **21,250 credits**. The 10,000-credit base pack covers **two** complete catalog lookups, so the earlier five-lookup target cannot be met with the current pack quantity and service charges. Preserving that target requires a separate decision about pack price and quantity; increasing its grant alone to 21,250 would budget $10.625 of provider cost against $8.4915 after Apple's commission on a $9.99 sale. Reputation remains in `fast` mode; switching to `full` would require 2,340 credits for Reputation and raise a complete lookup to 5,810 credits.

Brand Alerts is not implemented or included in these totals. The existing Typosquatting tool calls Bulk Registration Risk's basic `checkDomain` endpoint for one DRS credit. If Brand Alerts is added later, a standard purchased report costs ten DRS credits ($0.30; 600 NetUtils credits); including typos costs 300 DRS credits ($9.00; 18,000 NetUtils credits). It must not inherit the basic Typosquatting charge.

Treg endpoint prices and fixed request limits were checked on December 28, 2026. See [Treg pricing evidence](Treg.md#pricing-evidence-december-28-2026).

## Sources and assumptions

- The provider's [public pricing data](https://drs.whoisxmlapi.com/get-pricing), loaded by its pricing pages, was retrieved on December 24, 2026. The highest published paid unit rates for [Reputation](https://domain-reputation.whoisxmlapi.com/api/pricing), Contacts, and [Website Categorization](https://website-categorization.whoisxmlapi.com/api/pricing) are $39/100, $79/2,000, and $25/1,000 respectively. These replace the historical purchase rates that underpriced the three tools. [WHOIS](https://whois.whoisxmlapi.com/pricing) has a highest published rate of $50/2,000 ($0.025); WHOIS and Domain Availability retain the higher $0.03 budget from the owner's purchase history.
- DRS uses the owner's confirmed $30/1,000 replenishment rate. Request unit counts were checked on December 24, 2026: [Reverse IP](https://reverse-ip.whoisxmlapi.com/api/documentation/making-requests), [Reverse MX](https://reverse-mx.whoisxmlapi.com/api/documentation/making-requests), [Reverse NS](https://reverse-ns.whoisxmlapi.com/api/documentation/making-requests), and [Reverse DNS](https://reverse-dns.whoisxmlapi.com/api/documentation/making-requests) cost five DRS credits with `includeAdditionalChecks=0`, which the app sets explicitly; enabling those checks would cost seven. [Subdomains](https://subdomains.whoisxmlapi.com/api/pricing) costs ten; [Discovery](https://domains-subdomains-discovery.whoisxmlapi.com/api/documentation/making-requests) costs eleven with both domain and subdomain filters; [Domain Info](https://domain-info.whoisxmlapi.com/api/pricing) costs five; [Reverse WHOIS](https://reverse-whois.whoisxmlapi.com/api/pricing), [Screenshot](https://website-screenshot.whoisxmlapi.com/api/pricing), and [Bulk Registration Risk `checkDomain`](https://bulk-registration-risk.whoisxmlapi.com/api/documentation/making-requests) cost one. [Brand Alert pricing](https://brand-alert.whoisxmlapi.com/api/pricing) documents the separate ten- and 300-credit modes.
- Other products use their highest published paid replacement rates, including products still on trials: [DNS](https://dns-lookup.whoisxmlapi.com/api/pricing) $14/2,000; [Geolocation](https://ip-geolocation.whoisxmlapi.com/api/pricing) $49/100,000; [IP Netblocks](https://ip-netblocks.whoisxmlapi.com/api/pricing) $69/10,000; [SSL Certificates](https://ssl-certificates.whoisxmlapi.com/api/pricing) $17/1,000; [Threat Intelligence](https://threat-intelligence.whoisxmlapi.com/api/pricing) $129/5,000. These one-time rates were checked in the same public pricing data on December 24, 2026.
- [TechRecon](https://techrecon.whoisxmlapi.com/api/pricing) offers subscription plans only; its highest published unit rate is $69/month for 10,000 queries. [VPN & Proxy Detection](https://vpn-proxy-detection.whoisxmlapi.com/api/pricing) costs $100/1,000,000 for a one-time purchase or $1/month for 10,000 lookups, both $0.0001 per lookup at full use. These rates were checked in the same pricing data. Unused subscription allowances increase effective cost. No provider subscription was purchased or changed.
- [Google Web Risk](https://cloud.google.com/web-risk/pricing) allows 100,000 Lookup API calls per month free, then charges $0.50/1,000. The budget uses the paid Lookup API rate. It does not apply to the more expensive Lookup + Update confirmation flow.
- Provider query counts follow the current app's single-response settings and the larger DRS costs documented in [Gateway.md](Gateway.md). The provider's [Reputation documentation](https://domain-reputation.whoisxmlapi.com/api/documentation/making-requests) specifies one provider credit for `fast` mode and three for `full` mode.
- Revalidate the published replacement rates before release, and update the provider quotes in the regression test together with the catalog and complete-lookup totals when service prices, query modes, or result limits change. This provider-only budget does not include gateway overhead, taxes, refunds, or the fixed cost of unused provider subscription allowances.

## Credit subscriptions and legacy conversion

The new shared subscription catalog replaces provider-specific subscriptions for new purchases. No free introductory allowances are configured for the new plans. The annual plan grants 144,000 credits over its paid year, 10.77% more than the same-priced 130,000-credit pack. Weekly and monthly discounts compare their recurring allowances with ordinary one-time packs; the largest pack can offer a better rate than those shorter subscriptions.

| Product ID | USD price | Grant schedule | Provider budget per paid term | Remaining after Apple and provider budget | Percentage of customer price |
| --- | ---: | --- | ---: | ---: | ---: |
| `credits.weekly` | $0.99/week | 800 on purchase and each weekly renewal | $0.40 | $0.4415 | 44.60% |
| `credits.monthly` | $9.99/month | 11,000 on purchase and each monthly renewal | $5.50 | $2.9915 | 29.94% |
| `credits.yearly` | $99.99/year | 12,000 at purchase and on each of the next 11 monthly anniversaries | $72.00 | $12.9915 | 12.99% |

Existing subscriptions keep their prices and paid periods. WHOIS monthly and annual plans grant 1,100 per month; monapi monthly and annual plans grant 1,700 per month. The stored USD test prices are $0.99/$10.49 for WHOIS and $1.49/$14.99 for monapi. Their provider-only margins are 29.44%, 22.08%, 27.95%, and 16.95%, respectively. Existing introductory trials receive one normal installment, without advancing a whole annual allowance. Revalidate these legacy storefront prices before release.

Lifetime conversions are one-time grants: `whois.onetime` gets 300,000, `monapi.onetime` gets 375,000, and `googlewebrisk.onetime` gets 10,000 shared credits. They do not expire. These are migration commitments for previously paid purchases, not the economics of new sales.
