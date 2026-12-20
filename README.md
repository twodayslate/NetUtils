# NetUtils

The all-in-one Network Utility application!

NetUtils is a Network Utility application that can do a whole lot, including:
- Network connectivity status
- Network interface information
   - WiFi information
   - VPN information
- Host information
- WHOIS information from WhoisXML API
- DNS information from WhoisXML API
- Google Web Risk Information
- Ping utility
- View page source

## Query history and changes

Open **Host → History**, select a saved lookup, and tap **Changes** to compare it with the previous lookup for the exact same URL. Choose **Earlier lookup** to compare against another saved date. Changed fields show their earlier and later values, grouped by service; unchanged services can also be shown.

Choose **Inline** for stacked earlier/later values or **Side by Side** for aligned columns. The layout control stays visible while scrolling, and the app remembers your choice. Both layouts show the same complete values, with −/+ markers and tinted backgrounds.

Comparisons use saved results, so they need no new requests. A service recorded in only one lookup may have been skipped or failed in the other lookup. Arrays are shown as complete before-and-after values, including changes in order.

## Requirements

### In-app purchases

NetUtils requires iOS 26 or later and uses StoreKit 2. StoreKit verifies purchases on the device. Building the app requires no App Store shared secret.

WhoisXML supports monthly and yearly subscriptions and a one-time purchase. Google Web Risk has a separate one-time purchase. Users can also enter their own service API keys under **Settings → Data Feeds**. The default service keys are stored on [Cloudflare Workers](https://www.cloudflare.com/products/cloudflare-workers/).

Open `ec3730.xcworkspace` and run the `ec3730` scheme to test purchases locally with `ec3730/Store.storekit`. The `ec3730Tests` target uses the same catalog for its StoreKit tests.

### Releasing

[fastlane](https://fastlane.tools/) is used for screenshots. 

## Credits

Icons by [Nucleo](https://nucleoapp.com/)
