#!/bin/bash
#
# postprocess.sh — Generate a summary table from YCSB benchmark results.
#
# Reads YCSB load/run logs and memory samples from each workload subdir
# and prints an aligned table with throughput, latency, and memory metrics.
#
# Usage:
#   bash postprocess.sh <batch_results_dir>
#
# Arguments:
#   batch_results_dir  Directory containing workload subdirs (workloada/, workloadb/, etc.)
#
# Examples:
#   bash postprocess.sh results/test_A
#   bash postprocess.sh results/20260309_001234
#
# Output:
#   Prints summary table to stdout and saves to <batch_results_dir>/batch_summary.txt
#
#   Columns: Workload | Phase | Ops/sec | Ops | Avg(us) | P95(us) | P99(us) | Runtime(s) | RSS_Max(MB)

if [ $# -eq 0 ] || [ ! -d "$1" ]; then
  echo "Usage: bash postprocess.sh <batch_results_dir>"
  echo "  e.g. bash postprocess.sh results/20260309_001234"
  exit 1
fi

RESULTS_DIR="$1"

ycsb_metric() {
  local file="$1" op="$2" metric="$3"
  grep "^\[$op\], $metric," "$file" 2>/dev/null | awk -F', ' '{print $3}'
}

fmt_num() {
  local val="$1"
  [ -z "$val" ] && echo "N/A" && return
  if [[ "$val" != *.* ]]; then echo "$val"; else printf "%.1f" "$val"; fi
}

WORKLOADS=(workloada workloadb workloadc workloadd workloade workloadf)

COL="%-12s | %18s | %10s | %10s | %10s | %10s | %10s | %10s | %11s\n"
SEP=$(printf "$COL" "------------" "------------------" "----------" "----------" "----------" "----------" "----------" "----------" "-----------")

SUMMARY_FILE="$RESULTS_DIR/batch_summary.txt"

{
echo ""
echo "======================================================================================================================="
echo "  BATCH SUMMARY — $(date '+%Y-%m-%d %H:%M:%S')"
echo "  $RESULTS_DIR"
echo "======================================================================================================================="
echo ""

printf "$COL" \
  "Workload" "Phase" "Ops/sec" "Ops" "Avg(us)" "P95(us)" "P99(us)" "Runtime(s)" "RSS_Max(MB)"
echo "$SEP"

for workload in "${WORKLOADS[@]}"; do
  dir="$RESULTS_DIR/$workload"
  [ ! -d "$dir" ] && continue

  LOAD_LOG="$dir/ycsb_load.log"
  RUN_LOG="$dir/ycsb_run.log"
  MEM_LOG="$dir/cassandra_memory.log"

  RSS_MAX=$(awk -F, 'NR>1 {if($2>max) max=$2} END {printf "%.0f", max/1024}' "$MEM_LOG" 2>/dev/null)

  LOAD_TPUT=$(fmt_num "$(ycsb_metric "$LOAD_LOG" "OVERALL" "Throughput(ops/sec)")")
  LOAD_RT=$(ycsb_metric "$LOAD_LOG" "OVERALL" "RunTime(ms)")
  LOAD_RT_S=$(echo "${LOAD_RT:-0} / 1000" | bc -l 2>/dev/null | xargs printf "%.1f" 2>/dev/null)
  LOAD_OPS=$(ycsb_metric "$LOAD_LOG" "INSERT" "Operations")
  LOAD_AVG=$(fmt_num "$(ycsb_metric "$LOAD_LOG" "INSERT" "AverageLatency(us)")")
  LOAD_P95=$(ycsb_metric "$LOAD_LOG" "INSERT" "95thPercentileLatency(us)")
  LOAD_P99=$(ycsb_metric "$LOAD_LOG" "INSERT" "99thPercentileLatency(us)")

  printf "$COL" \
    "$workload" "LOAD" "$LOAD_TPUT" "${LOAD_OPS:-N/A}" "$LOAD_AVG" "${LOAD_P95:-N/A}" "${LOAD_P99:-N/A}" "${LOAD_RT_S:-N/A}" "${RSS_MAX:-N/A}"

  for OP in READ UPDATE INSERT SCAN READ-MODIFY-WRITE; do
    OP_COUNT=$(ycsb_metric "$RUN_LOG" "$OP" "Operations")
    [ -z "$OP_COUNT" ] && continue
    RUN_TPUT=$(fmt_num "$(ycsb_metric "$RUN_LOG" "OVERALL" "Throughput(ops/sec)")")
    RUN_RT=$(ycsb_metric "$RUN_LOG" "OVERALL" "RunTime(ms)")
    RUN_RT_S=$(echo "${RUN_RT:-0} / 1000" | bc -l 2>/dev/null | xargs printf "%.1f" 2>/dev/null)
    OP_AVG=$(fmt_num "$(ycsb_metric "$RUN_LOG" "$OP" "AverageLatency(us)")")
    OP_P95=$(ycsb_metric "$RUN_LOG" "$OP" "95thPercentileLatency(us)")
    OP_P99=$(ycsb_metric "$RUN_LOG" "$OP" "99thPercentileLatency(us)")

    printf "$COL" \
      "" "$OP" "$RUN_TPUT" "$OP_COUNT" "$OP_AVG" "${OP_P95:-N/A}" "${OP_P99:-N/A}" "$RUN_RT_S" ""
  done

  echo "$SEP"
done

echo ""
echo "======================================================================================================================="
} | tee "$SUMMARY_FILE"

echo ""
echo "Summary saved to: $SUMMARY_FILE"
