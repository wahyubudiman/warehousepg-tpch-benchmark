#!/bin/bash
# ==============================================================================
# KONFIGURASI BERSAMA BENCHMARK TPC-H (3-Host Cluster)
# Simpan file ini di direktori kerja gpadmin Anda
# Berkas konfigurasi bersama yang menyimpan variabel lingkungan, direktori, dan kredensial database agar kedua skrip utama tetap sinkron
# ==============================================================================

# --- KREDENSIAL DATABASE & ROLE ---
DB_NAME="tpch_benchmark_db"
BENCHMARK_USER="tpch_user"
BENCHMARK_PASSWORD="TpchUserSecure2026!"

# --- SPESIFIKASI SKALA & KONFIGURASI CLUSTER ---
SCALE_FACTOR=100         # Skala data 100GB (Sangat cocok untuk RAM 192GB)
TOTAL_SEGMENTS=6         # Total Primary Segments aktif di 3 Host (2 per Host)
GPFDIST_PORT=8085        # Port server transfer data paralel

# --- DIREKTORI KERJA ---
BASE_DIR="/home/gpadmin/tpch_benchmark"
RAW_DATA_DIR="${BASE_DIR}/raw_data"
QUERY_DIR="${BASE_DIR}/queries"
LOG_DIR="${BASE_DIR}/logs"

# --- REPOSITORI KIT TPC-H ---
TPCH_KIT_URL="https://github.com/gregrahn/tpch-kit.git"

# --- REPRESENTASI WARNA OUTPUT ---
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# --- FUNGSI LOGGER ---
log_info() {
    echo -e "${GREEN}[INFO] \$(date '+%Y-%m-%d %H:%M:%S') - \$1${NC}"
}

log_warn() {
    echo -e "${YELLOW}[WARN] \$(date '+%Y-%m-%d %H:%M:%S') - \$1${NC}"
}

log_err() {
    echo -e "${RED}[ERROR] \$(date '+%Y-%m-%d %H:%M:%S') - \$1${NC}"
    exit 1
}

# --- VERIFIKASI AWAL ---
verify_environment() {
    if [ "$USER" != "gpadmin" ]; then
        log_err "Skrip ini wajib dijalankan sebagai user 'gpadmin'."
    fi

    # Memuat env WarehousePG / Greenplum
    if [ -f "/usr/local/warehousepg/greenplum_path.sh" ]; then
        source /usr/local/warehousepg/greenplum_path.sh
    elif [ -f "/usr/local/greenplum-db/greenplum_path.sh" ]; then
        source /usr/local/greenplum-db/greenplum_path.sh
    else
        log_warn "greenplum_path.sh tidak ditemukan. Mengasumsikan environment database sudah siap secara global."
    fi
}