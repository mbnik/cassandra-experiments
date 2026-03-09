#!/bin/bash
#
# setup.sh — Run a single YCSB workload against Cassandra.
#
# Stops any running Cassandra, starts a fresh instance with NUMA binding,
# creates the keyspace/table, runs YCSB load + run phases, collects
# tablestats, memory samples, and Cassandra logs into the results dir.
#
# Usage:
#   bash setup.sh <workload> <recordcount> <operationcount> <threads> <numanode> [results_dir]
#
# Arguments:
#   workload       YCSB workload name (default: workloada)
#   recordcount    Number of records to load (default: 1000000)
#   operationcount Number of operations to run (default: 1000000)
#   threads        Number of YCSB client threads (default: 16)
#   numanode       NUMA node for memory binding (default: 0)
#   results_dir    Base results directory; per-workload subdir created inside.
#                  If omitted, defaults to results/<workload>/<timestamp>/
#
# Examples:
#   bash setup.sh workloada
#   bash setup.sh workloada 10000000 10000000 32 1
#   bash setup.sh workloada 1000000 1000000 16 0 results/test_A
#
# Output:
#   <results_dir>/<workload>/
#     ycsb_load.log           YCSB load phase output
#     ycsb_run.log            YCSB run phase output
#     tablestats_before_load.txt / after_load.txt / after_run.txt
#     cassandra_memory.log    RSS/VMS samples (1s interval)
#     cassandra_stdout.log    Cassandra stdout/stderr
#     cassandra_system.log    Cassandra system.log copy
#     cassandra_debug.log     Cassandra debug.log copy
#     cassandra_gc.log        Cassandra GC log copy
#     summary.txt             Per-workload summary report
#

WORKLOAD=${1:-workloada}
RECORDCOUNT=${2:-1000000}
OPERATIONCOUNT=${3:-1000000}
THREADS=${4:-16}
NUMANODE=${5:-0}
RESULTS_DIR_BASE=${6:-}
NUMACTL="numactl --membind=$NUMANODE"

