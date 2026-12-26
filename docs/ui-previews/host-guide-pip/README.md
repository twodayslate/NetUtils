# Host guide before and after

**Before** shows `master` at `82f4d4e`. **After** shows the updated guide in this PR. Both builds ran on the iPhone 17 simulator with iOS 27.3. The Infrastructure, Subdomains and Certificates pairs use the same local sample records, guide steps and pin positions in both builds.

## Enter your domain

With the keyboard open and larger accessibility text enabled, the last page keeps the step number, title and back button visible. The cursor shows where to type.

| Before | After |
| --- | --- |
| <img src="before-keyboard.png" alt="The floating guide above the focused field has no title or step number" width="320"> | <img src="after-keyboard.png" alt="Step 7 of 7 shows Enter your domain and a back arrow above the focused field" width="320"> |

## Browse Tools during the demo

Browsing tools keeps the field locked to `example.com`. The bar shows the free demo price. Personal lookup options and scheduling become available on the last page or after leaving the guide.

| Before | After |
| --- | --- |
| <img src="before-browse-tools.png" alt="Browse Tools shows an editable URL field, tool options and scheduling" width="320"> | <img src="after-browse-tools.png" alt="Browse Tools shows example.com and the Free now price with only the lookup button" width="320"> |

## Infrastructure with the guide pinned at the bottom

The guide scrolls to IP Netblocks and highlights the heading above the card.

| Before | After |
| --- | --- |
| <img src="before-infrastructure.png" alt="The infrastructure question appears over Parse URL" width="320"> | <img src="after-infrastructure.png" alt="IP Netblocks and its sample record are visible above the Infrastructure step" width="320"> |

## Subdomains with the guide pinned at the top

The results leave room for the card so the highlighted heading stays visible below it.

| Before | After |
| --- | --- |
| <img src="before-subdomains.png" alt="The floating question covers part of Parse URL" width="320"> | <img src="after-subdomains.png" alt="Domains and Subdomains Discovery is highlighted below the pinned guide" width="320"> |

## Certificates in landscape

When vertical space is tight, the guide sits beside the results. The highlighted heading stays below the navigation bar as the rows finish loading.

**Before**

<img src="before-certificates.png" alt="The compact guide covers the right side of Parse URL and has no step title" width="720">

**After**

<img src="after-certificates.png" alt="The highlighted SSL Certificates heading appears beside the Certificates step and its navigation buttons" width="720">

## Email with free tools only

The guide names the topic and lets you move between steps or open the free and paid comparison. The lookup bar still flags missing data.

| Before | After |
| --- | --- |
| <img src="before-basic-tools.png" alt="Host Guide shows an email question with Continue Investigation" width="320"> | <img src="after-basic-tools.png" alt="Email has back and next arrows and a Compare Free and Paid button" width="320"> |

## Case study

The lookup page introduces `example.com` under “A Case Study” and explains when you can enter your own domain.

| Before | After |
| --- | --- |
| <img src="before-case-study.png" alt="Try a demo lookup with example.com below the introduction" width="320"> | <img src="after-case-study.png" alt="A Case Study with example.com as a blue monospaced subtitle" width="320"> |

## How Host Works

The instructions explain how to page through results, pin the guide and expand the comparison.

| Before | After |
| --- | --- |
| <img src="before-guide-instructions.png" alt="Instructions for dragging and expanding the guide and running the free example" width="320"> | <img src="after-guide-instructions.png" alt="Shorter instructions introduce the arrows, pinning and the comparison" width="320"> |

## Review follow-up

The next three comparisons start from the reviewed build at `9492e39`. They show the same actions on the iPhone 17 simulator before and after the fixes.

### Entering a domain in landscape

With the keyboard open, the guide moves beside the query bar. Back, Expand, Close and Review Paid Tools stay visible.

**Reviewed build**

<img src="review-landscape.png" alt="The query bar obscures the final step of the guide" width="720">

**After**

<img src="after-landscape.png" alt="The focused URL field and the guide sit side by side above the keyboard" width="720">

### Pinning while reading Subdomains

