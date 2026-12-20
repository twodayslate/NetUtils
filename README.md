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
- Free NSFW host check using Cloudflare 1.1.1.1 for Families (adult content and malware filtering)
- Ping utility
- TCP/UDP port scanner and Bonjour service discovery ([capabilities](docs/Scanner.md))
- View page source
- Wake-on-LAN with saved devices, IPv4 or hostname destinations, configurable UDP port, and optional SecureOn

## Query history and changes

Open **Host → History** to see one thread per exact URL, sorted by the latest lookup. Each thread shows its latest date, result count, and number of saved lookups. Open a thread to view its latest saved result in the regular result view.

Tap **Time Machine** to browse a stack of saved results, with older snapshots receding behind the selected result. Drag the timeline to travel through lookups, swipe up/down on the date header, or use **Older** and **Newer**. Tap the date to choose a lookup from the timeline list. **Latest** returns to the newest snapshot within Time Machine. Tap **Back** to leave Time Machine and return to the regular latest result. Reduce Motion removes the travel animation, and accessibility text sizes use a flat result window.

Tap **Compare** to compare a historical snapshot with the latest result. From the latest result, Compare defaults to the previous lookup. Choose **Earlier lookup** to change the baseline. Changed fields show their earlier and later values, grouped by service; unchanged services can also be shown. Comparison is unavailable when there is only one saved date.

Delete a thread from History to remove all its lookups, or delete individual snapshots from the timeline. Both actions confirm how many lookups will be deleted.

Choose **Inline** for stacked earlier/later values or **Side by Side** for aligned columns. The layout control stays visible while scrolling, and the app remembers your choice. Both layouts show the same complete values, with −/+ markers and tinted backgrounds.

Comparisons use saved results, so they need no new requests. A service recorded in only one lookup may have been skipped or failed in the other lookup. Arrays are shown as complete before-and-after values, including changes in order.

## Requirements

### In-app purchases

NetUtils requires iOS 26 or later and uses StoreKit 2. StoreKit verifies purchases on the device. Building the app requires no App Store shared secret.

WhoisXML supports monthly and yearly subscriptions and a one-time purchase. Google Web Risk has a separate one-time purchase. Users can also enter their own service API keys under **Settings → Data Feeds**. The default service keys are stored on [Cloudflare Workers](https://www.cloudflare.com/products/cloudflare-workers/).

Open `ec3730.xcworkspace` and run the `ec3730` scheme to test purchases locally with `ec3730/Store.storekit`. The `ec3730Tests` target uses the same catalog for its StoreKit tests.

### Releasing

Wake-on-LAN uses UDP broadcast. For physical devices, request Apple's
[multicast networking entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast)
for the app identifier and regenerate provisioning profiles with that capability.
The entitlement and Local Network usage description are included in the app.
Allow Local Network access when prompted. Simulator tests verify packet bytes and
UDP delivery; waking hardware still requires a physical-device check on a LAN
with Wake-on-LAN enabled on the target computer.

Open Pages → Wake-on-LAN to add a device. Use its Ethernet MAC address and the
default broadcast destination, or specify a subnet broadcast address, hostname,
or DDNS name and UDP port. Hostnames are resolved to IPv4 on each send so DDNS
changes take effect without editing the saved device. Unicast waking still
depends on the target network delivering the packet to the sleeping computer.
Saved devices can be edited or deleted, and the page can be pinned and
reordered through Settings. A successful send reports transmission, since
Wake-on-LAN has no acknowledgement. Device profiles use a local SwiftData store at
`Library/Application Support/WakeOnLAN/devices.store`. CloudKit sync is explicitly
disabled; no CloudKit schema publishing is needed. The store is included in normal
device backups. Existing profiles migrate from the previous JSON file or
UserDefaults, preserving their IDs and order. Legacy data is removed only after
the import commits. Failed loads block edits and retry before the next operation,
keeping the original data intact.

Only optional SecureOn passwords use the device-only Keychain; passwords are
never included in the SwiftData schema or retained in the saved-device list.
Enable **Use SecureOn** to enter a password. When editing, leave the password blank to keep it,
or turn off the toggle to remove it. Profiles remember that a password is required,
so restoring to another device prompts for re-entry instead of sending a packet
without SecureOn. The protocol transmits SecureOn unencrypted.

For Macs, enable **Wake for network access** in System Settings and keep the Mac
powered on and connected to power. A magic packet cannot power up a shut-down
Mac. See [Edovia's Mac wake setup guide](https://help.edovia.com/en/screens-5/how-to/wake-for-connections-mac).

In Shortcuts, add NetUtils → Wake on LAN and choose a saved device. You can also
ask Siri to “Wake Office PC with NetUtils.” The action uses the device's latest
saved destination, port, and SecureOn password and runs without opening the app.
Set up the device and allow Local Network access in NetUtils first. Devices are
saved locally; reselect a local device when using a synced shortcut on another
iPhone or iPad.
Unlock the device when a saved SecureOn password is needed from the Keychain.
To wake several computers, add a Wake on LAN action for each saved device.

The wake-on-LAN lifecycle UI test also exercises the installed app's Shortcuts
query and action on iOS 27 when built with
`SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG APP_INTENTS_SYSTEM_TESTING'`.
Keep this flag off for older simulators: the SDK's AppIntentsTesting framework
depends on system libraries that those runtimes do not provide.

[fastlane](https://fastlane.tools/) is used for screenshots. 

## Credits

Icons by [Nucleo](https://nucleoapp.com/)
