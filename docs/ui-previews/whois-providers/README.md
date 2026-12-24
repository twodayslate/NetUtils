# WHOIS and provider labels

Captured from NetUtils on an iPhone 17 Pro simulator running iOS 27.3.

The direct tool is named **WHOIS**. Paid tools show a gray provider suffix; free tools only need a suffix when another free tool has the same title. There are currently no duplicate free tool titles. **Web Risk** uses **Google** as its provider, and the NSFW check identifies its provider as **Cloudflare**. Native iOS menus render their labels using the system menu text color.

WHOIS results for `example.com` were captured from a live lookup. The JSON preserves the original raw response; the text export uses LF line endings. The paid WHOIS focused detail and Usage screenshots use built-in sample data.

[Complete live WHOIS JSON](example-com-whois.json) · [Raw WHOIS text](example-com-whois-raw.txt)

| View | Screenshot |
| --- | --- |
| Tool cards | <a href="01-host-tools.png"><img src="01-host-tools.png" alt="Tool cards" width="260"></a> |
| Additional paid tools | <a href="02-more-paid-tools.png"><img src="02-more-paid-tools.png" alt="Additional paid tools" width="260"></a> |
| Visibility filter | <a href="03-tool-filter.png"><img src="03-tool-filter.png" alt="Visibility filter" width="260"></a> |
| Enabled tools, including Web Risk from Google | <a href="04-enabled-tools.png"><img src="04-enabled-tools.png" alt="Enabled tools, including Web Risk from Google" width="260"></a> |
| Disabled tools | <a href="04b-disabled-tool.png"><img src="04b-disabled-tool.png" alt="Disabled tools" width="260"></a> |
| Live WHOIS response for example.com | <a href="05-live-whois.png"><img src="05-live-whois.png" alt="Live WHOIS response for example.com" width="260"></a> |
| Focused WHOIS details | <a href="06-focused-whois.png"><img src="06-focused-whois.png" alt="Focused WHOIS details" width="260"></a> |
| Raw WHOIS response | <a href="07-raw-whois.png"><img src="07-raw-whois.png" alt="Raw WHOIS response" width="260"></a> |
| Cloudflare provider | <a href="08-cloudflare.png"><img src="08-cloudflare.png" alt="Cloudflare provider" width="260"></a> |
| Saved WHOIS response | <a href="09-saved-whois.png"><img src="09-saved-whois.png" alt="Saved WHOIS response" width="260"></a> |
| Time Machine | <a href="10-time-machine.png"><img src="10-time-machine.png" alt="Time Machine" width="260"></a> |
| WHOIS comparison | <a href="11-comparison.png"><img src="11-comparison.png" alt="WHOIS comparison" width="260"></a> |
| Credit cost breakdown | <a href="12-credit-costs.png"><img src="12-credit-costs.png" alt="Credit cost breakdown" width="260"></a> |
| Paid WHOIS focused title, using built-in sample data | <a href="13-paid-focus.png"><img src="13-paid-focus.png" alt="Paid WHOIS focused title, using built-in sample data" width="260"></a> |
| Usage chart legend and paid tool row | <a href="14-usage-overview.png"><img src="14-usage-overview.png" alt="Usage chart legend and paid tool row" width="260"></a> |
| Direct WHOIS usage details | <a href="15-direct-usage.png"><img src="15-direct-usage.png" alt="Direct WHOIS usage details" width="260"></a> |
| Paid WHOIS usage title, legend, and charges | <a href="16-paid-usage.png"><img src="16-paid-usage.png" alt="Paid WHOIS usage title, legend, and charges" width="260"></a> |
| Recent uses of both WHOIS tools | <a href="17-usage-activity.png"><img src="17-usage-activity.png" alt="Recent uses of both WHOIS tools" width="260"></a> |

Validation: 48 targeted unit tests and the provider-label UI test passed after rebasing onto `1c78a50`. The unit tests cover direct lookup fields and errors, cancellation, stale responses, history restoration, independent tool visibility and ordering, credit usage, and the upstream WHOIS parsing regression. The screenshot capture also exercised saved WHOIS results, focused details, Time Machine, and comparison.

After the Usage review fix, 32 targeted unit tests and three Usage UI tests passed. These verify separate WHOIS counts and provider labels in chart legends, tool rows, detail titles, recent uses, and recent charges. Chart accessibility labels also include providers.