After scrolling to record 22 in a list of 500, choose Pin to Top. The guide moves and record 22 stays in view.

| Reviewed build | After |
| --- | --- |
| <img src="review-scroll.png" alt="Pinning the guide jumps back to record 1" width="320"> | <img src="after-scroll.png" alt="Record 22 remains visible below the pinned guide" width="320"> |

### Results without a highlighted tool

On the last step, the first result remains readable below the top pin even though the guide has no section to highlight.

| Reviewed build | After |
| --- | --- |
| <img src="review-personal.png" alt="The guide covers the Parse URL heading and host" width="320"> | <img src="after-personal.png" alt="Parse URL and the example.net result are visible below the guide" width="320"> |

## Repeating the demo, larger text and rotation

These comparisons start from the reviewed build at `04b0d3d` on the same iPhone 17 simulator.

### Repeating the demo after a personal lookup

Look up `example.net` on step 7, go back, run `example.com` again and return to step 7. The Host row now matches the personal domain in the field. The guide also checks each tool’s request settings so a paid Full Reputation result cannot replace the free Fast result.

| Reviewed build | After |
| --- | --- |
| <img src="review-repeat-demo.png" alt="The field says example.net but the Host row says example.com" width="320"> | <img src="after-repeat-demo.png" alt="The field and the Host row both say example.net" width="320"> |

### Largest accessibility text in landscape

With free tools selected and the keyboard open, the actions fit on one row. The URL field keeps the selected text size.

**Reviewed build**

<img src="review-large-text.png" alt="The keyboard covers the guide title, Review Paid Tools and part of Lookup" width="720">

**After**

<img src="after-large-text.png" alt="The URL field, Lookup, guide controls and Review Paid Tools are above the keyboard" width="720">

### Rotating while reading Subdomains

Scroll to the middle of a group of records, rotate to landscape and turn the phone upright again. The same records stay in view. Moving to the next guide page still scrolls to its section.

| Reviewed build | After |
| --- | --- |
| <img src="review-rotation.png" alt="The list jumps to the Subdomains heading and record 1" width="320"> | <img src="after-rotation.png" alt="The list stays near record 20 after rotating" width="320"> |

## Replaying all tools

Both screenshots show step 3 after **Show Onboarding Again** in Host settings. Only Parse URL was enabled for personal lookups. On `master`, the repeated demo still showed only Parse URL. The updated guide restores Simple IP Lookup, scrolls to it and highlights the result above the floating guide.

| Before | After |
| --- | --- |
| <img src="before-replay-tools.png" alt="Only Parse URL appears after repeating the demo" width="320"> | <img src="after-replay-tools.png" alt="Simple IP Lookup is visible and highlighted above the Email guide" width="320"> |

The simulator uses a local two-tool fixture, so the missing-data warning stays visible. A separate test exercises all 27 tools with simulated hosted responses and verifies that no credits are used. Returning to a personal lookup restores its original selection and results.

## Returning to the guide

These pairs compare the reviewed build at `1927c0a` with the fixes. The first two use the iPhone 17 simulator. The last uses the iPad Pro simulator.

### Reopening an existing result

After closing the guide, look up `example.com` using standard options and reopen Host Guide. The result stays on screen and the guide no longer prompts for a duplicate lookup.

| Reviewed build | After |
| --- | --- |
| <img src="review-reopen.png" alt="The result disappears and the guide offers Try example.com for Free" width="320"> | <img src="after-reopen.png" alt="The existing Parse URL result is visible above the Email guide" width="320"> |

### Back with all tools disabled

The first demo can use a temporary Parse URL row. After a personal lookup on step 7, Back restores that row without enabling any personal tools. Returning to step 7 still shows the original tool selection.

| Reviewed build | After |
| --- | --- |
| <img src="review-fallback.png" alt="Back shows No Enabled Tools and asks for another demo" width="320"> | <img src="after-fallback.png" alt="Back restores the temporary example.com result on step 6" width="320"> |

### Expired DNS comparison

