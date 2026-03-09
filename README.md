# Cassandra YCSB Benchmark Suite

Automated benchmarking of Apache Cassandra 5.0.6 using YCSB 0.17.0 with NUMA memory binding support.

## Prerequisites

- **Apache Cassandra 5.0.6** — download from [Apache Cassandra](https://www.apache.org/dyn/closer.lua/cassandra/5.0.6/apache-cassandra-5.0.6-bin.tar.gz) and extract into `apache-cassandra-5.0.6/`
  ```bash
  curl -O https://dlcdn.apache.org/cassandra/5.0.6/apache-cassandra-5.0.6-bin.tar.gz
  tar xzf apache-cassandra-5.0.6-bin.tar.gz
  ```
- **YCSB 0.17.0** — download from [YCSB GitHub](https://github.com/brianfrankcooper/YCSB) and extract into `ycsb-0.17.0/`
  ```bash
  curl -O -L https://github.com/brianfrankcooper/YCSB/releases/download/0.17.0/ycsb-0.17.0.tar.gz
  tar xzf ycsb-0.17.0.tar.gz
  ```
- **Conda environments**:
  - `cassandra_3p11` (Python 3.11) — used for `cqlsh`
  - `cassandra_2p7p18` (Python 2.7.18) — used for YCSB
- **numactl** — for NUMA memory binding
- **Java** — required by Cassandra and YCSB

## Scripts

### `setup.sh` — Run a single workload

Stops any running Cassandra, starts a fresh instance with NUMA binding, creates the keyspace/table, runs YCSB load + run phases, and collects all results.

```bash
bash setup.sh <workload> <recordcount> <operationcount> <threads> <numanode> [results_dir]
```

| Argument | Default | Description |
|---|---|---|
| `workload` | `workloada` | YCSB workload name (workloada–workloadf) |
| `recordcount` | `1000000` | Number of records to load |
| `operationcount` | `1000000` | Number of operations to run |
| `threads` | `16` | Number of YCSB client threads |
| `numanode` | `0` | NUMA node for memory binding |
| `results_dir` | auto-timestamped | Base results directory |

**Examples:**
```bash
bash setup.sh workloada
bash setup.sh workloada 10000000 10000000 32 1
bash setup.sh workloada 1000000 1000000 16 0 results/test_A
```

### `run_all_workloads.sh` — Run workloads A through F

Iterates over all six YCSB workloads, calling `setup.sh` for each. Generates a summary table at the end via `postprocess.sh`.

```bash
bash run_all_workloads.sh <recordcount> <operationcount> <threads> <numanode> [results_dir]
```

**Examples:**
```bash
bash run_all_workloads.sh
bash run_all_workloads.sh 1000000 1000000 16 0 results/test_A
bash run_all_workloads.sh 10000000 10000000 32 1 results/numa1_10M
```

### `postprocess.sh` — Generate summary table

Reads YCSB logs and memory samples from a batch results directory and prints an aligned summary table.

```bash
bash postprocess.sh <batch_results_dir>
```

**Examples:**
```bash
bash postprocess.sh results/test_A
```

**Sample output:**
```
Workload     |              Phase |    Ops/sec |        Ops |    Avg(us) |    P95(us) |    P99(us) | Runtime(s) | RSS_Max(MB)
------------ | ------------------ | ---------- | ---------- | ---------- | ---------- | ---------- | ---------- | -----------
workloada    |               LOAD |    27825.7 |    1000000 |      513.0 |        787 |       1191 |       35.9 |       33789
             |               READ |    31519.9 |     500280 |      482.3 |        700 |        994 |       31.7 |
             |             UPDATE |    31519.9 |     499720 |      420.6 |        610 |        853 |       31.7 |
------------ | ------------------ | ---------- | ---------- | ---------- | ---------- | ---------- | ---------- | -----------
```

## Results Directory Structure

Each run produces a self-contained results directory:

```
results/test_A/
  workloada/
    ycsb_load.log              # YCSB load phase output
    ycsb_run.log               # YCSB run phase output
    tablestats_before_load.txt # nodetool tablestats before load
    tablestats_after_load.txt  # nodetool tablestats after load
    tablestats_after_run.txt   # nodetool tablestats after run
    cassandra_memory.log       # RSS/VMS samples (1s interval, CSV)
    cassandra_stdout.log       # Cassandra stdout/stderr
    cassandra_system.log       # Cassandra system.log copy
    cassandra_debug.log        # Cassandra debug.log copy
    cassandra_gc.log           # Cassandra GC log copy
    summary.txt                # Per-workload summary report
  workloadb/
    ...
  workloadf/
    ...
  batch_summary.txt            # Summary table across all workloads
```

## Cassandra Configuration

- **JVM heap**: `-Xms31744M -Xmx31744M` (G1GC)
- **Replication**: `SimpleStrategy`, replication factor 1
- **Table schema**: `ycsb.usertable` with `y_id` primary key and 10 varchar fields (`field0`–`field9`)

## YCSB Workloads

| Workload | Description |
|---|---|
| A | 50% read, 50% update |
| B | 95% read, 5% update |
| C | 100% read |
| D | 95% read, 5% insert (read latest) |
| E | 95% scan, 5% insert |
| F | 50% read, 50% read-modify-write |
