# NetUtils Picasso project

Open [NetUtils.pco](../../NetUtils.pco) in Picasso 4.1.2 or later. The document is linked to NetUtils (`com.twodayslate.ec3730`, App Store ID 1434360325).

- **After - Blue:** five editable 6.5-inch iPhone designs for lookup history, Ping, Connectivity, View Source, and dark appearance. Text, backgrounds, and device frames are separate layers; original simulator captures are embedded.
- **Before - Live App Store:** all seven published iPhone and seven iPad screenshots, preserved as flattened image layers. These are reference images, not editable recreations.

Open `index.html` for the feature comparison and complete galleries. `after/` contains the five actual Picasso JPEG exports, each 1284 × 2778. `before/` contains full-resolution images from Apple's image CDN, with their URLs recorded in `before/sources.json`. `app-store-listing.json` records the US public listing retrieved on December 20, 2026, which reported version 26.0.0.

| Feature | Published App Store | Picasso draft |
| --- | --- | --- |
| Ping | ![Published Ping](before/iphone/06.jpg) | ![Refreshed Ping](after/02-ping.jpg) |
| View Source | ![Published View Source](before/iphone/05.jpg) | ![Refreshed View Source](after/04-source.jpg) |
| Dark appearance | ![Published dark appearance](before/iphone/07.jpg) | ![Refreshed dark View Source](after/05-dark-mode.jpg) |

Run `python3 artifacts/picasso/package.py` from the repository root to generate `NetUtils-Picasso.zip` and `NetUtils-Screenshot-Review.zip` beside this README. The review ZIP includes the originals, exported drafts, raw Ping and View Source captures, and the comparison page. Generated archives, Picasso Quick Look previews, and timestamped export history stay out of source control.

The Ping design was refreshed on December 21, 2026 after rebasing onto `origin/master` at `075e184`. The app was rebuilt successfully and a real loopback session completed with five responses and no packet loss. `captures/ping-light-phone.png` and `captures/ping-dark-phone.png` preserve the new full-resolution iOS 27.3 captures with the fixed safe-area background and a 9:41 status bar. The light capture is embedded in Picasso and the JPEG export was regenerated in Picasso.

The View Source and dark appearance designs were refreshed on December 21, 2026 after rebasing onto `origin/master` at `cf16ad3`. The app rebuilt successfully with the safe-area and floating-bar fixes now on master. `captures/source-light-phone.png` and `captures/source-dark-phone.png` show the real HTML fixture and source panel at 9:41. Both captures are embedded in Picasso, and their JPEG exports were regenerated in Picasso.

Lookup history and Connectivity reuse the existing iOS 27.3 captures in `../glass-bars/` from the Liquid Glass work now merged into master. Saved lookups use example.com. This is an initial iPhone design draft. A release capture pass should add populated DNS/WHOIS results, consistent status bars across the remaining designs, and new iPad designs.

On December 21, 2026, the five designs were uploaded to the English (US) product page for version 27.3.0, which remains Prepare for Submission. The active After variant contains only the 6.5-inch iPhone group (1284 × 2778). Helm verified five current images; the redundant 6.9-inch, 6.3-inch, 5.5-inch, and 4.7-inch uploads were removed so the other iPhone sizes can use scaled images.

The app still supports iPad, so its required 13-inch set remains the existing seven images. The redundant 12.9-inch override was removed, and Helm confirms it uses the 13-inch set. Historical approved assets remain in Helm's Asset Library. Future screenshot refreshes need one iPhone set and one iPad set. Fastlane's raw screenshot capture workflow is unchanged.
