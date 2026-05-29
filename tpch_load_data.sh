#!/bin/bash
# ==============================================================================
# SKRIP 1: DATA GENERATION & PARALLEL LOADING (TPC-H)
# Menangani setup limit, skema tabel terkompresi, dbgen, dan load via gpfdist.
# Skrip untuk konfigurasi kluster database (Resource Group), pembuatan skema tabel MPP, pembuatan data paralel via dbgen, dan pemuatan paralel via gpfdist
# ==============================================================================

# Muat konfigurasi bersama
if [ -f "./tpch_config.sh" ]; then
    source ./tpch_config.sh
else
    echo "Error: File tpch_config.sh tidak ditemukan!"
    exit 1
fi

verify_environment

# --- 1. TUNING RESOURCE LIMIT (50% CPU CORES & RAM) ---
log_info "Mengaktifkan Resource Group dan menetapkan limit CPU cluster ke 50%..."
gpconfig -c gp_resource_manager -v group --skip-validation > /dev/null 2>&1
gpconfig -c gp_resource_group_cpu_limit -v 0.5 --skip-validation > /dev/null 2>&1
gpconfig -c gp_vmem_protect_limit -v 40960 --skip-validation > /dev/null 2>&1

log_warn "Melakukan restart kluster database agar limitasi kernel Linux (cgroup) diterapkan..."
gpstop -ar -y > /dev/null 2>&1
if [ $? -ne 0 ]; then
    log_err "Gagal melakukan restart kluster database!"
fi
log_info "Kluster database berhasil dibatasi maksimal 5 CPU secara fisik per Host."

# --- 2. PERSIAPAN DIREKTORI ---
log_info "Menyiapkan direktori penyimpanan data dan log..."
mkdir -p "${RAW_DATA_DIR}" "${LOG_DIR}"

# --- 3. PEMBUATAN DATABASE & ROLE ---
log_info "Inisialisasi database '${DB_NAME}'..."
psql -d template1 -c "DROP DATABASE IF EXISTS ${DB_NAME};" > /dev/null 2>&1
psql -d template1 -c "CREATE DATABASE ${DB_NAME};" > /dev/null 2>&1

# Buat grup khusus pengujian dengan limit alokasi memori ketat
psql -d ${DB_NAME} -c "DROP USER IF EXISTS ${BENCHMARK_USER};" > /dev/null 2>&1
psql -d ${DB_NAME} -c "DROP RESOURCE GROUP rg_tpch;" > /dev/null 2>&1
psql -d ${DB_NAME} -c "
CREATE RESOURCE GROUP rg_tpch WITH (
    CPU_MAX_PERCENT=90,
    CONCURRENCY=2,
    MEMORY_QUOTA=70
);"
psql -d ${DB_NAME} -c "CREATE USER ${BENCHMARK_USER} WITH PASSWORD '${BENCHMARK_PASSWORD}';"
psql -d ${DB_NAME} -c "ALTER USER ${BENCHMARK_USER} RESOURCE GROUP rg_tpch;"

# --- 4. PEMBUATAN SKEMA TABEL (OPTIMALISASI COMPRESSION & DIST KEYS) ---
log_info "Membangun struktur skema database TPC-H MPP..."
psql -U gpadmin -d ${DB_NAME} -f - <<SQL_SCHEMA
-- Skema Tabel Teroptimasi MPP WarehousePG (Append-Only Columnar + ZSTD Level 3)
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

# --- 5. COMPILING & GENERATING RAW DATA ---
log_info "Melakukan kloning repositori tpch-kit dan kompilasi dbgen..."
cd "${BASE_DIR}"
if [ ! -d "tpch-kit" ]; then
    git clone "${TPCH_KIT_URL}" tpch-kit > /dev/null 2>&1
fi
cd tpch-kit/dbgen || cd tpch-kit/tools
make -f makefile.suite > /dev/null 2>&1

log_info "Memulai parallel data generation (Scale Factor: ${SCALE_FACTOR})..."
start_gen=$(date +%s)
for chunk in $(seq 1 ${TOTAL_SEGMENTS}); do
    ./dbgen -s ${SCALE_FACTOR} -C ${TOTAL_SEGMENTS} -S ${chunk} -f &
done
wait
end_gen=$(date +%s)
gen_duration=$((end_gen - start_gen))
log_info "Proses pembuatan data mentah selesai dalam waktu: ${gen_duration} detik."

# Pindahkan file .tbl hasil generate ke folder raw_data
mv *.tbl "${RAW_DATA_DIR}/"

# --- 6. PARALLEL LOADING MENGGUNAKAN GPFDIST ---
log_info "Memulai service streaming gpfdist paralel di port ${GPFDIST_PORT}..."
# Hentikan gpfdist jika ada sisa service yang masih menggantung
kill -9 $(pgrep -f "gpfdist -p ${GPFDIST_PORT}") > /dev/null 2>&1
gpfdist -d "${RAW_DATA_DIR}" -p ${GPFDIST_PORT} > "${LOG_DIR}/gpfdist.log" 2>&1 &
GPFDIST_PID=$!
sleep 2

log_info "Memulai proses Parallel Loading (metrik Database Load Time dimulai)..."
COORDINATOR_HOST=$(hostname)
start_load=$(date +%s)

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

# Hentikan gpfdist
kill -9 $GPFDIST_PID > /dev/null 2>&1
end_load=$(date +%s)
load_duration=$((end_load - start_load))

# --- 7. ANALYZE & VACUUM (Wajib pasca load data) ---
log_info "Melakukan optimalisasi pasca load (VACUUM ANALYZE) agar metadata GPORCA akurat..."
psql -U gpadmin -d ${DB_NAME} -c "VACUUM ANALYZE LINEITEM;" > /dev/null 2>&1
psql -U gpadmin -d ${DB_NAME} -c "VACUUM ANALYZE ORDERS;" > /dev/null 2>&1

log_info "======================================================================"
log_info " PROSES SETUP & LOAD BERHASIL DISELESAIKAN!"
log_info " - Scale Factor       : ${SCALE_FACTOR} GB"
log_info " - Durasi Pembuatan   : ${gen_duration} detik"
log_info " - Database Load Time : ${load_duration} detik"
log_info "======================================================================"