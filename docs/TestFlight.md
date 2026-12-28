# TestFlight publishing

For local CI checks, [install the pinned apple-ci helpers](../.github/APPLE-CI.md) first. GitHub Actions installs them after checkout.

The `TestFlight` GitHub Actions workflow archives and uploads NetUtils whenever
`master` is pushed. It can also be run manually against `master`. Pull requests
do not trigger this workflow. The separate `CI checks` workflow validates the
workflows, CI scripts, export plist and CloudKit schema on Ubuntu for every
pull request. TestFlight runs the same checks before publishing.

The `App tests` workflow runs the Core Data, credit ledger and StoreKit tests
on a GitHub-hosted Mac for every PR. It uses the same `Scripts/CI/test-credits.sh`
command as publishing. It has read-only access to the repository and no
deployment environment. Only the publishing workflow deploys the schema,
signs the archive and uploads the build.

Publishing uses GitHub's `xcode-27` hosted Mac with Xcode 27.3. No self-hosted
runner is required. Concurrent releases are serialized so an upload is not
canceled by a newer push. Up to 100 pending releases can queue without replacing
one another; GitHub cancels additional runs when that queue is full.

Preparation builds the Mac formatter and downloads SwiftLint before archiving,
so the project's build phases find their tools without inheriting the iOS SDK
when compiling a host tool.

Before signing or uploading, publishing generates the complete CloudKit schema
from **both Core Data models and the credit contract**, runs the compiled-model
and credit migration tests, validates the schema with Apple, imports safe
additions into Development, and deploys them to Production with `asc` 7.22.0.
A fresh Production export must match the generated plan before the build proceeds.
No simulator iCloud login is required. See [CloudKit automation](CloudKit.md) for
generation, safeguards, supported model constructs, and session renewal.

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
- `CLOUDKIT_MANAGEMENT_TOKEN`: A CloudKit management token for team `C6L3992RFB`.
  Used to export, validate, and import the complete Development schema. This is
  separate from the App Store Connect API key and has management privileges.
- `ASC_WEB_SESSION`: An exported `asc web auth` session for `zac@gorak.us` with
  CloudKit Console access to team `C6L3992RFB`. Required when Production needs
  additions. This is an Apple Account session, not an App Store Connect API key;
  renew it when Apple expires or revokes it. Cookies stay in an ephemeral
  directory outside build artifacts and are removed when the script exits.

Missing/expired credentials stop publishing before signing or uploading. The
management token is already configured; the Apple Account session must also be
configured before merging this deployment workflow.

The Apple Developer portal must have an active **NetUtils App Store** profile
for `com.twodayslate.ec3730`, team `C6L3992RFB`, containing that distribution
certificate and the app's push, Wi-Fi information, and CloudKit entitlements.
The workflow downloads the existing profile; it does not create or renew it.

`Configuration/TestFlightSigning.xcconfig` applies manual distribution signing
only to the app target. The project retains its normal local signing settings.
`Configuration/TestFlightExportOptions.plist` exports for App Store Connect
with the Production CloudKit environment.

## Versions and testers

The build number uses the UTC year and the TestFlight workflow's
`GITHUB_RUN_NUMBER`. For example, run 100 in 2027 builds `2027.100`.
The marketing version stays in the project.

The App Store Connect CLI checks both processed and in-flight builds.
Publishing stops if the lookup fails or an equal or newer build exists.
Rerunning a job keeps its run number. If a build was already uploaded,
start a new TestFlight workflow on the default branch for a fresh number.

What to Test starts with “Bug fixes and improvements.” followed by a blank
line and one abbreviated commit ID per line, oldest first. The upload omits
commit messages and build links.

The list includes all commits since the last
confirmed upload on `master`, including merged branches. Pushes and manual runs
count only when the upload step succeeded. The most recent upload completion
time across all attempts determines the previous build. If an older run ships
again, the next release includes any changes missing from that build.
This also applies when the histories diverge. If the most recent upload
commit cannot be resolved, publishing stops. A failed or canceled upload
leaves its commits for the next build. Rebuilding the same
or an earlier revision uses only the opening sentence. With no prior upload, the
first build uses all available history.

Git starts with seven characters per ID and extends ambiguous prefixes.
If the list exceeds TestFlight’s 4,000 UTF-16 code unit limit, the workflow
asks Git for shorter unique IDs, down to a minimum of four characters.
If the list still exceeds the limit, only the newest complete IDs appear in
TestFlight. The Actions summary reports how many fit. When storage is
available, the `testflight-release-notes` artifact contains the complete ID
list in `all-commits.txt` and the submitted text in `testflight.txt`.

The upload waits for processing and adds the build to the existing **App Store Connect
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
python3 -B -m unittest discover -s Scripts/CI -p 'test_*.py'
python3 Scripts/CI/generate-cloudkit-schema.py --check --out /tmp/NetUtils.ckdb
python3 Scripts/CI/check-cloudkit-schema.py --schema /tmp/NetUtils.ckdb
plutil -lint Configuration/TestFlightExportOptions.plist
xcodebuild -showBuildSettings -workspace ec3730.xcworkspace -scheme ec3730 \
  -configuration Release -sdk iphoneos \
  -xcconfig Configuration/TestFlightSigning.xcconfig
```

The narrow actionlint exception is required because 1.7.12 does not recognize
GitHub's `concurrency.queue` setting (rhysd/actionlint#657).

The checked-in `.ckdb` is a compatibility baseline exported on December 24, 2026
(UTC). Generation preserves its fields, indexes, and permissions for older app
versions. It is not proof of the server's current state. With credentials supplied
securely in the environment, `python3 Scripts/CI/deploy-cloudkit-schema.py`
validates a live plan without changing either environment; adding `--apply`
imports and deploys safe additions. `python3 Scripts/CI/check-cloudkit-schema.py
--live` independently checks every required model and credit field in Production.
Never put credentials in shell history or commit them.
