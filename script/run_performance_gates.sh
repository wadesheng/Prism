#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_PATH="${PRISM_PERFORMANCE_SCRATCH_PATH:-$ROOT_DIR/.build-performance-tests}"

export PRISM_ASSERT_PERFORMANCE=1

FILTERS=(
  "PhaseBBenchmarkTests"
  "PhaseCMarketBenchmarkTests"
  "AssetImportBenchmarkTests"
  "PrismBackupServiceTests.productionPerformance"
  "PhaseDIntelligenceBenchmarkTests"
  "AccountTransferBenchmarkTests"
  "AdvisorReportHistoryBenchmarkTests"
  "MonthEndBaselineTests.twentyYearHistoryPerformance"
  "ExpectedCashOccurrenceTests.thousandEventPerformance"
  "LongTermWealthProjectionTests.maximumHistoryPerformance"
  "LongTermWealthProjectionTests.extremesAndPerformance"
)

for filter in "${FILTERS[@]}"; do
  echo "Running isolated Release performance gate: $filter"
  swift test \
    -c release \
    --scratch-path "$SCRATCH_PATH" \
    --filter "$filter"
done