Both builds use the same local test responses. The first lookup succeeds, then the repeated lookup and subsequent DNS requests fail. Expanding the guide now offers Retry instead of showing the earlier email records.

| Reviewed build | After |
| --- | --- |
| <img src="review-expired.png" alt="The guide still displays the previous MX and SPF results after DNS fails" width="430"> | <img src="after-expired.png" alt="The paid comparison reports an unavailable query and offers Retry" width="430"> |

## After a demo replay

These pairs compare the reviewed build at `34d80b1` with the fixes on iPhone 17. The simulator uses local sample data.

### Reopen after a new lookup

Hide Parse URL in the replay, close the guide and look up `example.com` with only Parse URL enabled. Reopening the guide keeps that latest result. A separate test verifies that an expired DNS response stays unavailable in both PiP and the expanded guide.

| Reviewed build | After |
| --- | --- |
| <img src="review-replay-reopen.png" alt="The Email guide brings back the previous Simple IP Lookup result" width="320"> | <img src="after-replay-reopen.png" alt="The current example.com Parse URL result stays visible when the Email guide reopens" width="320"> |

### Hide a tool after closing the guide

Close the replay, hide Parse URL and look up `example.net`. The personal filter stays active. **Show All Tools** reveals the result without another lookup.

| Reviewed build | After |
| --- | --- |
| <img src="review-personal-filter.png" alt="Parse URL reappears after the next personal lookup" width="320"> | <img src="after-personal-filter.png" alt="All Tools Hidden and Show All Tools appear for example.net" width="320"> |

### Hide the temporary parser

With all personal tools disabled, run the demo, submit a personal lookup on step 7 and tap Back. **Hide Tool** now hides the temporary Parse URL row. **Show All Tools** brings it back without changing personal settings.

| Reviewed build | After |
| --- | --- |
| <img src="review-parser-filter.png" alt="The temporary Parse URL result remains visible after Hide Tool" width="320"> | <img src="after-parser-filter.png" alt="The temporary result is hidden on step 6 and Show All Tools is available" width="320"> |

## Switching between domains

These screenshots compare `364bb0a` with the fixes on the iPhone 17 simulator.

### Focus and Share after Back

Look up `example.net/personal` on step 7, tap Back and choose **Focus** on Parse URL. The table shows `example.com` in both builds. Focus now shows the same host and path as the table.

| Reviewed build | After |
| --- | --- |
| <img src="review-result-focus.png" alt="Focus shows the personal host example.net and the path /personal" width="320"> | <img src="after-result-focus.png" alt="Focus shows example.com and its empty path" width="320"> |

A separate simulator check captured the text passed to **Share** using a temporary test view. The URL changed from `https://example.net/personal` to `https://example.com`. No data was sent.

### First demo with hidden tools

With only Parse URL enabled and hidden, run the demo. The guide now shows the successful result on step 3. Closing it restores the personal filter.

| Reviewed build | After |
| --- | --- |
| <img src="review-first-hidden.png" alt="All Tools Hidden and another Try example.com for Free button" width="320"> | <img src="after-first-hidden.png" alt="The first example.com result is visible above the Email guide" width="320"> |

### Nested groups after Back

Start with `https://example.com/` and leave Path Components expanded. Collapse Path Components for `example.net/red/blue` on step 7, then tap Back. The example keeps its group open. Next returns to the collapsed personal group.

| Reviewed build | After |
| --- | --- |
| <img src="review-result-groups.png" alt="Path Components is collapsed for the saved example" width="320"> | <img src="after-result-groups.png" alt="The example's Path Components group stays expanded and shows the root path" width="320"> |

## Tool failures and guide filters

These iPhone 17 screenshots compare `99423f6` with this update. The same local DNS fixture simulates a timeout in both builds.

### A failed tool stays in the list

Simple IP Lookup times out while Parse URL succeeds. Previously the alert disappeared on dismissal, leaving no record of which tool failed. The card now shows **Lookup failed** and explains why. Collapsing it keeps the warning visible. You can still move it or hide it.

