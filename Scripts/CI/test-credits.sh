#!/bin/bash
set -euo pipefail

device_id="$(xcrun simctl list devices available --json | python3 -c 'import json, re, sys; devices = json.load(sys.stdin)["devices"]; runtimes = sorted((r for r in devices if ".iOS-" in r), key=lambda r: tuple(map(int, re.search(r"\.iOS-(\d+(?:-\d+)*)", r)[1].split("-"))), reverse=True); print(next(d["udid"] for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")))')"
mkdir -p .build
xcodebuild test -workspace ec3730.xcworkspace -scheme ec3730 \
  -destination "platform=iOS Simulator,id=$device_id" \
  -derivedDataPath .build/CreditTests -resultBundlePath .build/CreditTests.xcresult \
  -only-testing:ec3730Tests/CoreDataCloudKitSchemaTests \
  -only-testing:ec3730Tests/CloudKitCreditLedgerTests \
  -only-testing:ec3730Tests/CreditGrantPlannerTests \
  -only-testing:ec3730Tests/CreditLedgerTests \
  -only-testing:ec3730Tests/StoreKitModelTests/testAskToBuyGrantsOnlyAfterApprovalThroughUpdates \
  -only-testing:ec3730Tests/StoreKitCreditRegressionTests \
  -only-testing:ec3730Tests/PurchaseRecoveryTests \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 \
  -maximum-test-execution-time-allowance 120 \
  -parallel-testing-enabled NO -skipMacroValidation CODE_SIGN_IDENTITY=- \
  | tee .build/credit-tests.log
