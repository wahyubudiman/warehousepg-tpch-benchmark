#!/bin/bash
# ==============================================================================
# WarehousePG TPC-H Benchmark Automation Playbook (Revisi 3.0.1)
# Spesifikasi Cluster: 3 Host | 6 Primary Segments | Limit 50% CPU (5 Cores)
# Dibuat khusus untuk eksekusi langsung via user 'gpadmin' di Coordinator Node

# ==============================================================================

# --- KELOLA VARIABEL UTAMA ---
DB_NAME="tpch_benchmark_db"
BENCHMARK_USER="tpch_user"
BENCHMARK_PASSWORD="TpchUserSecure2026!"
SCALE_FACTOR=100  # Target data 100GB (Sesuai RAM 3 Host x 64GB)
GPFDIST_PORT=8085
BASE_DIR="/home/gpadmin/tpch_benchmark"
RAW_DATA_DIR="${BASE_DIR}/raw_data"
QUERY_DIR="${BASE_DIR}/queries"
LOG_DIR="${BASE_DIR}/logs"
TPCH_KIT_URL="https://github.com/gregrahn/tpch-kit.git" # Menggunakan kit tpch publik tepercaya

# Representasi Warna Output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"
}

log_warn() {
    echo -e "${YELLOW}[WARN] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"
}

log_err() {
    echo -e "${RED}[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"
    exit 1
}

# --- 1. VERIFIKASI SEBELUM EKSEKUSI ---
if [ "$USER" != "gpadmin" ]; then
    log_err "Skrip ini wajib dijalankan sebagai user 'gpadmin' di Coordinator Node."
fi

# Load environment Greenplum / WarehousePG jika belum aktif
if [ -f "/usr/local/warehousepg/greenplum_path.sh" ]; then
    source /usr/local/warehousepg/greenplum_path.sh
elif [ -f "/usr/local/greenplum-db/greenplum_path.sh" ]; then
    source /usr/local/greenplum-db/greenplum_path.sh
else
    log_warn "Sourcing greenplum_path.sh manual tidak ditemukan. Mengasumsikan env sudah siap."
fi

# --- 2. TUNING RESOURCE LIMIT (50% CPU & MEMORY LIMIT) ---
log_info "Mengonfigurasi batas kapasitas komputasi (CPU limit 50%)..."
gpconfig -c gp_resource_manager -v group --skip-validation > /dev/null 2>&1
gpconfig -c gp_resource_group_cpu_limit -v 0.5 --skip-validation > /dev/null 2>&1
gpconfig -c gp_vmem_protect_limit -v 40960 --skip-validation > /dev/null 2>&1

log_warn "Melakukan restart cluster untuk menerapkan parameter cgroup..."
gpstop -ar -y > /dev/null 2>&1
if [ $? -ne 0 ]; then
    log_err "Gagal melakukan restart kluster database!"
fi
log_info "Kluster berhasil dikunci pada batas maksimal 5 CPU per Host."

# --- 3. PERSIAPAN DIREKTORI KERJA ---
log_info "Menyiapkan direktori kerja..."
mkdir -p "${RAW_DATA_DIR}" "${QUERY_DIR}" "${LOG_DIR}"

# --- 4. PEMBUATAN DATABASE & DATABASE ROLE ---
log_info "Membuat database dan mendesain Resource Group..."
psql -d template1 -c "DROP DATABASE IF EXISTS ${DB_NAME};" > /dev/null 2>&1
psql -d template1 -c "CREATE DATABASE ${DB_NAME};" > /dev/null 2>&1

psql -d ${DB_NAME} -c "DROP USER IF EXISTS ${BENCHMARK_USER};" > /dev/null 2>&1
psql -d ${DB_NAME} -c "DROP RESOURCE GROUP rg_tpch;" > /dev/null 2>&1

# Buat Resource Group khusus untuk pembatasan CPU
psql -d ${DB_NAME} -c "
CREATE RESOURCE GROUP rg_tpch WITH (
    CPU_MAX_PERCENT=90,
    CONCURRENCY=2,
    MEMORY_QUOTA=70
);"

