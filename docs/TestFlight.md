# TestFlight publishing

The `TestFlight` GitHub Actions workflow archives and uploads NetUtils whenever
`master` is pushed. It can also be run manually against `master`. Pull requests
do not trigger this workflow.

Publishing uses GitHub's `xcode-27` hosted Mac with Xcode 27.3. No self-hosted
runner is required. Concurrent releases are serialized so an upload is not
canceled by a newer push. Up to 100 pending releases can queue without replacing
one another; GitHub cancels additional runs when that queue is full.

Preparation builds the Mac formatter and downloads SwiftLint before archiving,
so the project's build phases find their tools without inheriting the iOS SDK
when compiling a host tool.

## Signing configuration

The GitHub environment `testflight` must allow deployments only from `master`.
It contains these variables:

- `APPSTORE_API_KEY_ID`: The NetUtils TestFlight App Store Connect key ID.
- `APPSTORE_ISSUER_ID`: The App Store Connect team issuer ID.

It contains these secrets:

- `APPSTORE_API_PRIVATE_KEY`: The complete `.p8` private key.
- `APPSTORE_CERTIFICATES_FILE_BASE64`: The Apple Distribution certificate and
  private key exported as a password-protected `.p12`, encoded as base64.
- `APPSTORE_CERTIFICATES_PASSWORD`: The `.p12` password.

The Apple Developer portal must have an active **NetUtils App Store** profile
for `com.twodayslate.ec3730`, team `C6L3992RFB`, containing that distribution
certificate and the app's push, Wi-Fi information, and CloudKit entitlements.
The workflow downloads the existing profile; it does not create or renew it.

`Configuration/TestFlightSigning.xcconfig` applies manual distribution signing
only to the app target. The project retains its normal local signing settings.
`Configuration/TestFlightExportOptions.plist` exports for App Store Connect
with the Production CloudKit environment.

## Versions and testers

The release version remains the project's `MARKETING_VERSION`. Like
ChainOfCustody, publishing installs the App Store Connect CLI. Inside the
serialized release, the CLI checks processed builds and in-flight uploads for
this app's iOS builds. The workflow chooses the next whole number above the
highest observed build, with a minimum of `1001`. For example, an existing
`1011.1` yields `1012`, even when retrying an older Actions run. The workflow
fails if the lookup fails or the next number exceeds `9999`.

The upload waits for processing, attaches the commit subject and Actions run
link as What to Test, and adds the build to the existing **App Store Connect
Users** internal group. Export compliance uses the app's existing
`ITSAppUsesNonExemptEncryption = false` declaration. External Beta App Review
and production App Store submission remain manual.

The upload action leaves its optional `uses-non-exempt-encryption` input unset.
Apple reads compliance from the uploaded app's `Info.plist` and rejects an API
update when that value is already set.

When a credential is missing, publishing fails with the missing setting's name
without printing its value. Build logs are saved as a best-effort failure
artifact; artifact storage limits do not prevent an upload.

## Local validation

```sh
actionlint -ignore '^unexpected key "queue" for "concurrency" section\.'
shellcheck Scripts/CI/prepare-xcode.sh
bash -n Scripts/CI/prepare-xcode.sh
plutil -lint Configuration/TestFlightExportOptions.plist
xcodebuild -showBuildSettings -workspace ec3730.xcworkspace -scheme ec3730 \
  -configuration Release -sdk iphoneos \
  -xcconfig Configuration/TestFlightSigning.xcconfig
```

The narrow actionlint exception is required because 1.7.12 does not recognize
GitHub's `concurrency.queue` setting (rhysd/actionlint#657).
