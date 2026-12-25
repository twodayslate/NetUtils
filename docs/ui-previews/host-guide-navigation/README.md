# Host guide navigation: before and after

Native iPhone 17 and 11-inch iPad Pro (M5) simulator captures on iOS 27.3 for PR #227. The first six still-image pairs use the PR base, `abf4cba`, before and `247e7dd` after. Those pairs use the same device, light appearance, standard text size, a 9:41 clock, and the example.com guide with only local URL parsing enabled. No lookup is performed during capture.

## Welcome page — iPhone

The redundant top Skip Guide control is removed. Continue and Just show me around remain in the bottom glass container.

| Before | After |
| --- | --- |
| <img src="before-iphone-welcome.png" alt="Before: iPhone welcome page with a top Skip Guide button" width="320"> | <img src="after-iphone-welcome.png" alt="After: iPhone welcome page without the redundant top Skip Guide button" width="320"> |

## Welcome page — iPad

The wider layout also shows the removal of the complete “Saved on this device. Change your answer with Back.” line below the goal cards.

| Before | After |
| --- | --- |
| <img src="before-ipad-welcome.png" alt="Before: iPad welcome page with Skip Guide and the answer-storage footnote" width="320"> | <img src="after-ipad-welcome.png" alt="After: iPad welcome page without Skip Guide or the answer-storage footnote" width="320"> |

## Navigation at the start of a page — iPhone

Back sits immediately to the left of the step text, with Skip Guide kept as a text button on the right. The progress bars span the full header width underneath.

| Before | After |
| --- | --- |
| <img src="before-iphone-demo-top.png" alt="Before: demo page with inline progress and text Skip Guide" width="320"> | <img src="after-iphone-demo-top.png" alt="After: demo page with Back beside the step text, text Skip Guide, and full-width progress below" width="320"> |

## Navigation after scrolling — iPhone

Before, Back was at the bottom of the page and progress scrolled away. After, Back, progress, and Skip Guide stay pinned above the scrolling content; the bottom Back button is removed.

| Before | After |
| --- | --- |
| <img src="before-iphone-demo-scrolled.png" alt="Before: scrolled demo page with Back at the bottom and no visible progress" width="320"> | <img src="after-iphone-demo-scrolled.png" alt="After: scrolled demo page with Back and progress still pinned at the top" width="320"> |

## Skip confirmation — iPhone

The confirmation is attached directly to the Skip Guide text button, with its arrow pointing to that button.

| Before | After |
| --- | --- |
| <img src="before-iphone-skip-confirmation.png" alt="Before: iPhone skip confirmation pointing into the Host page" width="320"> | <img src="after-iphone-skip-confirmation.png" alt="After: iPhone skip confirmation pointing at the Skip Guide text button" width="320"> |

## Skip confirmation — iPad

The popover points to the Skip Guide text button instead of using the whole Host page as its source.

| Before | After |
| --- | --- |
| <img src="before-ipad-skip-confirmation.png" alt="Before: iPad skip confirmation pointing into the Host page" width="320"> | <img src="after-ipad-skip-confirmation.png" alt="After: iPad skip confirmation pointing at the Skip Guide text button" width="320"> |

## Step transition — iPhone

Animated native captures of the header on iPhone 17, cropped to show the step label, Back, Skip Guide, and progress. Before uses `b7a4533`; after uses `9dfa8a7`. Both go from step 1 to step 2 and back to step 1 at normal speed.

The step label now slides right as Back appears and left as it disappears. Back and Skip Guide fade in and out. The header stays in place while each page resets its scrolling; Reduce Motion disables the header movement.

| Before | After |
| --- | --- |
| <img src="before-step-motion.gif" alt="Before: the step label crossfades into its new position and snaps back" width="480"> | <img src="after-step-motion.gif" alt="After: the step label slides right for Back, then slides left on returning to step 1" width="480"> |

## Landscape at the largest accessibility text size — iPhone

Native full-screen captures of the example.com demo on iPhone 17, in landscape with Accessibility XXXL text, light appearance, and the default tool selection. Before uses `b6df571`; after uses `f15e22c`. No lookup is performed during these captures.

Before, the pinned header consumes the reading area, the progress bars overlap the step text, and the guide content sits behind the query bar. After, the header can scroll away and the credit offer sits beside Lookup in one action row, leaving space to read the guide line by line. The after capture is scrolled to the demo domain to show a complete line clear of both bars; the scroll offsets differ. Portrait and iPad keep the pinned header.

| Before | After |
| --- | --- |
| <img src="before-iphone-landscape-accessibility.png" alt="Before: the pinned header overlaps its progress bars and leaves guide content covered by the query bar" width="480"> | <img src="after-iphone-landscape-accessibility.png" alt="After: the header scrolls away and the example.com guide text is fully visible above the shorter query bar" width="480"> |

The accompanying documentation and UI-test changes support these behaviors and have no separate visual state.