# Initialize conda for script usage
CONDA_BASE="${CONDA_BASE:-/home/mehdi/anaconda3}"
source "$CONDA_BASE/etc/profile.d/conda.sh"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
if [ -n "$RESULTS_DIR_BASE" ]; then
  # Make absolute if relative
  case "$RESULTS_DIR_BASE" in
    /*) RESULTS_DIR="$RESULTS_DIR_BASE/$WORKLOAD" ;;
    *)  RESULTS_DIR="$SCRIPT_DIR/$RESULTS_DIR_BASE/$WORKLOAD" ;;
  esac
else
  RESULTS_DIR="$SCRIPT_DIR/results/$WORKLOAD/$TIMESTAMP"
fi
mkdir -p "$RESULTS_DIR"
MEM_LOG="$RESULTS_DIR/cassandra_memory.log"

echo ""
echo "############################################"
echo "# Running workload: $WORKLOAD"
echo "# recordcount=$RECORDCOUNT  operationcount=$OPERATIONCOUNT  threads=$THREADS"
echo "# numa node: $NUMANODE "
echo "# results: $RESULTS_DIR"
echo "############################################"

# Stop any existing Cassandra instance for a clean run
CASS_PID=$(pgrep -f 'CassandraDaemon')
if [ -n "$CASS_PID" ]; then
  echo "Stopping existing Cassandra (PID: $CASS_PID)..."
  "$SCRIPT_DIR/apache-cassandra-5.0.6/bin/nodetool" stopdaemon 2>/dev/null || kill "$CASS_PID" 2>/dev/null
  for attempt in $(seq 1 60); do
    if ! pgrep -f 'CassandraDaemon' >/dev/null 2>&1; then
      echo "Cassandra stopped."
      break
    fi
    if [ "$attempt" -eq 60 ]; then
      echo "ERROR: Cassandra did not stop within 5 minutes. Force killing..."
      pkill -9 -f 'CassandraDaemon'
      sleep 2
    fi
    sleep 5
  done
fi

# Start Cassandra fresh
echo "Starting Cassandra..."
CASS_STDOUT_LOG="$RESULTS_DIR/cassandra_stdout.log"
$NUMACTL "$SCRIPT_DIR/apache-cassandra-5.0.6/bin/cassandra" -f > "$CASS_STDOUT_LOG" 2>&1 &
CASS_BG_PID=$!

# Wait for Cassandra to accept CQL connections
conda activate cassandra_3p11
for attempt in $(seq 1 60); do
  if "$SCRIPT_DIR/apache-cassandra-5.0.6/bin/cqlsh" -e "SELECT now() FROM system.local;" >/dev/null 2>&1; then
    echo "Cassandra is ready."
    break
  fi
  if [ "$attempt" -eq 60 ]; then
    echo "ERROR: Cassandra failed to start within 5 minutes."
    exit 1
  fi
  sleep 5
done
CASS_PID=$(pgrep -f 'CassandraDaemon')
echo "Cassandra PID: $CASS_PID"

# Start background memory monitor (sample every 1s)
echo "timestamp_epoch,rss_kb,vms_kb" > "$MEM_LOG"
(
  while kill -0 "$CASS_PID" 2>/dev/null; do
    ts=$(date +%s)
    read -r vms rss < <(ps -o vsz=,rss= -p "$CASS_PID" 2>/dev/null)
    [ -n "$rss" ] && echo "$ts,$rss,$vms" >> "$MEM_LOG"
    sleep 1
  done
) &
MONITOR_PID=$!

cleanup() {
  kill "$MONITOR_PID" 2>/dev/null
  wait "$MONITOR_PID" 2>/dev/null
}
trap cleanup EXIT

cd apache-cassandra-5.0.6
conda activate cassandra_3p11

# Drop keyspace with retries (dropping a large keyspace can be slow)
echo ""
echo ">>> bin/cqlsh --request-timeout=120 -e 'DROP KEYSPACE IF EXISTS ycsb;'"
MAX_RETRIES=5
for i in $(seq 1 $MAX_RETRIES); do
  echo "Attempting DROP KEYSPACE (try $i/$MAX_RETRIES)..."
  if bin/cqlsh --request-timeout=120 -e "DROP KEYSPACE IF EXISTS ycsb;" 2>&1; then
    echo "DROP KEYSPACE succeeded."
    break
  fi
  if [ "$i" -eq "$MAX_RETRIES" ]; then
    echo "ERROR: DROP KEYSPACE failed after $MAX_RETRIES attempts."
    exit 1
  fi
  echo "Retrying in 5 seconds..."
  sleep 5
done

echo ""
echo ">>> bin/cqlsh -e 'CREATE KEYSPACE ycsb ...'"
bin/cqlsh -e "CREATE KEYSPACE ycsb WITH replication = {'class': 'SimpleStrategy', 'replication_factor': 1};" || { echo "ERROR: CREATE KEYSPACE failed."; exit 1; }

echo ""
echo ">>> bin/cqlsh -e 'CREATE TABLE ycsb.usertable ...'"
bin/cqlsh -e "CREATE TABLE ycsb.usertable (y_id VARCHAR PRIMARY KEY, field0 VARCHAR, field1 VARCHAR, field2 VARCHAR, field3 VARCHAR, field4 VARCHAR, field5 VARCHAR, field6 VARCHAR, field7 VARCHAR, field8 VARCHAR, field9 VARCHAR);" || { echo "ERROR: CREATE TABLE failed."; exit 1; }

echo ""
echo ">>> bin/cqlsh -e 'DESCRIBE KEYSPACE ycsb;'"
bin/cqlsh -e "DESCRIBE KEYSPACE ycsb;" || { echo "ERROR: DESCRIBE KEYSPACE failed."; exit 1; }

CASS_DIR="$SCRIPT_DIR/apache-cassandra-5.0.6"

cd ../ycsb-0.17.0
conda activate cassandra_2p7p18

echo ""
echo "=== Before YCSB Load ==="
echo ">>> nodetool tablestats ycsb.usertable"
"$CASS_DIR/bin/nodetool" tablestats ycsb.usertable | tee "$RESULTS_DIR/tablestats_before_load.txt"

YCSB_LOAD_CMD="$NUMACTL bin/ycsb load cassandra-cql -s -P workloads/$WORKLOAD -p hosts=127.0.0.1 -p recordcount=$RECORDCOUNT -p core_workload_insertion_retry_limit=10 -p core_workload_insertion_retry_interval=1 -threads $THREADS"
echo ""
echo ">>> $YCSB_LOAD_CMD"
$NUMACTL bin/ycsb load cassandra-cql -s   -P workloads/$WORKLOAD   -p hosts=127.0.0.1   -p recordcount=$RECORDCOUNT   -p core_workload_insertion_retry_limit=10  -p core_workload_insertion_retry_interval=1  -threads $THREADS 2>&1 | tee "$RESULTS_DIR/ycsb_load.log"

echo ""
echo "=== After YCSB Load ==="
echo ">>> nodetool tablestats ycsb.usertable"
"$CASS_DIR/bin/nodetool" tablestats ycsb.usertable | tee "$RESULTS_DIR/tablestats_after_load.txt"

YCSB_RUN_CMD="$NUMACTL bin/ycsb run cassandra-cql -s -P workloads/$WORKLOAD -p hosts=127.0.0.1 -p operationcount=$OPERATIONCOUNT -p requestdistribution=uniform -p core_workload_insertion_retry_limit=10 -p core_workload_insertion_retry_interval=1 -threads $THREADS"
echo ""
echo ">>> $YCSB_RUN_CMD"
$NUMACTL bin/ycsb run  cassandra-cql -s   -P workloads/$WORKLOAD   -p hosts=127.0.0.1   -p operationcount=$OPERATIONCOUNT  -p requestdistribution=uniform  -p core_workload_insertion_retry_limit=10  -p core_workload_insertion_retry_interval=1  -threads $THREADS 2>&1 | tee "$RESULTS_DIR/ycsb_run.log"

echo ""
echo "=== After YCSB Run ==="
echo ">>> nodetool tablestats ycsb.usertable"
"$CASS_DIR/bin/nodetool" tablestats ycsb.usertable | tee "$RESULTS_DIR/tablestats_after_run.txt"

# Copy Cassandra logs into results directory
CASS_LOG_DIR="$SCRIPT_DIR/apache-cassandra-5.0.6/logs"
if [ -d "$CASS_LOG_DIR" ]; then
  cp "$CASS_LOG_DIR"/system.log "$RESULTS_DIR/cassandra_system.log" 2>/dev/null
  cp "$CASS_LOG_DIR"/debug.log "$RESULTS_DIR/cassandra_debug.log" 2>/dev/null
  cp "$CASS_LOG_DIR"/gc.log.0 "$RESULTS_DIR/cassandra_gc.log" 2>/dev/null
fi

SUMMARY_FILE="$RESULTS_DIR/summary.txt"
(
echo ""
echo "============================================"
echo "  BENCHMARK SUMMARY — $WORKLOAD"
echo "  $(date '+%Y-%m-%d %H:%M:%S')"
echo "============================================"

# Helper to extract a metric from a YCSB log
ycsb_metric() {
  local file="$1" op="$2" metric="$3"
  grep "^\[$op\], $metric," "$file" | awk -F', ' '{print $3}'
}

echo ""
echo "--- LOAD PHASE ---"
LOAD_LOG="$RESULTS_DIR/ycsb_load.log"
LOAD_THROUGHPUT=$(ycsb_metric "$LOAD_LOG" "OVERALL" "Throughput(ops/sec)")
LOAD_RUNTIME=$(ycsb_metric "$LOAD_LOG" "OVERALL" "RunTime(ms)")
LOAD_INS_OPS=$(ycsb_metric "$LOAD_LOG" "INSERT" "Operations")
LOAD_INS_AVG=$(ycsb_metric "$LOAD_LOG" "INSERT" "AverageLatency(us)")
LOAD_INS_P95=$(ycsb_metric "$LOAD_LOG" "INSERT" "95thPercentileLatency(us)")
LOAD_INS_P99=$(ycsb_metric "$LOAD_LOG" "INSERT" "99thPercentileLatency(us)")
LOAD_INS_FAIL=$(ycsb_metric "$LOAD_LOG" "INSERT-FAILED" "Operations")
printf "  Throughput:    %s ops/sec\n" "$LOAD_THROUGHPUT"
printf "  Runtime:       %s ms (%.1f s)\n" "$LOAD_RUNTIME" "$(echo "$LOAD_RUNTIME / 1000" | bc -l)"
printf "  Inserts:       %s (failed: %s)\n" "$LOAD_INS_OPS" "${LOAD_INS_FAIL:-0}"
printf "  Latency (us):  avg=%-8s p95=%-8s p99=%-8s\n" "$LOAD_INS_AVG" "$LOAD_INS_P95" "$LOAD_INS_P99"

echo ""
echo "--- RUN PHASE ---"
RUN_LOG="$RESULTS_DIR/ycsb_run.log"
RUN_THROUGHPUT=$(ycsb_metric "$RUN_LOG" "OVERALL" "Throughput(ops/sec)")
RUN_RUNTIME=$(ycsb_metric "$RUN_LOG" "OVERALL" "RunTime(ms)")
for OP in READ UPDATE INSERT SCAN READ-MODIFY-WRITE; do
  OP_COUNT=$(ycsb_metric "$RUN_LOG" "$OP" "Operations")
  [ -z "$OP_COUNT" ] && continue
  OP_AVG=$(ycsb_metric "$RUN_LOG" "$OP" "AverageLatency(us)")
  OP_P95=$(ycsb_metric "$RUN_LOG" "$OP" "95thPercentileLatency(us)")
  OP_P99=$(ycsb_metric "$RUN_LOG" "$OP" "99thPercentileLatency(us)")
  printf "  %-18s ops=%-10s avg=%-8s p95=%-8s p99=%-8s us\n" "$OP" "$OP_COUNT" "$OP_AVG" "$OP_P95" "$OP_P99"
done
printf "  Throughput:    %s ops/sec\n" "$RUN_THROUGHPUT"
printf "  Runtime:       %s ms (%.1f s)\n" "$RUN_RUNTIME" "$(echo "$RUN_RUNTIME / 1000" | bc -l)"

echo ""
echo "--- MEMORY ---"
echo "  Samples: $(( $(wc -l < "$MEM_LOG") - 1 ))"
awk -F, 'NR>1 {if(min=="" || $2<min) min=$2; if($2>max) max=$2; sum+=$2; n++} END {printf "  RSS — Min: %.1f MB, Max: %.1f MB, Avg: %.1f MB\n", min/1024, max/1024, sum/n/1024}' "$MEM_LOG"

echo ""
echo "--- DATA ---"
AFTER_STATS="$RESULTS_DIR/tablestats_after_run.txt"
SPACE_LIVE=$(grep "Space used (live):" "$AFTER_STATS" | awk '{print $NF}')
SSTABLE_COUNT=$(grep "^[[:space:]]*SSTable count:" "$AFTER_STATS" | head -1 | awk '{print $NF}')
PARTITIONS=$(grep "Number of partitions" "$AFTER_STATS" | awk '{print $NF}')
printf "  SSTables: %s   Space (live): %s bytes (%.2f GB)   Partitions: %s\n" \
  "$SSTABLE_COUNT" "$SPACE_LIVE" "$(echo "$SPACE_LIVE / 1073741824" | bc -l)" "$PARTITIONS"

echo ""
echo "============================================"
echo "  Results: $RESULTS_DIR"
echo "============================================"
) | tee "$SUMMARY_FILE"
ls -lh "$RESULTS_DIR/"
