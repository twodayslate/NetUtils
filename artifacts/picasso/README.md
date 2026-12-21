# NetUtils Picasso project

Open [NetUtils.pco](../../NetUtils.pco) in Picasso 4.1.2 or later. The document is linked to NetUtils (`com.twodayslate.ec3730`, App Store ID 1434360325).

- **After - Blue:** five editable designs for each platform, 6.5-inch iPhone and 13-inch iPad, covering lookup history, Ping, Connectivity, View Source, and dark appearance. Text, backgrounds, and device frames are separate layers; original simulator captures are embedded.
- **Before - Live App Store:** all seven published iPhone and seven iPad screenshots, preserved as flattened image layers. These are reference images, not editable recreations.

Open `index.html` for the feature comparison and complete galleries. `after/` contains the five iPhone Picasso JPEG exports at 1284 × 2778; `after/ipad/` contains the five native iPad exports at 2064 × 2752. `before/` contains full-resolution images from Apple's image CDN, with their URLs recorded in `before/sources.json`. `app-store-listing.json` records the US public listing retrieved on December 20, 2026, which reported version 26.0.0.

| Feature | Published App Store | Picasso draft |
| --- | --- | --- |
| Ping | ![Published Ping](before/iphone/06.jpg) | ![Refreshed Ping](after/02-ping.jpg) |
| View Source | ![Published View Source](before/iphone/05.jpg) | ![Refreshed View Source](after/04-source.jpg) |
| Dark appearance | ![Published dark appearance](before/iphone/07.jpg) | ![Refreshed dark View Source](after/05-dark-mode.jpg) |

Run `python3 artifacts/picasso/package.py` from the repository root to generate `NetUtils-Picasso.zip` and `NetUtils-Screenshot-Review.zip` beside this README. The review ZIP includes the originals, exported drafts, raw iPhone and iPad captures, and the comparison page. Generated archives, Picasso Quick Look previews, and timestamped export history stay out of source control.

The Ping design was refreshed on December 21, 2026 after rebasing onto `origin/master` at `075e184`. The app was rebuilt successfully and a real loopback session completed with five responses and no packet loss. `captures/ping-light-phone.png` and `captures/ping-dark-phone.png` preserve the new full-resolution iOS 27.3 captures with the fixed safe-area background and a 9:41 status bar. The light capture is embedded in Picasso and the JPEG export was regenerated in Picasso.

The View Source and dark appearance designs were refreshed on December 21, 2026 after rebasing onto `origin/master` at `cf16ad3`. The app rebuilt successfully with the safe-area and floating-bar fixes now on master. `captures/source-light-phone.png` and `captures/source-dark-phone.png` show the real HTML fixture and source panel at 9:41. Both captures are embedded in Picasso, and their JPEG exports were regenerated in Picasso.

Lookup history and Connectivity reuse the existing iOS 27.3 captures in `../glass-bars/` from the Liquid Glass work now merged into master. Saved lookups use example.com. A future iPhone capture pass can add populated DNS/WHOIS results and consistent status bars across its remaining designs.

On December 21, 2026, the five designs were uploaded to the English (US) product page for version 27.3.0, which remains Prepare for Submission. The active After variant contains one iPhone group (6.5-inch, 1284 × 2778) and one iPad group (13-inch, 2064 × 2752). Helm verified five current images; the redundant 6.9-inch, 6.3-inch, 5.5-inch, and 4.7-inch uploads were removed so the other iPhone sizes can use scaled images.

The older seven-image iPad draft set was replaced with the five new 13-inch designs. Picasso confirmed the upload, and Helm verified all five images in order for version 27.3.0 English (US). The 12.9-inch size inherits the 13-inch set. Historical approved assets remain in Helm's Asset Library. Future screenshot refreshes need one iPhone set and one iPad set. Fastlane's raw screenshot capture workflow is unchanged.

The iPad set was created in Picasso on December 21, 2026 from a successful build of master `3a0fb07`, version 27.3.0 (27), running on a dedicated iPad Pro 13-inch (M5) simulator with iOS 27.3. All five raw captures in `captures/ipad/` are 2064 × 2752 with a 9:41 status bar. Lookup history shows three saved example.com lookups with populated IP, URL, and filtering results. Ping shows five real loopback responses with 0% packet loss. Connectivity shows the loopback interface. View Source shows the sample HTML page and source panel in light and dark appearance. Picasso automatically selected its compatible iPad Pro 13-inch (M4) frame. The iPhone group and Before variant are preserved exactly.

| iPad feature | Published App Store | Picasso refresh |
| --- | --- | --- |
| Lookup history | ![Published iPad Host](before/ipad/01.jpg) | ![New iPad lookup history](after/ipad/01-lookup-history.jpg) |
| Connectivity | ![Published iPad Connectivity](before/ipad/04.jpg) | ![New iPad Connectivity](after/ipad/03-connectivity.jpg) |
| Ping | ![Published iPad Ping](before/ipad/06.jpg) | ![New iPad Ping](after/ipad/02-ping.jpg) |
| View Source | ![Published iPad View Source](before/ipad/05.jpg) | ![New iPad View Source](after/ipad/04-source.jpg) |
| Dark appearance | ![Published iPad dark appearance](before/ipad/07.jpg) | ![New iPad dark appearance](after/ipad/05-dark-mode.jpg) |

For future updates, clear the selected device size’s draft screenshots in Helm before uploading replacements from Picasso. Picasso appends to existing images and App Store Connect limits each set to ten screenshots. Keep uploads filtered to the platform being refreshed.
