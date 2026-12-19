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

## Requirements

### In-app purchases

NetUtils requires iOS 26 or later and uses StoreKit 2. StoreKit verifies purchases on the device. Building the app requires no App Store shared secret.

WhoisXML supports monthly and yearly subscriptions and a one-time purchase. Google Web Risk has a separate one-time purchase. Users can also enter their own service API keys under **Settings → Data Feeds**. The default service keys are stored on [Cloudflare Workers](https://www.cloudflare.com/products/cloudflare-workers/).

Open `ec3730.xcworkspace` and run the `ec3730` scheme to test purchases locally with `ec3730/Store.storekit`. The `ec3730Tests` target uses the same catalog for its StoreKit tests.

### Releasing

[fastlane](https://fastlane.tools/) is used for screenshots. 

## Credits

Icons by [Nucleo](https://nucleoapp.com/)
