# Shared Apple CI tools

The [apple-ci repository](https://github.com/twodayslate/apple-ci) owns the reusable validation workflow and common scripts. The setup action reads [apple-ci.json](apple-ci.json) after checkout and installs the requested helpers at ignored paths. Edit the shared source to change those helpers. Keep app configuration and credentials here.

For local CI tests, run the following from this repository's root after checkout and whenever the Actions pin changes. It installs only the version used by this checkout.

```sh
(
  set -eu
  pin=$(git grep -h 'uses: twodayslate/apple-ci/actions/setup@' -- '.github/workflows/*.yml' |
    sed -E 's/^.*actions\/setup@([0-9a-f]{40}).*$/\1/' | sort -u)
  test "${#pin}" = 40
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  git -C "$tmp" init -q
  git -C "$tmp" fetch -q --depth=1 https://github.com/twodayslate/apple-ci.git "$pin"
  git -C "$tmp" checkout --detach -q "$pin"
  python3 -B "$tmp/install.py"
)
```

Dependabot checks GitHub Actions weekly and groups changes to apple-ci into one review. Keep all its references at the same full commit SHA. The shared workflow checks this on pull requests.

## Signed iOS archives

The TestFlight workflow uses `apple-ci/actions/download-profiles` to stage each bundle’s profiles in an isolated temporary home. It passes those staging directories to `apple-ci/actions/archive-testflight`, which validates and installs the selected profiles, archives, exports and verifies the IPA, and cleans up its profiles and signing keychain. Profile names and target-specific signing settings remain in `Configuration/TestFlightExportOptions.plist` and `Configuration/TestFlightSigning.xcconfig`. Signing/archive fixtures live in apple-ci.