| Reviewed build after dismissing the alert | After |
| --- | --- |
| <img src="review-tool-timeout.png" alt="Only Parse URL remains on the Email step after the DNS timeout" width="320"> | <img src="after-tool-timeout.png" alt="The Email step highlights Simple IP Lookup with a timeout message above the guide" width="320"> |

### Hiding a tool on the first demo

With only Parse URL enabled, hide it during the first demo, close the guide and look up `example.net`. The personal results still include Parse URL.

| Reviewed build | After |
| --- | --- |
| <img src="review-first-filter.png" alt="The personal lookup shows All Tools Hidden" width="320"> | <img src="after-first-filter.png" alt="The personal result shows the parsed example.net URL" width="320"> |

### Reopening a filtered replay

Hide both demo cards, close the guide, then reopen it from Filter Tools. The existing results return without another lookup or history entry.

| Reviewed build | After |
| --- | --- |
| <img src="review-reopen-filters.png" alt="The reopened guide shows All Tools Hidden and asks to run example.com again" width="320"> | <img src="after-reopen-filters.png" alt="The reopened Email step highlights the saved IP address and offers Compare Free and Paid" width="320"> |

## Reusing a lookup and saving failures

These iPhone screenshots compare `2796af6` with the follow-up fixes. The tests use local responses.

### Opening Host Guide during a lookup

Start a regular `example.com` lookup, open Host Guide before it finishes and hide Parse URL in the guide. These screenshots show the personal results after closing the guide.

| Reviewed build | After |
| --- | --- |
| <img src="review-pending-guide.png" alt="Closing the guide leaves all personal tools hidden" width="320"> | <img src="after-pending-guide.png" alt="Parse URL is still visible in the personal results" width="320"> |

### Repeating an existing example

With only Parse URL enabled, open the guide from an existing `example.com` result and advance to Email. Tap Lookup once. The guide now restores all tools on that first repeat. Reopening it also restores the original order of tools disabled for personal lookups.

| Reviewed build | After |
| --- | --- |
| <img src="review-adopted-example.png" alt="The first repeat still shows only Parse URL" width="320"> | <img src="after-adopted-example.png" alt="Simple IP Lookup appears and is highlighted on the first repeat" width="320"> |

### A lookup where every tool failed

When Simple IP Lookup is the only tool and times out, History now flags the failed lookup.

| Reviewed build | After |
| --- | --- |
| <img src="review-failed-history.png" alt="History says zero results" width="320"> | <img src="after-failed-history.png" alt="History marks the lookup as failed" width="320"> |

Open that entry to see which tool failed and why. Older entries with no saved payloads show **No Saved Results** because the original failure details were never recorded.

| Reviewed build | After |
| --- | --- |
| <img src="review-saved-timeout.png" alt="The saved lookup opens a blank results area" width="320"> | <img src="after-saved-timeout.png" alt="Simple IP Lookup shows Lookup failed and explains that the request timed out" width="320"> |

## Filters before the first demo

These iPhone 17 screenshots compare `acd6c50` with the fix, using Parse URL as the only enabled tool. The lookups run locally.

### Return to a personal lookup

Open Host Guide over `example.net`, hide Parse URL in the filter menu, then close the guide without running the demo. The original result stays visible.

| Reviewed build | After |
| --- | --- |
| <img src="review-before-demo-filter.png" alt="The guide filter leaves the personal lookup showing All Tools Hidden" width="320"> | <img src="after-before-demo-filter.png" alt="Parse URL still shows example.net after closing the guide" width="320"> |

### Reuse a hidden example

Look up `example.com`, hide Parse URL, then open Host Guide. The guide reveals the existing result and enables Next. It skips the repeat lookup prompt. Closing the guide restores the personal filter.

| Reviewed build | After |
| --- | --- |
| <img src="review-hidden-example.png" alt="The guide shows All Tools Hidden and asks to run example.com again" width="320"> | <img src="after-hidden-example.png" alt="The guide highlights the existing Parse URL result and shows the Next arrow" width="320"> |

## Lookup alerts and guide navigation

