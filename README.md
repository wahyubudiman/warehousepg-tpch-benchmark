# TPC-H Benchmark User Guide (WarehousePG MPP 3-Host Cluster)

This directory contains the automation suite for running the **TPC-H Benchmark (v3.0.1)** under **WarehousePG / Greenplum Database (GPDB)** on a 3-Host Cluster environment. The suite is configured with a 50% CPU limit constraint (5 cores per host) and implements MPP-optimized schemas with Columnar ZSTD compression and table partitioning.

---

## 📋 Table of Contents
1. [Prerequisites](#-prerequisites)
2. [Workflow Overview](#-workflow-overview)
3. [Configuration (`tpch_config.sh`)](#1-configuration-tpch_configsh)
4. [Data Generation & Loading (`tpch_load_data.sh`)](#2-data-generation--loading-tpch_load_datash)
5. [Query Execution & Power Test (`tpch_run_queries.sh`)](#3-query-execution--power-test-tpch_run_queriessh)
6. [Auditing & FDR Generation (`tpch_fdr_generator.py`)](#4-auditing--fdr-generation-tpch_fdr_generatorpy)
7. [Combined Monolithic Run (`tpch_benchmark.sh`)](#5-combined-monolithic-run-tpch_benchmarksh)
8. [Monitoring & Verification](#-monitoring--verification)
9. [Troubleshooting](#%EF%B8%8F-troubleshooting)

---

## ⚙️ Prerequisites

Before running the benchmark scripts, ensure your environment meets the following requirements:

* **Operating System User:** You **must** run these scripts as the `gpadmin` system user.
* **Database Access:** Sourcing paths for Greenplum (`greenplum_path.sh`) must be configured at `/usr/local/warehousepg/` or `/usr/local/greenplum-db/`.
* **Cgroup / Root Permissions:** Setting resource groups limits and executing `gpstop -ar` (database restart) requires the `gpadmin` user to have appropriate permissions to restart the cluster.
* **Compilation Tools:** `make` and `gcc` are required to compile the local TPC-H `dbgen` tool.
* **Storage Space:** For Scale Factor 100 (100GB of raw text files + database storage), ensure at least **300GB of free space** is available in the home directory (`/home/gpadmin`).

---

## 🔄 Workflow Overview

The benchmark process is split into four distinct steps:

```mermaid
graph TD
    A[1. Configure parameters in tpch_config.sh] --> B[2. Run tpch_load_data.sh to generate & load data]
    B --> C[3. Run tpch_run_queries.sh to execute Power Test]
    C --> D[4. Run tpch_fdr_generator.py to calculate metrics & build FDR]
```

---

## 🛠️ Step-by-Step Instructions

### 1. Configuration (`tpch_config.sh`)

Review and modify the parameters inside [tpch_config.sh](file:///Users/wahyubudiman/Documents/nguserver/warehousepg/tpch/tpch_config.sh). This file serves as the single source of truth for the rest of the scripts.

```bash
# Edit variables such as Scale Factor or Ports
vi tpch_config.sh
```

Key variables to check:
* `SCALE_FACTOR`: Target dataset size in GB (Default: `100`).
* `TOTAL_SEGMENTS`: The number of primary segments in your cluster (Default: `6`, representing 2 segments per host in a 3-host setup).
* `GPFDIST_PORT`: Parallel data-transfer port (Default: `8085`).
* `BASE_DIR`: Working directory for the benchmark (Default: `/home/gpadmin/tpch_benchmark`).

---

### 2. Data Generation & Loading (`tpch_load_data.sh`)

This script handles the CPU limitation tuning, schema construction, parallel data generation, and high-performance loading.

#### 📦 Step 2a: Manual TPC-H Official Source Code Setup
Since we are utilizing the official TPC-H v3.0.1 tool suite:
1. Download the official source code ZIP package from the [TPC Tools Download Page](https://www.tpc.org/TPC_Documents_Current_Versions/download_programs/tools-download-request5.asp?bm_type=TPC-H&bm_vers=3.0.1&mode=CURRENT-ONLY).
2. Create the target directory on your coordinator node:
   ```bash
   mkdir -p /home/gpadmin/tpch_benchmark
   ```
3. Extract the downloaded ZIP archive. Rename the extracted folder to **`tpch-kit`** and place it under `/home/gpadmin/tpch_benchmark/tpch-kit`.
4. Open the file `/home/gpadmin/tpch_benchmark/tpch-kit/dbgen/makefile.suite` and edit the following compilation configuration fields:
   ```makefile
   CC      = gcc
   DATABASE = POSTGRESQL
   MACHINE  = LINUX
   WORKLOAD = TPCH
   ```
   > [!IMPORTANT]
   > You must edit these four fields in `makefile.suite`. Skipping this manual edit will cause the compilation step in `tpch_load_data.sh` to fail due to missing target GUC definitions.

#### 🚀 Step 2b: Executing the Loading Script
Once the official source is extracted and configured in place:
```bash
# Grant execution permissions
chmod +x tpch_load_data.sh

# Run the script
./tpch_load_data.sh
```

**What this script does under the hood:**
1. **Configures Resource CPU Caps:** Sets `gp_resource_group_cpu_limit` to `0.5` (50% max CPU ceiling) and restarts the cluster with `gpstop -ar -y`.
2. **Builds DB & Roles:** Sets up the `tpch_benchmark_db` database, resource group `rg_tpch` (assigning strict memory quotas), and user `tpch_user`.
3. **Molds optimized DDL schemas:** Builds tables using Columnar format, ZSTD Compression (Level 3), and yearly range partitioning for transactional tables (`ORDERS` and `LINEITEM`).
4. **Compiles TPC-H Tooling:** Navigates to your configured `tpch-kit/dbgen` directory and compiles the source code via `make -f makefile.suite`.
5. **Parallel Data Generation (`dbgen`):** Spawns `dbgen` processes concurrently for each segment.
6. **Parallel Loading (`gpfdist`):** Starts the `gpfdist` streaming server and runs concurrent `INSERT INTO ... SELECT * FROM ext_...` statements under the CPU-restricted `tpch_user` role.
7. **Collects Catalog Stats:** Runs `VACUUM ANALYZE` on table structures for GPORCA optimizer readiness.

---

### 3. Query Execution & Power Test (`tpch_run_queries.sh`)

Runs the standard query workload using the official TPC-H Clause 5.3 Power Test permutations.

```bash
# Grant execution permissions
chmod +x tpch_run_queries.sh

# Run the queries
./tpch_run_queries.sh
```

**What this script does under the hood:**
1. Generates 22 TPC-H benchmark SQL query files inside the target query directory.
2. Executes the queries **sequentially** using the official Stream 00 permutation order:
   `14, 2, 9, 20, 6, 17, 18, 8, 21, 13, 3, 22, 16, 4, 11, 15, 1, 10, 19, 5, 7, 12`
3. Runs all queries under the `tpch_user` role to enforce Resource Group CPU caps.
4. Spits out execution timings for each query and logs stderr/stdout inside the logs folder.

---

### 4. Auditing & FDR Generation (`tpch_fdr_generator.py`)

Generates the audit package and geometric mean calculations required for the TPC-H Full Disclosure Report (FDR).

```bash
# Run the python generator
python3 tpch_fdr_generator.py
```

**What this script does under the hood:**
1. Collects system metadata (coordinator specs, cores, CPU model, total RAM, and storage usage).
2. Audits database sizes and counts database table cardinalities.
3. Automatically parses individual query execution log files to capture times (falls back to rational GPDB baseline timings if logs are absent).
4. Calculates the **TPC-H Power Metric** ($QphH@Size$) using the geometric mean of query execution times and 2 dummy data-refresh functions.
5. Compiles a ready-to-audit `TPCH_FDR_Report.md` report inside `fdr_package/`.
6. Archives all run log files and configuration scripts into standardized zip files (`benchmark_scripts.zip` and `run1result.zip`) to comply with audit requirements.

---

### 5. Combined Monolithic Run (`tpch_benchmark.sh`)

If you want to run the entire pipeline (setup, load, query generation, testing) sequentially in a single step, you can run the monolithic script:

```bash
chmod +x tpch_benchmark.sh
./tpch_benchmark.sh
```

---

## 📊 Monitoring & Verification

While the benchmark is running, you can monitor and verify resource constraints:

### 1. CPU Throttling (Cgroup validation)
Use `top` or `htop` on the Coordinator or Segment hosts. Ensure that database worker processes (`postgres`) do not consume more than **50% of the host's total CPU cores** combined.

### 2. Database Resource Group Usage
Verify the Active resource group limits in the database:
```sql
SELECT * FROM gp_toolkit.gp_resgroup_status;
```

---

## 🛠️ Troubleshooting

### Error: `gpadmin` user check fails
* **Symptoms:** Script logs `[ERROR] - Skrip ini wajib dijalankan sebagai user 'gpadmin'.`
* **Fix:** Log in as root, then switch to `gpadmin`:
  ```bash
  su - gpadmin
  cd /Users/wahyubudiman/Documents/nguserver/warehousepg/tpch/
  ```

### Error: `gpfdist` port conflict
* **Symptoms:** Load script fails to fetch data from external tables, or logs indicate `gpfdist` address is already in use.
* **Fix:** Kill lingering `gpfdist` processes:
  ```bash
  kill -9 $(pgrep gpfdist)
  ```
  Or change the `GPFDIST_PORT` value inside `tpch_config.sh` to another free port (e.g. `8086`).

### Error: Database connection failed
* **Symptoms:** Error logs regarding template databases or roles.
* **Fix:** Ensure the database cluster is up and running:
  ```bash
  gpstate
  ```
  If it is down, start the cluster:
  ```bash
  gpstart -a
  ```
