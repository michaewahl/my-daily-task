#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
check_dir=$(mktemp -d "${TMPDIR:-/tmp}/daily-three-check.XXXXXX")
trap 'rm -f "$check_dir/verify"; rmdir "$check_dir"' EXIT

swiftc Sources/DailyThreePrint/ApprovedPlan.swift Sources/DailyThreePrint/PrintLayout.swift \
    Sources/DailyThreePrint/PrintSchedule.swift Tests/Verify.swift -o "$check_dir/verify"
"$check_dir/verify"