The reviewed build is `22a582e`. Both builds use the same local fixtures on an iPhone 17 simulator. The offline and timeout cases use simulated network errors.

### When the connection drops

A single alert asks the user to check their internet connection. After dismissal, the failed tool still shows the reason.

| Reviewed build | After |
| --- | --- |
| <img src="review-offline-alert.png" alt="Simple IP Lookup displays an offline warning only on the card" width="320"> | <img src="after-offline-alert.png" alt="An alert asks the user to check their internet connection" width="320"> |

### When the address is incomplete

Enter `https://` with a paid tool enabled and an unavailable credit balance. Lookup and Schedule Query explain how to correct the address. The field keeps the original text.

| Reviewed build | After |
| --- | --- |
| <img src="review-invalid-url.png" alt="Lookup is disabled for an incomplete address" width="320"> | <img src="after-invalid-url.png" alt="An alert asks for a valid domain or URL" width="320"> |

### When one tool times out

Open the guide while a hidden Simple IP Lookup is running for `example.com`. The guide shows the timeout on the tool once and lets the user retry.

| Reviewed build | After |
| --- | --- |
| <img src="review-guide-timeout.png" alt="The same timeout appears on the tool and in an alert with error code −1001" width="320"> | <img src="after-guide-timeout.png" alt="The card explains the timeout and the guide stays interactive" width="320"> |

### Reopening after a personal lookup

Look up `example.net` on the final page, close the guide and reopen it. Without a usable `example.com` result, the guide returns to A Case Study. Next becomes available after a successful demo. Closing the guide restores `example.net`.

| Reviewed build | After |
| --- | --- |
| <img src="review-resume-case-study.png" alt="The guide reopens on step 7 over personal results" width="320"> | <img src="after-resume-case-study.png" alt="The guide reopens on step 2 and offers the free example.com lookup" width="320"> |

### Changing tools while browsing

Hide Parse URL, then enable Simple IP Lookup in Manage Tools. The new tool appears and Parse URL stays hidden. The guide also keeps the temporary order and collapsed sections.

| Reviewed build | After |
| --- | --- |
| <img src="review-preview-tools.png" alt="Parse URL reappears alongside Simple IP Lookup" width="320"> | <img src="after-preview-tools.png" alt="Only Simple IP Lookup appears and the filter is active" width="320"> |

## Timeouts and changes during lookup

Both builds ran on the iPhone 17 simulator with a forced DNS deadline. The reviewed build is `20c26bd`.

### Disable a running tool

Start a lookup with only Simple IP Lookup enabled. Disable it from its card before it finishes. The tool stays disabled for future queries. When the current request times out, an alert explains the failure and History keeps the lookup for `test-latency.example.net`. The `example.net` row is an earlier lookup.

| Reviewed build | After |
| --- | --- |
| <img src="review-disable-pending.png" alt="After disabling Simple IP Lookup, the screen says No Enabled Tools with no indication that the lookup failed" width="320"> | <img src="after-disable-pending.png" alt="A timeout alert appears because the tool card is no longer visible" width="320"> |
| <img src="review-disable-pending-history.png" alt="History is empty after the disabled tool times out" width="320"> | <img src="after-disable-pending-history.png" alt="History retains the failed lookup for test-latency.example.net" width="320"> |

### Keep the tool visible

When Simple IP Lookup stays on screen, the card explains the timeout without an alert. Reopening the lookup in History shows the same reason.

| Reviewed build | After |
| --- | --- |
| <img src="review-resolver-timeout.png" alt="The live card gives a generic retry message" width="320"> | <img src="after-resolver-timeout.png" alt="Simple IP Lookup explains that the request timed out" width="320"> |
| <img src="review-resolver-timeout-history.png" alt="The saved lookup gives a generic retry message" width="320"> | <img src="after-resolver-timeout-history.png" alt="The saved lookup retains the timeout explanation" width="320"> |

## URL validation and Back to Start

Both builds ran on the iPhone 17 simulator. The reviewed build is `0f8202e`.

### Lookup and Schedule Query

