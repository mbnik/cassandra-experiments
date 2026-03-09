#!/bin/bash
#
# run_all_workloads.sh — Run YCSB workloads A through F sequentially.
#
# Iterates over workloads A-F, calling setup.sh for each one.
# After all workloads complete, generates a summary table via postprocess.sh.
#
# Usage:
#   bash run_all_workloads.sh <recordcount> <operationcount> <threads> <numanode> [results_dir]
#
# Arguments:
#   recordcount    Number of records to load (default: 1000000)
#   operationcount Number of operations to run (default: 1000000)
#   threads        Number of YCSB client threads (default: 16)
#   numanode       NUMA node for memory binding (default: 0)
#   results_dir    Output directory for all results (default: results/<timestamp>)
#
# Examples:
#   bash run_all_workloads.sh
#   bash run_all_workloads.sh 1000000 1000000 16 0 results/test_A
#   bash run_all_workloads.sh 10000000 10000000 32 1 results/numa1_10M
#
# Output:
#   <results_dir>/
#     workloada/   workloadb/   ...   workloadf/
#     batch_summary.txt
#

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

RECORDCOUNT=${1:-1000000}
OPERATIONCOUNT=${2:-1000000}
THREADS=${3:-16}
NUMANODE=${4:-0}
RESULTS_DIR=${5:-$SCRIPT_DIR/results/$(date +%Y%m%d_%H%M%S)}

mkdir -p "$RESULTS_DIR"

WORKLOADS=(workloada workloadb workloadc workloadd workloade workloadf)

echo "=== YCSB Batch Run: Workloads A through F ==="
echo "  recordcount=$RECORDCOUNT  operationcount=$OPERATIONCOUNT  threads=$THREADS  numa=$NUMANODE"
echo "  results: $RESULTS_DIR"
echo ""

for workload in "${WORKLOADS[@]}"; do
  echo ">>> Starting $workload at $(date)"
  bash "$SCRIPT_DIR/setup.sh" "$workload" "$RECORDCOUNT" "$OPERATIONCOUNT" "$THREADS" "$NUMANODE" "$RESULTS_DIR"
  exit_code=$?
  if [ $exit_code -ne 0 ]; then
    echo "ERROR: $workload failed with exit code $exit_code"
    exit $exit_code
  fi
  echo ">>> Finished $workload at $(date)"
  echo ""
done

# Generate summary table from results
bash "$SCRIPT_DIR/postprocess.sh" "$RESULTS_DIR"
