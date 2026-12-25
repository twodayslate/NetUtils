# Host scrolling investigation

The original SwiftUI full expanded-page traversal reproduced a persistent UI hang with runaway memory growth. The host page now uses a UIKit table with reusable cells for individual result rows, expanded group headers, and tool headers. Plain text uses lightweight UIKit label content views; `UIHostingConfiguration` retains SwiftUI presentation for tool headers, groups, interactive values, and custom content.

Before the migration, the host page had three levels of lazy layout:

- `HostView`: the tool cards.
- `HostViewSectionContent`: each card's result rows.
- `CopyCellMultipleTypesView`: expanded nested records, including the discovery domains list.

The UIKit table flattens those groups into rows instead of hosting an entire lazy card in one cell. Row identities use the section and record path, avoiding JSON serialization of complete groups during layout. Measured heights are retained for return scrolling and invalidated when the width or result data changes. Tool expansion preferences, group collapse state, card actions, ordering, visibility, purchase prompts, and live model updates remain connected to the host models.

A changing height estimate alone does not establish a visible jump: SwiftUI can adjust offsets to preserve the visible content. Apple's [lazy stack session](https://developer.apple.com/videos/play/wwdc2026/321/) explains that distinction.

## Deterministic reproduction

Use a disposable simulator: the existing `UI-Testing` argument clears that simulator app's preferences and scheduled queries.

Launch a Debug build with both arguments:

```text
UI-Testing
Host-Scroll-Repro
```

This loads Parse URL, a 500-record Domains & Subdomains Discovery result, and Domain Info. Every fifth domain is long enough to wrap across several lines. The discovery payload goes through the production parser and the regular host views. The fixture skips purchase-service startup and submits no lookup.

Collapse Parse URL, then flick down through the expanded Domains List and back up. The automated equivalent, with screenshots every four flicks, is:

```sh
xcodebuild test \
  -workspace ec3730.xcworkspace \
  -scheme ec3730 \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' \
  -only-testing:ec3730UITests/HostScrollReproductionUITests/testDiscoveryFastScrolling \
  -parallel-testing-enabled NO
```

This is a visual diagnostic, not an assertion that scrolling is fixed. It performs 16 fast downward flicks followed by eight upward flicks.

For the failure reported when returning from the bottom, add `Host-Scroll-All-Cards`. This loads all 27 tool cards from bundled demo data, including all expanded nested groups, and replaces discovery with the 500-record synthetic payload. The first and last items have the accessibility identifiers `host-scroll-start` and `host-scroll-end` so the test verifies the actual ends rather than assuming a number of flicks is sufficient.

`testAllExpandedCardsToBottomAndBack` dismisses the host guide, scrolls until the end is hittable and then returns to the start. It now runs as a regression test without the previous opt-in environment variable. The fixture and endpoint checks are unchanged; the scroll target is the `host-results-list` UIKit table.

While the fixture is active, passive scroll delegate callbacks record uptime, scroll phase, vertical offset, content height, and viewport height using the same JSON schema as the baseline. They do not publish state or drive layout. The app saves `Documents/host-scroll-trace.json` when scrolling becomes idle. Locate the data container with:

```sh
xcrun simctl get_app_container <SIMULATOR_UDID> com.twodayslate.ec3730 data
```

## Observations, December 24, 2026

### SwiftUI baseline: full expanded-page traversal

On the iPhone 17 / iOS 27.3 simulator, the all-cards run reached the end after 42 fast downward flicks. After 18 upward flicks, at approximately 181 seconds into the test, the main event loop stopped responding while discovery records around 217–234 remained on screen. XCTest subsequently reported `App event loop idle notification not received` after waiting 60 seconds.

The focused recording shows the end marker at approximately 14 seconds, large empty regions during the reversal around 20–30 seconds, and the discovery rows freezing around 50 seconds. Geometry samples also record abrupt offset corrections of approximately 14,000 and 15,761 points during the upward traversal.

The app process continued using roughly one CPU core. Its resident memory rose from approximately 480 MiB before the hang to a measured peak of 4,406 MiB. Two five-/two-second stack samples taken during the persistent hang reported physical footprints of 2.5 GiB and 3.6 GiB respectively. Both show the main thread in SwiftUI rendering, AttributeGraph updates, lazy subview placement, and lazy stack measurement. They also show `CopyCellType.id` repeatedly calling its JSON-based shareable serialization during layout. This identifies expensive work in the failing path; it does not establish that row identity serialization alone causes the runaway.

The process was stopped manually after collecting evidence, so the baseline is a reproduced hang/memory runaway, not a captured spontaneous crash or proven device jetsam. A device memory termination is a plausible explanation for the user's crash report and still needs the device termination log to confirm.

Evidence saved locally in `/tmp/netutils-host-scroll-evidence/`:

- `bottom-and-up-freeze.mp4`: focused recording of reaching the bottom, reversing, and freezing.
- `all-expanded-trace.json`: geometry callbacks saved before the main-thread hang.
- `all-expanded-memory.jsonl`: timestamped process RSS samples.
- `all-expanded-hang.sample.txt` and `all-expanded-hang-second.sample.txt`: main-thread stack samples.
- `all-expanded-test.log`: test progress including the bottom attachment and idle timeout.

### UIKit: same full expanded-page traversal

The same iPhone 17 / iOS 27.3 simulator, Debug configuration, 27 expanded cards, and 500 discovery records completed `testAllExpandedCardsToBottomAndBack` with zero failures in 507.464 seconds. It took 41 fast downward flicks to reach the end and 40 upward flicks to return to the start. Both endpoint assertions passed. The app remained responsive throughout the return traversal.

| Measurement | SwiftUI baseline | UIKit table |
| --- | --- | --- |
| Complete bottom-and-back traversal | Froze after 18 upward flicks | Passed |
| Peak sampled resident memory | 4,405.8 MiB | 622.6 MiB |
| Last sampled resident memory | 4,200.4 MiB, manually stopped | 368.9 MiB, test completed |

Memory samples are process RSS from the simulator, including startup and XCTest accessibility inspection. The UIKit peak occurred near startup; memory subsequently fell rather than continuing the baseline's runaway growth. These measurements establish that the reproduced freeze and memory runaway are resolved for this fixture. They do not measure physical-device memory or validate the user's exact live payload.

The UIKit evidence in the same local directory includes:

- `uikit-bottom-and-back.mp4`: the complete traversal at its original speed, ending after return to the top.
- `uikit-expanded-trace.json`: 24,823 geometry samples, ending idle at offset zero.
- `uikit-expanded-memory.jsonl`: timestamped RSS and CPU samples.
- `uikit-expanded-test.log`: both endpoint assertions and the passing test result.

The test result bundle is `/tmp/netutils-host-uikit-expanded.xcresult`.

Additional checks passed for duplicate-record identities, nested collapse behavior, card/group expansion, Copy and Focus, and live URL parsing updates while switching examples. The existing card interaction test also passed in 90.245 seconds, covering context-menu ordering, drag reordering, collapsed-state persistence after relaunch, hide/show, disable confirmation, and re-enabling in Settings (`/tmp/netutils-host-uikit-reordering-v3.xcresult`). Its setup now uses an uncached host without submitting a lookup so it exercises the purchase row; it also scrolls to the disabled tool in Settings.

A separate Share check reached system share-sheet initialization, then blocked in a synchronous XPC wait from `SFShareSheetSlotManager.ensureConnectionEstablished`; it was stopped after collecting `uikit-share-check.sample.txt`. Share presentation is therefore not validated by that simulator run.

### Earlier limited traversal

On an iPhone 17 simulator running iOS 27.3, the initial run completed all 24 flicks and produced 3,549 geometry samples. After initial layout, an estimated height correction of 1,867 points occurred during deceleration with unchanged result data. Reviewing the recording did not establish a clear visible content jump. This fixture therefore reproduces changing estimates, but does not yet reliably reproduce the reported visual symptom.

An iOS 26.2 retry progressed through the 16 downward flicks. It recorded corrections of 2,883, 3,118, and 3,407 points during deceleration. Recurring system Apple Account prompts interrupted the upward pass, so that run was stopped and is not a passing validation or a reliable visual comparison. Skipping purchase-service startup did not eliminate every system prompt.

Live hosted results could not be used on the simulator because app verification was unavailable. The synthetic fixture does not cover results arriving while the user is scrolling, the user's exact payload, or rapid repeated flicks without XCTest's idle waits.

## UIKit implementation

