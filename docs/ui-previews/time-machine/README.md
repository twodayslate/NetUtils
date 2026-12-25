# Time Machine: full-screen snapshots and historical comparison

Native iPhone 18 Pro simulator captures from iOS 27.3. Both versions use the same four saved `https://example.com/` lookups, with sample DNS values for November 6, November 18, December 9, and December 20, 2026. December 20 is the latest lookup.

## Reading a saved lookup

Before, results could only scroll inside the small Time Machine card. After, the expansion button opens the selected lookup in a full-screen result view, where the saved date and all services share one scroll area. Back returns to the same timeline selection.

| Before: card-sized results | After: full-screen saved lookup |
| --- | --- |
| ![November 18 lookup in the original Time Machine card](before-card.png) | ![The same November 18 lookup expanded to full screen](after-fullscreen.png) |

The blue expansion button sits beside the date controls:

<img src="after-card.png" alt="Time Machine card with the new expansion button" width="320">

## Comparing two past events

Before, comparison always used the latest lookup as its later side. After, both dates are selectable. Comparing from a selected snapshot starts with that lookup and its previous lookup; selecting the oldest uses its next newer neighbor. Changing the later date retains the earlier selection when it is still valid.

| Before: November 18 versus latest (December 20) | After: November 6 versus November 18 |
| --- | --- |
| ![Comparison with the latest lookup fixed on December 20](before-comparison.png) | ![Comparison between two historical lookups, with both date selectors](after-comparison.png) |

The captures use Side by Side mode so the selected dates and corresponding DNS values are visible together.
