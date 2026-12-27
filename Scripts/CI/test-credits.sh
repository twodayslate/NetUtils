#!/bin/bash
set -euo pipefail

device_id="$(xcrun simctl list devices available --json | python3 -c 'import json, re, sys; devices = json.load(sys.stdin)["devices"]; runtimes = sorted((r for r in devices if ".iOS-" in r), key=lambda r: tuple(map(int, re.search(r"\.iOS-(\d+(?:-\d+)*)", r)[1].split("-"))), reverse=True); print(next(d["udid"] for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")))')"
mkdir -p .build
xcrun simctl bootstatus "$device_id" -b
options=(
  -workspace ec3730.xcworkspace -scheme ec3730
  -destination "platform=iOS Simulator,id=$device_id"
  -derivedDataPath .build/CreditTests
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120
  -maximum-test-execution-time-allowance 120
  -parallel-testing-enabled NO -skipMacroValidation CODE_SIGN_IDENTITY=-
)

# First exercise the local StoreKitTest catalog and history on the new simulator.
# Use a fresh test host for Ask to Buy so the first purchase sheet doesn't race
# first-launch account setup. Both invocations must pass.
history=ec3730Tests/StoreKitCreditRegressionTests/testPurchaseHistoryStaysUnknownUntilConsumablePacksHaveBeenChecked
xcodebuild test "${options[@]}" -resultBundlePath .build/CreditStorage.xcresult \
  -only-testing:ec3730Tests/CoreDataCloudKitSchemaTests \
  -only-testing:ec3730Tests/CloudKitCreditLedgerTests \
  -only-testing:ec3730Tests/CreditGrantPlannerTests \
  -only-testing:ec3730Tests/CreditLedgerTests \
  -only-testing:"$history" | tee .build/credit-storage.log

suites=(
  -only-testing:ec3730Tests/StoreKitModelTests/testAskToBuyGrantsOnlyAfterApprovalThroughUpdates
  -only-testing:ec3730Tests/StoreKitCreditRegressionTests
  -skip-testing:"$history"
)
if [[ -f ec3730Tests/PurchaseRecoveryTests.swift ]]; then
  suites+=(-only-testing:ec3730Tests/PurchaseRecoveryTests)
fi
xcodebuild test-without-building "${options[@]}" -resultBundlePath .build/CreditTests.xcresult \
  "${suites[@]}" | tee .build/credit-tests.log