`HostResultsList` uses a diffable `UITableView` with one section per tool. Plain text values use native content configurations and UIKit Copy/Share menus. [UIHostingConfiguration](https://developer.apple.com/documentation/swiftui/uihostingconfiguration) retains existing tool-header actions, expandable groups, interactive values, and custom content inside reusable cells. Nested groups become independent expandable header rows; their descendants are inserted or removed from the snapshot. UIKit also uses [estimated heights](https://developer.apple.com/documentation/uikit/uitableview/estimatedrowheight), so validation checks reaching both endpoints and completing the return traversal, alongside process memory.

The table extends behind the navigation, query, and tab bars and is registered as the controller's content scroll view. Its top and bottom edge effects explicitly use `.soft`. The query bar is hosted in a native content view with a [UIScrollEdgeElementContainerInteraction](https://developer.apple.com/documentation/uikit/uiscrolledgeelementcontainerinteraction) connected to the table, allowing its controls to contribute to UIKit's bottom edge effect. Its measured height is added to the controller's safe-area insets; UIKit supplies the remaining navigation/tab insets. No bar heights are hardcoded. Only container safe areas are ignored, preserving keyboard avoidance.

`testResultsScrollBehindBottomBars` checks that the table extends beneath the bars and captures the edge treatment. The full expanded traversal also requires the end marker to clear the entire query bar and the returned start marker to clear the navigation bar. In reproduction mode, `Documents/host-scroll-layout.json` records the table's screen coordinates and adjusted insets alongside the existing trace. Editing and dragging with keyboard focus pass; visible software-keyboard clearance remains unverified because the headless simulator keeps that keyboard offscreen even with the hardware-keyboard preference disabled.

## Follow-up memory investigation

The earlier 622.6 MiB measurement is **process resident memory (RSS)**, not physical footprint. RSS includes shared read-only framework pages. A direct launch of the original UIKit implementation showed 38.1 MiB physical footprint in `vmmap`, while a nearby `ps` sample reported 385.3 MiB RSS. Its memgraph later reported a 46.7 MiB peak and zero detected leaks, with about 23 MiB allocated on the heap. These are idle simulator measurements without XCTest, not the peak of the original full traversal. Apple's [memory-use guidance](https://developer.apple.com/documentation/xcode/reducing-your-app-s-memory-use) describes the footprint metric relevant to memory pressure.

To compare changes, `testExpandedResultsRefreshWhileEditing` launches the same 27 expanded cards and 500 discovery records, dismisses the guide, edits the next host without submitting a lookup, dismisses the keyboard by dragging, then flicks down and back up. An external sampler uses `proc_pid_rusage` with the installed SDK's `rusage_info_v4` layout to collect resident bytes, current physical footprint, and the kernel's lifetime peak footprint every 200 ms. It does not inject code into the app.

| Same editing/scrolling check | Original UIKit | Selective refresh only | Native text + selective refresh |
| --- | ---: | ---: | ---: |
| Peak physical footprint | 231.5 MiB | 234.2 MiB | 190.1 MiB |
| Peak sampled RSS | 624.4 MiB | 631.0 MiB | 640.0 MiB |
| Rows marked for reconfiguration | 8,310 | 23 | 23 |
| Applied table snapshots | 11 | 2 | 2 |

These are individual Debug simulator runs. The refresh change eliminated redundant work but did not materially lower peak footprint on its own. Native text rows lowered the measured peak footprint by approximately 18%. RSS did not improve in this check; shared framework residency makes it a poor substitute for physical footprint. The final native implementation uses a small `UIContentView` containing dynamic-type labels in a horizontal stack. Short titles are measured without wrapping, with a width cap for longer titles, leaving remaining width for values. This avoids overly narrow reused labels and preserves compact multiline rows. Intermediate native layouts used less memory in this check but made the page substantially taller, so their measurements are not the final result.

The implementation now caches flattened rows until a section's content or nested expansion changes, observes result content rather than every model notification, decodes saved tool preferences once per refresh, reconfigures only affected headers/results, and skips unchanged snapshots. Plain text rows use native dynamic-type labels with multiline wrapping and existing padding/color styles. Interactive and custom SwiftUI rows remain hosted. Diagnostic counters are enabled only by the reproduction launch arguments; ordinary builds do not record these traces.

Evidence is saved in `/tmp/netutils-host-memory-optimization/`: `baseline-edit-v2.xcresult`, `optimized-edit.xcresult`, `native-final-edit.xcresult`, `native-title-sizing.xcresult`, the corresponding memory JSONL files, controller metric JSON files, and the idle memgraph/VM map. The memory sampler script is `monitor_memory.py` in that directory.

### Final native rows: full expanded-page traversal

With the final compact native text layout, `testAllExpandedCardsToBottomAndBack` passed in **443.540 seconds**, with 40 downward flicks and 40 upward flicks. The same 27 cards and 500 discovery records remained expanded. The bottom and start markers both became hittable; the final recorded offset was 44.3 points, with the start visible. Page height was 33,223 points, compared with 33,201 for the original UIKit implementation, rather than the taller layouts seen during native-cell trials.

| Full bottom-and-back run | Original UIKit hosting text | Final native text |
| --- | ---: | ---: |
| Result | Passed | Passed |
| Test duration | 507.464 s | 443.540 s |
| Peak sampled RSS | 622.6 MiB | 558.7 MiB |
| Kernel peak physical footprint | Not collected | 343.8 MiB |

Peak RSS fell approximately 10%. The elapsed test time includes XCTest accessibility inspection and idle waits; it is not a frame-rate benchmark. The earlier UIKit full traversal did not collect physical footprint, so a before/after footprint claim for the full traversal cannot be made from these runs. The final run's sampled footprint peaked at 334.8 MiB; the kernel recorded a brief higher peak of 343.8 MiB. Physical footprint increased during the traversal, so this establishes completion without the original freeze/runaway, not constant memory usage or stability over repeated cycles.

The controller recorded one applied snapshot, zero row reconfigurations, and eight refresh calls during the full traversal. Both result data and row identities stayed unchanged. Native Copy and compact short-title sizing passed in `native-title-sizing.xcresult`. The final editing check passed in 28.424 seconds; its 15 refresh calls applied only two snapshots and reconfigured 23 rows. Final card/nested-group expansion passed in 27.151 seconds, and live URL parsing/example switching passed in 57.259 seconds (`native-final-interactions.xcresult`).

Final full-run evidence in `/tmp/netutils-host-memory-optimization/`:

- `native-final-full.xcresult` and `native-final-full.log`.
- `native-final-full-memory.jsonl`: RSS, sampled physical footprint, and kernel lifetime peak.
- `native-final-full-host-scroll-trace.json` and `native-final-full-host-results-metrics.json`.
- `native-final-bottom-and-back.mp4`: complete recording at original speed.

These remain Debug simulator measurements. A Release build on a physical device with the user's live payload, including full-size website screenshots, remains unmeasured. The fixture uses bundled demonstration data and a synthetic discovery list and does not submit network queries.


### Isolated PR branch validation

A fresh build based on `master` at `1b9619a` passed all nine selected tests: two row identity/collapse unit tests and seven UI tests covering full expanded-page traversal, card/nested expansion, editing results, native Copy/compact title sizing, header Copy/Focus, ordering/visibility persistence, and the persistent filter menu. The full traversal passed in 413.583 seconds; these are functional validation results, with no new memory comparison collected during this run.

Result bundle: `/tmp/netutils-host-scrolling-pr-validation-v2.xcresult`; build/test log: `/tmp/netutils-host-scrolling-pr-validation-v2.log`. The host formatter was prepared with the macOS SDK using the same step as `Scripts/CI/prepare-xcode.sh` before the iOS build.

### Bar underlap and soft-edge validation

After extending the UIKit table behind the bars, the final simulator run passed all three selected UI tests with zero failures: bar overlap (13.177 seconds), ordering/visibility and query credit-sheet interaction (99.121 seconds), and the full expanded traversal (493.294 seconds). The traversal completed 40 fast flicks downward and 40 upward, with the end marker entirely above the query bar and the returned start marker below the navigation bar. Screenshots show content behind both bottom bars and the native soft edge treatment.

The table covered screen coordinates 0–874 points, with adjusted insets of 116 points at the top and 201 at the bottom, leaving a 557-point unobstructed viewport. Page height remained 33,223 points; the final idle offset was −116, the inset-adjusted top. The controller applied one snapshot, reconfigured zero rows, and recorded seven refresh calls. Peak sampled RSS was 564.9 MiB, sampled physical footprint 313.9 MiB, and kernel lifetime peak physical footprint 329.3 MiB. This is another single Debug simulator traversal, not a controlled performance comparison or repeated-cycle/device validation.

Evidence: `/tmp/netutils-host-scroll-underlap-final.xcresult`, `/tmp/netutils-host-scroll-underlap-final.log`, `/tmp/netutils-host-scroll-underlap-full-memory.jsonl`, and `/tmp/netutils-host-scroll-underlap-full-evidence/`. Exported screenshots are in `/tmp/netutils-host-scroll-underlap-final-attachments/`.

### Duo scroll indicator and card spacing

A plain SwiftUI `List` in the same `TabView(.sidebarAdaptable)` and navigation container places its vertical indicator to the right of the open Duo's tab sidebar. The UIKit Host table originally stopped at the sidebar's leading edge because its representable ignored only vertical container safe areas. Extending the representable across all container edges matches the native placement. UIKit continues to inset cell content to its safe area, and the query bar keeps its SwiftUI safe-area layout.

The grouped table's default section height estimates also produced 35-point gaps despite the fixed 16-point header delegate. Disabling section header/footer estimates restores the original 16-point card spacing.

`testResultsScrollBehindBottomBars` passed on the open Duo, iPhone 17, and iPad Pro 11-inch (M5) / iOS 27.3 simulators. It distinguishes floating top tabs from a sidebar using the relative positions of tab controls, and selects the first matching native button to handle iPad's nested accessibility buttons. On Duo it checks the indicator's position beyond the sidebar, its alignment with the table's outer edge, and the query field's clearance. On iPad it checks table underlap beneath the top tabs and the query field's clearance below them. Screenshots confirm that card text remains inside the safe area and the soft bottom edge treatment remains visible. Result bundles: `/tmp/netutils-pr221-ipad-test-fixed.xcresult` and `/tmp/netutils-pr221-duo-iphone-test-fixed.xcresult`. The plain SwiftUI comparison is `/tmp/netutils-pr220-plain-swiftui-list.xcresult`.
