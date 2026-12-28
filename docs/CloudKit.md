# CloudKit schema automation

For local CI checks, [install the pinned apple-ci helpers](../.github/APPLE-CI.md) first. GitHub Actions installs them after checkout.

The TestFlight workflow covers the full `iCloud.com.twodayslate.netutils`
container for team `C6L3992RFB`. Core Data entities come from every current app
model registered in Xcode: `DataModel` (host history and pings) and
`NetUtilsCoreData` (service usage). Direct CloudKit credit records are included
from `Configuration/CloudKitCredits.json` and verified by the storage tests.
The workflow runs on pushes to `master` and manual dispatches, not pull requests.
Publishing and live schema changes run only on `master`.

## Generation

After editing a Core Data model, run:

```sh
python3 Scripts/CI/generate-cloudkit-schema.py --out /tmp/NetUtils.ckdb
```

Commit the generated `Configuration/CloudKitCoreData.json` alongside the model.
Do not edit the generated JSON or create Core Data record fields by hand.
CI's `--check` mode rejects stale generated output. The complete `.ckdb` is
regenerated from model source on every release; the bundled JSON lets a simulator
test independently compare the contract with **Xcode's compiled models**.
New app models are discovered automatically from Xcode's current-version entries;
an unregistered model or duplicate entity name stops generation.

This is a project generator using Apple's documented
[Core Data record mappings](https://developer.apple.com/documentation/coredata/reading-cloudkit-records-for-core-data),
not output from `initializeCloudKitSchema`. On a signed-out iOS 27.3 simulator,
we verified that even `.dryRun` fails because the mirroring delegate cannot
initialize without an iCloud account. The generator and compiled-model tests do
not need that account or save any CloudKit records.

Supported attributes are Integer 16/32/64, Boolean, Float, Double, Date, String,
UUID, URI, and Binary Data. String and Binary fields include Apple's `_ckAsset`
companions for large values. Transient properties are omitted. Optional,
unordered one-to-one and one-to-many relationships are supported; only the to-one
foreign key becomes a String field. New Core Data scalar fields receive the same
query/sort indexes as the existing deployed fields; Strings also get search
indexes. Asset fields are unindexed.

Inheritance, many-to-many/CDMR relationships, transformables, decimal attributes,
renaming identifiers, encrypted or derived properties, configurations, unsupported
syntax, and incompatible type changes stop generation. Extend the generator and
its tests before introducing these constructs. This avoids silently emitting a
schema whose encoding differs from Core Data's.

Apple's schema validation checks that the `.ckdb` can be imported; it does not
verify our translation of Core Data models. The compiled-model test checks model
coverage and supported field mappings, but does not compare against an Apple
initializer's generated schema. Changes to the mapping need their own review.

`Configuration/CloudKitProduction.ckdb` is the full Production export used as a
compatibility baseline. Generation retains every existing record type, field,
index, and permission, including fields retired from the current model. New record
types allow creation by iCloud users and writes by their creator; they do not add
public read access. Existing permissions are retained exactly. The initial plan
adds six asset companions absent from the baseline; it does not alter user data.

## Deployment

On each `master` release, after the simulator tests and before signing/upload:

1. Export live Production and Development with the management token.
2. Reject fields, types, indexes, or permissions outside the generated plan.
   Unrelated pending Development changes are never deliberately swept into a release.
3. Ask Apple to validate the complete schema. If Production needs changes,
   import the Apple Account session and check CloudKit Console access.
4. Re-export both environments to detect concurrent edits, then import the full
   schema into Development **without** deletion flags. Verify the imported schema
   matches the generated plan exactly and Production has not changed.
5. Use `asc cloudkit schema deploy --confirm --fail-on-breaking`. The CLI also
   refuses destructive or unknown operations and verifies Apple's result.
6. Export both environments again and require an exact match, then perform the
   independent check of all required Production field names/types.

No schema reset, record deletion, balance editing, or data migration is performed.
A deployment may remain applied if a later archive/upload fails; rerunning with
the same schema skips the already-completed deployment. A failed or uncertain
Apple deployment is not automatically retried by the script: inspect live state
before retrying the workflow. CloudKit provides no lock spanning these requests;
avoid editing the container in Console during a release. Re-exports detect many
concurrent edits, but cannot make the multi-request operation atomic.

For a live plan without mutations, supply `CLOUDKIT_MANAGEMENT_TOKEN` securely and
run:

```sh
python3 Scripts/CI/deploy-cloudkit-schema.py
```

The workflow uses `--apply`. It requires `ASC_WEB_SESSION` only when Production
needs changes. Scripts capture tool output to prevent credentials from leaking;
on an Apple rejection, run the relevant `asc` validation/status command locally
in a secure terminal for details. No session is included in build artifacts.

If live schema contains an unrelated change, review its live export. If it is
intentional and compatible, refresh the full Production compatibility baseline
in the same reviewed change, then regenerate. Never remove live fields or use
`--allow-deletions` to force a release through. For intentional Development-only
changes, finish/review their owning change before this release.

## Apple Account session setup and renewal

With `asc` 7.22.0 installed, sign in interactively (including Apple's 2FA) and
store the exported session directly in the protected GitHub environment:

```sh
asc cloudkit console login --apple-id zac@gorak.us
session_directory="$(mktemp -d)"
chmod 700 "$session_directory"
asc web auth export --apple-id zac@gorak.us --output-path "$session_directory/session.json"
gh secret set ASC_WEB_SESSION --repo twodayslate/NetUtils --env testflight < "$session_directory/session.json"
rm -rf "$session_directory"
```

The exported cookies act as account credentials. Keep them out of source control,
logs, artifacts, and shared caches. The workflow imports them into a temporary
file session cache with automatic login disabled; the Apple Account password is
not stored in GitHub. Apple controls session expiration, so unattended deployment
is possible but indefinite, renewal-free authentication is not guaranteed.
Renew the GitHub secret when CloudKit rejects the session. The separate management
token also expires and needs renewal. An App Store Connect API key cannot replace
either CloudKit credential.

The `testflight` GitHub environment permits only `master`. See
[publishing setup](TestFlight.md) for the remaining signing
requirements and [asc's deployment implementation](https://github.com/rorkai/App-Store-Connect-CLI/blob/7.22.0/internal/cli/cloudkit/console_schema.go)
for the CLI's additional checks.