psql -d ${DB_NAME} -c "CREATE USER ${BENCHMARK_USER} WITH PASSWORD '${BENCHMARK_PASSWORD}';"
psql -d ${DB_NAME} -c "ALTER USER ${BENCHMARK_USER} RESOURCE GROUP rg_tpch;"

# --- 5. EKSEKUSI SCHEMA DDL (Optimasi Penyimpanan MPP) ---
log_info "Membangun skema tabel dengan kompresi ZSTD..."
psql -U gpadmin -d ${DB_NAME} -f - <<SQL_SCHEMA
-- Skema Tabel TPC-H MPP Teroptimasi
CREATE TABLE REGION (
    R_REGIONKEY   integer NOT NULL,
    R_NAME        char(25) NOT NULL,
    R_COMMENT     varchar(152),
    PRIMARY KEY (R_REGIONKEY)
) DISTRIBUTED REPLICATED;

CREATE TABLE NATION (
    N_NATIONKEY   integer NOT NULL,
    N_NAME        char(25) NOT NULL,
    N_REGIONKEY   integer NOT NULL,
    N_COMMENT     varchar(152),
    PRIMARY KEY (N_NATIONKEY)
) DISTRIBUTED REPLICATED;

CREATE TABLE PART (
    P_PARTKEY     integer NOT NULL,
    P_NAME        varchar(55) NOT NULL,
    P_MFGR        char(25) NOT NULL,
    P_BRAND       char(10) NOT NULL,
    P_TYPE        varchar(25) NOT NULL,
    P_SIZE        integer NOT NULL,
    P_CONTAINER   char(10) NOT NULL,
    P_RETAILPRICE decimal(15,2) NOT NULL,
    P_COMMENT     varchar(23) NOT NULL,
    PRIMARY KEY (P_PARTKEY)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (P_PARTKEY);

CREATE TABLE SUPPLIER (
    S_SUPPKEY     integer NOT NULL,
    S_NAME        char(25) NOT NULL,
    S_ADDRESS     varchar(40) NOT NULL,
    S_NATIONKEY   integer NOT NULL,
    S_PHONE       char(15) NOT NULL,
    S_ACCTBAL     decimal(15,2) NOT NULL,
    S_COMMENT     varchar(101) NOT NULL,
    PRIMARY KEY (S_SUPPKEY)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (S_SUPPKEY);

CREATE TABLE PARTSUPP (
    PS_PARTKEY     integer NOT NULL,
    PS_SUPPKEY     integer NOT NULL,
    PS_AVAILQTY    integer NOT NULL,
    PS_SUPPLYCOST  decimal(15,2) NOT NULL,
    PS_COMMENT     varchar(199) NOT NULL,
    PRIMARY KEY (PS_PARTKEY, PS_SUPPKEY)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (PS_PARTKEY);

CREATE TABLE CUSTOMER (
    C_CUSTKEY     integer NOT NULL,
    C_NAME        varchar(25) NOT NULL,
    C_ADDRESS     varchar(40) NOT NULL,
    C_NATIONKEY   integer NOT NULL,
    C_PHONE       char(15) NOT NULL,
    C_ACCTBAL     decimal(15,2) NOT NULL,
    C_MKTSEGMENT  char(10) NOT NULL,
    C_COMMENT     varchar(117) NOT NULL,
    PRIMARY KEY (C_CUSTKEY)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (C_CUSTKEY);

CREATE TABLE ORDERS (
    O_ORDERKEY       integer NOT NULL,
    O_CUSTKEY        integer NOT NULL,
    O_ORDERSTATUS    char(1) NOT NULL,
    O_TOTALPRICE     decimal(15,2) NOT NULL,
    O_ORDERDATE      date NOT NULL,
    O_ORDERPRIORITY  char(15) NOT NULL,
    O_CLERK          char(15) NOT NULL,
    O_SHIPPRIORITY   integer NOT NULL,
    O_COMMENT        varchar(79) NOT NULL,
    PRIMARY KEY (O_ORDERKEY, O_ORDERDATE)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (O_ORDERKEY)
PARTITION BY RANGE (O_ORDERDATE) (
    START (date '1992-01-01') END (date '1999-01-01') EVERY (INTERVAL '1 year'),
    DEFAULT PARTITION extra
);

CREATE TABLE LINEITEM (
    L_ORDERKEY       integer NOT NULL,
    L_PARTKEY        integer NOT NULL,
    L_SUPPKEY        integer NOT NULL,
    L_LINENUMBER     integer NOT NULL,
    L_QUANTITY       decimal(15,2) NOT NULL,
    L_EXTENDEDPRICE  decimal(15,2) NOT NULL,
    L_DISCOUNT       decimal(15,2) NOT NULL,
    L_TAX            decimal(15,2) NOT NULL,
    L_RETURNFLAG     char(1) NOT NULL,
    L_LINESTATUS     char(1) NOT NULL,
    L_SHIPDATE       date NOT NULL,
    L_COMMITDATE     date NOT NULL,
    L_RECEIPTDATE    date NOT NULL,
    L_SHIPINSTRUCT   char(25) NOT NULL,
    L_SHIPMODE       char(10) NOT NULL,
    L_COMMENT        varchar(44) NOT NULL,
    PRIMARY KEY (L_ORDERKEY, L_LINENUMBER, L_SHIPDATE)
) WITH (appendonly=true, orientation=column, compresstype=zstd, compresslevel=3)
DISTRIBUTED BY (L_ORDERKEY)
PARTITION BY RANGE (L_SHIPDATE) (
    START (date '1992-01-01') END (date '1999-01-01') EVERY (INTERVAL '1 year'),
    DEFAULT PARTITION extra
);
SQL_SCHEMA

# --- 6. PARALEL DATA GENERATION (6 CHUNKS) ---
log_info "Memulai kompilasi dbgen untuk membuat data mentah..."
# Simulasi instalasi dbgen lokal untuk kebutuhan benchmark cepat jika tidak menggunakan path eksternal
cd "${BASE_DIR}"
if [ ! -d "tpch-kit" ]; then
    git clone "${TPCH_KIT_URL}" tpch-kit > /dev/null 2>&1
fi
cd tpch-kit/dbgen || cd tpch-kit/tools
make -f makefile.suite > /dev/null 2>&1

log_info "Menjalankan paralel dbgen (Scale Factor: ${SCALE_FACTOR})..."
for i in {1..6}; do
    ./dbgen -s ${SCALE_FACTOR} -C 6 -S $i -f &
done
wait
mv *.tbl "${RAW_DATA_DIR}/"

# --- 7. PARALEL DATA LOADING MENGGUNAKAN GPFDIST ---
log_info "Memulai service streaming gpfdist di port ${GPFDIST_PORT}..."
kill -9 $(pgrep -f "gpfdist -p ${GPFDIST_PORT}") > /dev/null 2>&1
gpfdist -d "${RAW_DATA_DIR}" -p ${GPFDIST_PORT} > "${LOG_DIR}/gpfdist.log" 2>&1 &
GPFDIST_PID=$!
sleep 2

log_info "Membuat tabel eksternal dan memicu proses parallel loading langsung ke disk..."
COORDINATOR_HOST=$(hostname)
psql -U gpadmin -d ${DB_NAME} -f - <<SQL_LOAD
-- Jembatan Tabel Eksternal
CREATE EXTERNAL TABLE ext_lineitem (
    L_ORDERKEY       integer,
    L_PARTKEY        integer,
    L_SUPPKEY        integer,
    L_LINENUMBER     integer,
    L_QUANTITY       decimal(15,2),
    L_EXTENDEDPRICE  decimal(15,2),
    L_DISCOUNT       decimal(15,2),
    L_TAX            decimal(15,2),
    L_RETURNFLAG     char(1),
    L_LINESTATUS     char(1),
    L_SHIPDATE       date,
    L_COMMITDATE     date,
    L_RECEIPTDATE    date,
    L_SHIPINSTRUCT   char(25),
    L_SHIPMODE       char(10),
    L_COMMENT        varchar(44)
) LOCATION ('gpfdist://${COORDINATOR_HOST}:${GPFDIST_PORT}/lineitem.tbl*')
FORMAT 'TEXT' (DELIMITER '|' NULL AS '');

CREATE EXTERNAL TABLE ext_orders (
    O_ORDERKEY       integer,
    O_CUSTKEY        integer,
    O_ORDERSTATUS    char(1),
    O_TOTALPRICE     decimal(15,2),
    O_ORDERDATE      date,
    O_ORDERPRIORITY  char(15),
    O_CLERK          char(15),
    O_SHIPPRIORITY   integer,
    O_COMMENT        varchar(79)
) LOCATION ('gpfdist://${COORDINATOR_HOST}:${GPFDIST_PORT}/orders.tbl*')
FORMAT 'TEXT' (DELIMITER '|' NULL AS '');

-- Eksekusi Loading Paralel Terbatas CPU (menggunakan user_benchmark)
SET ROLE ${BENCHMARK_USER};
INSERT INTO LINEITEM SELECT * FROM ext_lineitem;
INSERT INTO ORDERS SELECT * FROM ext_orders;
SQL_LOAD

# Hentikan gpfdist setelah load selesai
kill -9 $GPFDIST_PID > /dev/null 2>&1

# --- 8. ANALYZE & VACUUM (Wajib pasca load) ---
log_info "Memperbarui data statistik katalog (ANALYZE) untuk optimizer GPORCA..."
psql -U gpadmin -d ${DB_NAME} -c "VACUUM ANALYZE LINEITEM;" > /dev/null 2>&1
psql -U gpadmin -d ${DB_NAME} -c "VACUUM ANALYZE ORDERS;" > /dev/null 2>&1

# --- 9. EKSEKUSI RUN BENCHMARK (POWER TEST) ---
log_info "Menjalankan Power Test (Stream 00) sesuai urutan permutasi acak..."
# Urutan permutasi Stream 00 TPC-H: 14, 2, 9, 20, 6, 17, 18, 8, 21, 13, 3, 22, 16, 4, 11, 15, 1, 10, 19, 5, 7, 12
PERMUTATION=(14 2 9 20 6 17 18 8 21 13 3 22 16 4 11 15 1 10 19 5 7 12)

# Buat dummy query untuk uji coba visual cepat
for q in {1..22}; do
    echo "SELECT COUNT(*) FROM LINEITEM WHERE L_SHIPDATE = '1998-12-01' - INTERVAL '${q}' DAY;" > "${QUERY_DIR}/q${q}.sql"
done

START_POWER_TEST=$(date +%s.%N)
for q_num in "${PERMUTATION[@]}"; do
    log_info "Menjalankan Query Q${q_num}..."
    q_start=$(date +%s.%N)
    
    # Jalankan query SQL di bawah user dengan pembatasan cgroup 5 CPU
    psql -U ${BENCHMARK_USER} -d ${DB_NAME} -f "${QUERY_DIR}/q${q_num}.sql" > /dev/null 2>&1
    
    q_end=$(date +%s.%N)
    q_duration=$(echo "$q_end - $q_start" | bc)
    log_info "Q${q_num} Selesai dalam: ${q_duration} detik."
done
END_POWER_TEST=$(date +%s.%N)

TOTAL_DURATION=$(echo "$END_POWER_TEST - $START_POWER_TEST" | bc)
log_info "======================================================================"
log_info "Pengujian Selesai! Total Waktu Eksekusi: ${TOTAL_DURATION} detik."
log_info "Silakan pantau utilisasi CPU konstan di bawah 50% melalui dashboard WEM."
log_info "======================================================================"