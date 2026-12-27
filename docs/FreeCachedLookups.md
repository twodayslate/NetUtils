# Free cached lookups

Only `https://example.com/` uses the shared 90-day server cache and costs no NetUtils credits with standard request options.

The URL field and lookup execution share `CachedLookupPolicy`, so the credit estimate updates while editing. Scheme-less input gains HTTPS; an empty field uses the `example.com` default. The query bar displays **0 credits (cached)**, with a zero-use progress ring. Its summary explains the 90-day snapshot age and lists enabled tools at no charge. These queries work without an iCloud balance. Purchases and other hosted credit lookups retain their iCloud requirement.

During the onboarding demo, the credit area instead highlights **Free now** on the same line as a crossed-out **X credits** estimate when the selected tools would otherwise use credits. The reference price uses the demo's effective tools and options, respects personal API keys, and never affects credit checks or charges. If the normal estimate is zero, no comparison price is shown. Basic-tools-only demos show **More checks** beside the free offer. The credit summary explains the normal estimate separately from the zero demo cost. The arrow callout says **Query for insights**; the free message appears in the query bar.

Empty tool cards omit purchase prompts while a free cached URL is selected.

After the guide, **More checks** on a successful basic lookup offers a single additional check for the displayed host. The guide goal suggests a certificate, mail DNS records or network details. Exploration and unanswered goals open the list of checks. IP addresses only offer network details. The demo, URL parsing alone and failed or empty lookups do not trigger the prompt.

The automatic prompt waits for StoreKit to finish checking purchase history, including credit packs. It opens after the first eligible lookup for users without purchase history, a pending purchase or a personal WhoisXML key. If the wallet is unavailable, any unexpired purchase request on the device pauses automatic offers until the wallet is identified or the request expires.

Opening **Lookup Credits**, **Focus**, **Share** or the **Disable Tool** confirmation cancels the automatic offer for that lookup. Before presenting, Host checks that at least one qualifying result from the lookup is still visible. An interrupted offer stays due for the next eligible lookup. Users can open **More checks** manually while history loads. Closing it with **Not now** or a swipe defers it for three more eligible lookups. Reopening it manually starts the same interval. The countdown is stored locally across launches.

Turning off paid tools for one lookup also qualifies. When paid defaults return, the plus button beside the domain reopens **More checks** for the completed lookup. The credit indicator continues to show the next lookup’s estimate.

Additional results stay pinned above the regular results until the next personal lookup. Moving or dragging a regular tool skips pinned results and preserves the saved positions of hidden tools and any tools temporarily replaced by additional results.

Purchasing credits keeps the selected tools and domain intact. Only a separate confirmation runs the selected check at the displayed maximum credit cost. If a legacy purchase converts to credits and the check would exceed that maximum, NetUtils stops before reserving credits or sending the paid request. The user can review the new price and confirm again. The extra result appears with the basic results and in history. It stays out of future lookups and schedules unless the user enables that tool.

Both onboarding plan pickers use the advertised all-tools estimate for a non-example host. The plan picker for a single extra check uses that check’s quote. Each picker flags products that would still leave the user short after applying the current balance.

Onboarding starts with an optional goal question: fix a website or connection, check a domain or email, research domains, or learn and explore. The query bar stays hidden on this page; Continue and Just show me around stay pinned above the tab bar in the same floating glass surface used by the query controls. Advancing morphs that surface into the query bar and Continue into Lookup; Back reverses the transition. Reduce Motion uses a brief materializing transition. The selected answer is stored only in local preferences and tailors the demo introduction, investigation context, and final paid-tools message. Back and Settings replay let the user change their answer; Just show me around continues with the general guide.

The second page is a manual example.com demo and stays visible until the user taps Lookup and receives results. It leads to all four investigations (email policies, certificates, infrastructure, and subdomains), then a choice of tools for the user's own domain. Troubleshooting starts with certificates, research starts with infrastructure, and investigation or exploration starts with email. Progress and a back chevron stay pinned at the top while the page scrolls, following the selected order. In compact landscape at accessibility text sizes, the header scrolls with the page and the query bar places its credit and action controls in one row, leaving room to read the guide. The first page omits Back and Skip Guide because Just show me around already offers the optional route. From page two onward, the header's Skip Guide button opens the confirmation. The floating guide follows the same order; Expand or Continue Investigation opens the current page.

How Host Works appears inline only on the demo page. The toolbar PiP button opens Browse Tools before any lookup, or returns to results after a lookup. The demo page's sticker waits for the welcome-to-Lookup morph to finish, then pops in as the curved arrow draws toward the button. Reduce Motion uses a brief fade. The prompt floats outside the scroll view and points to the actual Lookup button, adapting to the query bar's layout without intercepting touches. It disappears while querying and on later pages. The tool filter's Host Guide action returns to onboarding rather than opening a separate help sheet.

The expanded guide locks the query bar to `example.com` through all four investigations. Demo requests use a temporary copy of the tool options and check cache eligibility again before dispatch. They preserve saved defaults and the user's next-lookup overrides. The final page restores the user's domain input and offers credits, subscriptions, or basic tools only.

