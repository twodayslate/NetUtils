# TestFlight publishing

The `TestFlight` GitHub Actions workflow archives and uploads NetUtils whenever
`master` is pushed. It can also be run manually against `master`. Pull requests
that change the release configuration run validation without receiving signing
credentials or uploading a build.

Publishing uses GitHub's `xcode-27` hosted Mac with Xcode 27.3. No self-hosted
runner is required. Concurrent releases are serialized so an upload is not
canceled by a newer push.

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

The release version remains the project's `MARKETING_VERSION`. The workflow
overrides the build number with `1000 + github.run_number`, followed by the
run attempt (for example, `1001.1`). This starts above the existing manual
builds and gives a rerun a fresh build number. The workflow fails explicitly
before exceeding Apple's numeric component limits.

The upload waits for processing, attaches the commit subject and Actions run
link as What to Test, and adds the build to the existing **App Store Connect
Users** internal group. Export compliance uses the app's existing
`ITSAppUsesNonExemptEncryption = false` declaration. External Beta App Review
and production App Store submission remain manual.

When a credential is missing, publishing fails with the missing setting's name
without printing its value. Build logs are saved as a best-effort failure
artifact; artifact storage limits do not prevent an upload.

## Local validation

```sh
actionlint
shellcheck Scripts/CI/prepare-xcode.sh
bash -n Scripts/CI/prepare-xcode.sh
plutil -lint Configuration/TestFlightExportOptions.plist
xcodebuild -showBuildSettings -workspace ec3730.xcworkspace -scheme ec3730 \
  -configuration Release -sdk iphoneos \
  -xcconfig Configuration/TestFlightSigning.xcconfig
```
