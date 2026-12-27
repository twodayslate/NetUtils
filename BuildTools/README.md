Xcode builds prepare missing host tools automatically, without inheriting the iOS
SDK. To prepare the formatter ahead of time (as CI does), run from the repo root:

```sh
env -u SDKROOT swift build --package-path BuildTools -c release --product swiftformat
```

Build phases report formatting and lint violations as warnings without rewriting
source. Tool failures still fail the build. To apply formatting explicitly:

```sh
BuildTools/.build/release/swiftformat --config .swiftformat .
BuildTools/.build/artifacts/swiftlint/SwiftLintBinary/SwiftLintBinary.artifactbundle/macos/swiftlint lint --config .swiftlint.yml --fix .
```