With an unavailable credit balance, the reviewed build disabled Lookup for `htps://example.com` and allowed scheduling. Both actions now explain the invalid address and keep it available for correction. In a separate test with a funded mock wallet, DNS spent 20 credits before SSL Certificates rejected the address on the reviewed build. The corrected build blocked both tools and spent zero credits.

| Reviewed build | After |
| --- | --- |
| <img src="review-scheme-lookup.png" alt="A mistyped scheme leaves Lookup disabled beside a 780-credit estimate" width="320"> | <img src="after-scheme-lookup.png" alt="Lookup asks for a valid domain or URL before checking credits" width="320"> |
| <img src="review-scheme-schedule.png" alt="Schedule Query accepts the typo and enables Save" width="320"> | <img src="after-scheme-schedule.png" alt="Schedule Query shows the invalid address alert before opening the editor" width="320"> |

### Previously saved schedule

The first fix stopped Parse URL from running on an invalid address. The schedule still showed a future run date. The final comparison below shows how the app now pauses these schedules.

| Reviewed build | After |
| --- | --- |
| <img src="review-legacy-schedule.png" alt="The invalid URL appears as Completed in Schedules" width="320"> | <img src="after-legacy-schedule.png" alt="The same schedule shows Skipped invalid URL" width="320"> |

### Back to Start with all tools disabled

Disable the last tool in Browse Tools, then tap Back to Start. The full guide now opens at step 1. The case study keeps `example.com` locked and runs with a temporary parser. Closing the guide leaves personal tools disabled.

| Reviewed build | After |
| --- | --- |
| <img src="review-empty-restart.png" alt="Back to Start leaves No Enabled Tools and an editable URL field" width="320"> | <img src="after-empty-restart.png" alt="Back to Start opens the goal question on step 1 of 7" width="320"> |

## Invalid hosts, ports and saved schedules

The iPhone 17 screenshots compare `43b4c27` with the fix.

### Lookup and Schedule Query

With a funded mock wallet, DNS spent 20 credits on each of `https://example.com%20/` and `https://example.com:99999` in the reviewed build. Both now stop before any balance check or provider request. The screenshots show the same inputs with the balance unavailable.

| Reviewed build | After |
| --- | --- |
| <img src="review-encoded-host.png" alt="The query bar estimates 780 credits for a URL with an encoded space in the host" width="320"> | <img src="after-encoded-host.png" alt="Lookup asks for a valid address and keeps the URL available to edit" width="320"> |
| <img src="review-invalid-port.png" alt="The query bar estimates a paid lookup for port 99999" width="320"> | <img src="after-invalid-port.png" alt="Lookup rejects the invalid port before checking the credit balance" width="320"> |
| <img src="review-invalid-port-schedule.png" alt="Save is enabled for an address with port 99999" width="320"> | <img src="after-invalid-port-schedule.png" alt="Schedule Query asks for a valid URL before opening the editor" width="320"> |

### Paused schedules

An older daily schedule for `htps://example.com` stayed enabled after every skipped run. It now pauses before the first attempt, and NetUtils clears its overdue reminder. The saved tools and prior attempt remain available. To use a corrected address, create a new schedule from Host.

| Reviewed build | After |
| --- | --- |
| <img src="review-paused-url.png" alt="The skipped daily query still shows the next run date" width="320"> | <img src="after-paused-url.png" alt="The daily query is paused and marked Invalid URL" width="320"> |
| <img src="review-paused-url-editor.png" alt="The invalid schedule still has Enabled switched on" width="320"> | <img src="after-paused-url-editor.png" alt="The editor explains how to replace the schedule and disables Enabled and Save" width="320"> |

### IPv6 interface names

In `8c3b917`, the encoded space after `en0` in `https://[fe80::1%25en0%20]/` reached paid DNS. The mock wallet lost 20 credits while Free WHOIS reported an invalid address. The same input now stops before either tool runs. A saved schedule with the malformed address pauses, while one with `%25en0` stays enabled.

The iPhone 17 screenshots show Lookup and Schedule Query when the credit balance is unavailable.

