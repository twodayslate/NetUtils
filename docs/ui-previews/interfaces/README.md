# Interfaces information parity

Actual simulator captures from the original and updated app on the same iPhone running iOS 26.2. Addresses and counters are live system values, so they can differ between captures.

| Before simplification | Compact interface list |
| --- | --- |
| ![Expanded interface cards](expanded-before.png) | ![Names and addresses only](after.png) |

The tab shows each interface’s name and every IPv4/IPv6 address, with long addresses wrapping as needed. The entire row opens the interface’s details. Display Mode filters all, enabled, or disabled interfaces; Share exports their complete information.

The scroll edge comparison uses the same iPhone simulator on iOS 27.3 and the same scroll gesture. The updated list softens content at the top and bottom, including behind the connection status bar and floating tab bar. The list remains unclipped so its cards continue beneath the native bars; animation layers retain their own clipping. The detail card mask also allows content beneath the bars once its transition finishes.

| Before scroll edge update | Soft top and bottom edges |
| --- | --- |
| ![Interface list before soft scroll edges](scroll-edges-before.png) | ![Interface list with soft scroll edges](scroll-edges-after.png) |

Opening and closing an interface uses a custom shared-element transition. Each address moves between its measured position in the summary card and the detail screen. The card background expands and changes its corner radius with the text. The other details fade in within the expanding card’s bounds, near the end of the expansion so labels do not collide with moving addresses. All addresses remain expanded in both layouts, using the same font and text width.

![Interactive return, cancellation, and completion](interactive-transition.gif)

[Full-resolution interactive transition video](interactive-transition.mp4), recorded from the iOS 27.3 simulator. The previous [address transition](address-transition.gif) and [video](address-transition.mp4), and the earlier [native card zoom](zoom-transition.gif) and [video](zoom-transition.mp4), are retained for comparison.

The [scrolled card before opening](shared-card-before.png) and [after returning](shared-card-after.png) show the preserved position. The list stays mounted to preserve its scroll position. Address and card bounds share a preference dictionary; the card adds its own bounds with `transformAnchorPreference` so it retains the address bounds from its children. The transition snapshots those positions and draws an accessibility-hidden text overlay above the expanding card. Scrolling updates a geometry cache without invalidating the entire interface page on every frame. Reduce Motion uses a brief fade.

Back and the VoiceOver escape action return to the card. A swipe from the leading edge tracks the finger: the surface, addresses, and detail visibility share one progress value. Releasing a short swipe restores the detail screen; a committed swipe returns to the original card. The commit decision uses distance and predicted end translation. The gesture follows the layout direction. Opening and button-driven closing use a 0.4-second spring without bounce; an interactive release settles in 0.28 seconds. Reduce Motion keeps the brief fade.

The detail list includes all addresses, type, up/down status, link speed, statistics period, sent/received bytes and packets, packet errors, and all nine flags. Every address is visible without an expansion control. Flag Details opens definitions and current states for BRC, LPB, P2P, RUN, NRP, ALP, ALM, TRS, and SPX.

![Current interface detail screen](shared-details-after.png)

The [previous detail layout](details-after.png) is retained for comparison.

| Flag explanations | Continued |
| --- | --- |
| ![Interface flag explanations](flags-after.png) | ![Remaining flag explanations](flags-bottom-after.png) |

Address Details groups each IP address with its own netmask and broadcast address. Multicast support comes from the interface’s link flags, including when it has no assigned IP address; missing capability data displays “Unavailable.” Interface details retain Wi-Fi information when authorized and proxy settings. Refresh updates the current interface by name, so address changes do not invalidate its destination.

![Address-specific netmasks](address-details-after.png)

Statistics use the system’s 64-bit interface counters once per interface. Unreported values display “Unavailable”; zero remains a valid reported counter. The system can reset counters when an interface restarts.

Validation: 16 targeted data and Wi-Fi tests passed on iOS 27.3. The three current UI tests cover the compact list, filtering, refreshing, statistics and flags, all loopback addresses, keeping each IPv6 address with its distinct netmask, opening and closing, returning to a scrolled card at the same position, and cancellation and completion of the leading-edge swipe. The earlier still screenshots were captured on iOS 26.2; the shared-address animation and current detail captures are from iOS 27.3.

The [original address list](before.png) is retained for comparison with the starting app.