Skip Guide asks for confirmation and explains how to reopen onboarding in Settings → Host → Show Onboarding Again. Continue Guide cancels without leaving the current page. Confirming Skip Guide, closing the floating guide, and Use Basic Tools Only keep onboarding dismissed across launches. Enter My Domain on the final page also remembers completion, while keeping the floating guide available for the current session. Back to Start and Settings → Host → Show Onboarding Again clear completion and return to the goal question with the saved answer selected. Returning to the introduction keeps the user's draft separate from the free example.

If no tools are enabled or every tool is excluded for this lookup, the example.com demo temporarily runs local URL parsing so Lookup can still produce results and advance the guide. This result does not change saved tool inclusion, visibility, order, request options, or the user's next-lookup overrides. The next normal lookup removes the temporary result and respects the user's tool selection.

Each investigation starts with a question and a basic result, followed by an explicit reveal of the paid tool's added fields. Email compares a simple IP lookup with MX and SPF records; certificates compares DNS filtering with certificate hostnames, issuer, and expiration; infrastructure compares an IP lookup with the network name, allocated IP range, and provider from IP Netblocks; subdomains compares basic WHOIS with discovered hostnames. Fields come from the actual query response, without audit metadata, unrelated certificate-chain records, or fabricated findings. Null MX and the exact SPF policy `v=spf1 -all` receive explanations only when present in the returned records. Empty results are explained honestly and unavailable queries offer Retry. Each page provides context for using that check on the user's own domains.

These pages run isolated free and hosted section models with factory request options. Hosted previews use the same confirmed 90-day cache path as normal free queries, without reading a credit balance or changing the user's enabled tools, saved options, domain entry, or lookup history. Each result names its source and shows when it was checked. Moving between pages clears the previous fields and resets the reveal to basic results; Back can reuse a successful comparison for five minutes. Progress and the floating guide use the same seven-page sequence, and expanding the guide preserves the current investigation.

The guide animates between the full page and its pinned PiP position. Dragging tracks the finger directly, then springs to the selected edge on release, including short drags that return to the same edge. Cancelled drags also return to their pin. Reduce Motion disables the pinning spring and uses a short fade for expanding and collapsing. The full guide temporarily removes the results table from the accessibility hierarchy and restores the same table when the user returns. The free example button is hidden while example.com results are displayed.

Only the example.com root URL qualifies. Previously free Google, Apple, Amazon, and zac.gorak.us URLs follow normal credit rules. Different paths, query strings, fragments, subdomains, HTTP, non-default ports, and embedded credentials follow normal credit rules.

Existing schedules that would lose a free hosted lookup pause before their next run. Review and re-enable them in Host settings under Scheduled Queries. Schedules using only local tools keep running.

The app owns this allowlist and the decision to make these lookups free. All 23 hosted tools send their normal provider request with `x-gateway-cache-ttl: 7776000`, including when a personal API key is configured. Personal keys are omitted from free cache requests. Other URLs keep the existing live/personal-key behavior. Local DNS, URL parsing, and free DNS-based tools continue to run normally.

The app requires generic gateway cache protocol version 2 before dispatch, then requires a confirmed, unexpired snapshot with the requested 90-day lifetime. Version 2 supports server-configured response validation before a new snapshot is saved. HTTP-200 JSON error envelopes, malformed JSON, and invalid screenshot encodings are rejected by the configured services and leave the next request free to retry. Validation does not reclassify existing fresh cache hits or change their identity. The app supplies no validation rules in request headers.

It skips provider balance checks, credit reservations, and live device caches on this path. Unavailable or unconfirmed data produces an error without a paid live fallback. Cached mode has a separate request identity from live mode, and each new query consults the server so device caches cannot extend the 90-day TTL.

Cached provider requests use canonical URL inputs and fixed application headers across devices. The three IP-based tools obtain their first sorted valid address from the shared cached WhoisXML DNS snapshot instead of device DNS. The gateway does not resolve domains or know which providers or URLs are free.

## Server dependency

[Gateway #33](https://github.com/twodayslate/gateway/pull/33) raises the maximum TTL from 30 to 90 days. Confirm deployment before releasing the client. A gateway with the old limit rejects the 7,776,000-second request and the app reports unavailable data without a paid fallback.

Server implementation: [gateway #31](https://github.com/twodayslate/gateway/pull/31), with server-owned response validation and protocol version 2 from [gateway #32](https://github.com/twodayslate/gateway/pull/32).

Deploy the generic gateway cache implementation and its D1 migration before releasing the app. The server fingerprints the normal upstream request (including application headers, body, credentials, app/service scope, and requested TTL), stores shared snapshots, and coordinates a short global fill lease. The first cache miss runs the lookup and returns its result after the snapshot is committed. Later callers reuse that result for 90 days. Concurrent callers may need to retry while it fills. Failed lookups are not saved as cached responses and release their lease immediately so a later request can try again. Interrupted fills recover after a lease of at most two minutes, independently of the 90-day data lifetime.

See the gateway's `CACHING.md` for protocol, deployment, and targeted inspection of errors saved by an older cache implementation. This app change alone does not enable the feature on an older gateway: it fails before sending a free lookup when `GET /_gateway/cache` does not return version 2, including a version 1 gateway that supports only HTTP-status validation.

## Native UI captures

See the [Host onboarding walkthrough and animated PiP transitions](ui-previews/host-onboarding/README.md).