| Reviewed build | After |
| --- | --- |
| <img src="review-ipv6-scope-lookup.png" alt="Lookup is disabled with a 780-credit estimate for the malformed IPv6 address" width="320"> | <img src="after-ipv6-scope-lookup.png" alt="Lookup shows the invalid address alert and keeps the input available to edit" width="320"> |
| <img src="review-ipv6-scope-schedule.png" alt="Schedule Query allows saving the malformed IPv6 address" width="320"> | <img src="after-ipv6-scope-schedule.png" alt="Schedule Query flags the invalid address before opening the editor" width="320"> |

### Delayed results in History and Time Machine

On iPhone 17, a test lookup opened with no results. The test saved a timeout for that lookup while the screen stayed open. In `8b4e3d0`, both screens still showed **0 results**. They now show **Lookup failed** without switching tabs or reopening the timeline. The previous day's successful lookup keeps its own count.

| Reviewed build | After |
| --- | --- |
| <img src="review-legacy-history.png" alt="History still shows 0 results after the timeout is saved" width="320"> | <img src="after-legacy-history.png" alt="History updates to Lookup failed for example.com" width="320"> |
| <img src="review-legacy-timeline.png" alt="Time Machine still shows 0 results for the latest lookup" width="320"> | <img src="after-legacy-timeline.png" alt="Time Machine shows Lookup failed for the latest lookup and 1 result for the previous day" width="320"> |

### Back during a demo lookup

Both pairs show the iPhone 17 after a simulated DNS response arrived six seconds late. The lookup still finishes and saves its results.

- **PiP** — Start a rerun on Email, then tap Back. In `92d10e2`, the guide jumped forward to Email. It now stays on A Case Study and highlights Parse URL.
- **Full screen** — Start the first lookup, then tap Back. The welcome page now stays open so the user can choose a goal.

| Reviewed build | After |
| --- | --- |
| <img src="review-back-during-rerun.png" alt="PiP jumped back to Email after the rerun" width="320"> | <img src="after-back-during-rerun.png" alt="PiP stays on A Case Study with Parse URL highlighted" width="320"> |
| <img src="review-back-during-lookup.png" alt="The welcome page collapsed into PiP when the lookup finished" width="320"> | <img src="after-back-during-lookup.png" alt="The welcome page remains full screen with all four goal choices available" width="320"> |

### Continue from a completed case study

Expand PiP while a demo rerun is loading. In `4b1a1d3`, **Query for insights** still pointed to Lookup after the results arrived. The guide now offers **Continue to Email** or the first investigation for the selected goal.

On the iPhone 17 simulator with a six-second delay in the local DNS response, Continue kept the guide full screen. History showed only the original demo and the rerun.

| Reviewed build | After |
| --- | --- |
| <img src="review-continue-case-study.png" alt="The guide prompts another lookup after the demo finishes" width="320"> | <img src="after-continue-case-study.png" alt="The guide shows Demo results ready and a Continue to Email button" width="320"> |

At the largest accessibility text size, the first version of the new button wrapped under the query bar. The button now shortens to **Continue** when space is limited. Its accessibility label still names the destination, **Continue to Infrastructure** in this example.

| Initial layout | Adaptive label |
| --- | --- |
| <img src="initial-continue-large-text.png" alt="The full Infrastructure button wraps and extends behind the query bar" width="320"> | <img src="after-continue-large-text.png" alt="The shorter Continue button fits on one line above the query bar" width="320"> |

### Filter changes during a demo rerun

On the iPhone 17 simulator, hide Parse URL while Simple IP Lookup is running, then let the IP lookup time out. In `0b64174`, the hidden success moved PiP to Email. The guide now stays on **A Case Study** with the failed card visible. Showing Parse URL again restores Next without another lookup.

| Reviewed build | After |
| --- | --- |
| <img src="review-filtered-rerun.png" alt="PiP moved to Email and highlighted a failed IP lookup" width="320"> | <img src="after-filtered-rerun.png" alt="PiP stays on A Case Study with the timeout visible and Next unavailable" width="320"> |

### Invalid IPv4 addresses and missing colons

In `0b64174`, Lookup required a credit balance for `192.168.1.999` and Schedule Query interpreted `https//example.com` as a lookup for a host named `https`. Both actions now show the invalid-address alert and keep the input available to edit. Existing schedules for these targets open paused.

| Reviewed build | After |
| --- | --- |
| <img src="review-ipv4-lookup.png" alt="Lookup is disabled for 192.168.1.999 with an unavailable balance" width="320"> | <img src="after-ipv4-lookup.png" alt="Lookup shows a validation alert and keeps 192.168.1.999 editable" width="320"> |
| <img src="review-missing-colon-schedule.png" alt="Schedule Query offers to save https://https//example.com" width="320"> | <img src="after-missing-colon-schedule.png" alt="Schedule Query flags the missing colon and keeps https//example.com available to edit" width="320"> |

<details>
<summary>Lookup with a missing colon and Schedule Query with an invalid IPv4 address</summary>

| Reviewed build | After |
| --- | --- |
| <img src="review-missing-colon-lookup.png" alt="Lookup is disabled for https//example.com with an unavailable balance" width="320"> | <img src="after-missing-colon-lookup.png" alt="Lookup flags https//example.com before checking credits" width="320"> |
| <img src="review-ipv4-schedule.png" alt="Schedule Query offers to save https://192.168.1.999" width="320"> | <img src="after-ipv4-schedule.png" alt="Schedule Query flags the invalid IPv4 address before opening the editor" width="320"> |

</details>

### Empty responses in the guide and History

On the iPhone 17 simulator, Simple IP Lookup was the only enabled tool and returned zero addresses. In `b63a081`, PiP advanced to Email and the expanded guide said the demo was ready. The guide now stays on **A Case Study** and offers another free lookup. The retry includes all tools and advances when a visible tool returns data. History keeps the original response and shows **No records found**.

| Reviewed build | After |
| --- | --- |
| <img src="review-empty-demo-pip.png" alt="PiP advances to Email above an empty Simple IP Lookup card" width="320"> | <img src="after-empty-demo-pip.png" alt="PiP stays on A Case Study and Simple IP Lookup says No records found" width="320"> |
| <img src="review-empty-demo-guide.png" alt="The expanded guide says Demo results ready and offers Continue to Email" width="320"> | <img src="after-empty-demo-guide.png" alt="The expanded guide points to Lookup so the user can retry" width="320"> |
| <img src="review-empty-demo-history.png" alt="The saved lookup opens with a blank Simple IP Lookup card" width="320"> | <img src="after-empty-demo-history.png" alt="The saved lookup shows No records found under Simple IP Lookup" width="320"> |

### Empty provider collections and PiP focus

Provider responses with zero records now show **No records found** and keep the guide on **A Case Study**, even when the response includes a count or the queried domain. A retry advances once records arrive. The complete response remains available through Copy, Share and History.

When another tool returns data, the guide can continue. Each investigation prefers a populated matching tool, then an empty or failed matching tool. PiP scrolls to that card and highlights it clear of either pin.

The iPhone 17 comparisons use simulated provider responses.

| Before | After |
| --- | --- |
| <img src="review-provider-empty-pip.png" alt="The guide advances to Email with only a zero count and an empty list" width="320"> | <img src="after-provider-empty-pip.png" alt="The case study offers a retry and the tool shows No records found" width="320"> |
| <img src="review-provider-empty-guide.png" alt="The guide says Demo results ready for the empty provider response" width="320"> | <img src="after-provider-empty-guide.png" alt="The guide points to Lookup to retry the empty provider response" width="320"> |
| <img src="review-provider-empty-history.png" alt="History shows a zero count and an expandable empty collection" width="320"> | <img src="after-provider-empty-history.png" alt="History shows No records found" width="320"> |
| <img src="review-empty-tool-highlight.png" alt="The empty Simple IP Lookup card sits behind PiP on the Email page" width="320"> | <img src="after-empty-tool-highlight.png" alt="The Email page scrolls to and highlights No records found" width="320"> |
