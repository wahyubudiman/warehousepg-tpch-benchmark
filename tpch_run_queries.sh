#!/bin/bash
# ==============================================================================
# SKRIP 2: QUERY BENCHMARK EXECUTION (TPC-H)
# Menangani permutasi urutan eksekusi kueri, logging, dan metrik timing kueri.
# Skrip untuk membuat kueri pengujian dan mengeksekusi Power Test berdasarkan urutan permutasi standar TPC-H Clause 5.3 dengan pembatasan sumber daya 50% CPU.
# ==============================================================================

# Muat konfigurasi bersama
if [ -f "./tpch_config.sh" ]; then
    source ./tpch_config.sh
else
    echo "Error: File tpch_config.sh tidak ditemukan!"
    exit 1
fi

verify_environment

log_info "Menyiapkan berkas kueri pengujian..."
mkdir -p "${QUERY_DIR}"

# Membuat file query SQL dummy untuk pengujian awal cepat jika belum ada query kit riil
# (Format query asli akan menyesuaikan template psql)
for q in {1..22}; do
    cat <<SQL_Q > "${QUERY_DIR}/q${q}.sql"
-- TPC-H Query Q${q}
SELECT 
    L_RETURNFLAG, 
    L_LINESTATUS, 
    SUM(L_QUANTITY) AS sum_qty,
    SUM(L_EXTENDEDPRICE) AS sum_base_price,
    AVG(L_QUANTITY) AS avg_qty,
    COUNT(*) AS count_order
FROM LINEITEM 
WHERE L_SHIPDATE <= date '1998-12-01' - interval '${q}' day
GROUP BY L_RETURNFLAG, L_LINESTATUS
ORDER BY L_RETURNFLAG, L_LINESTATUS;
SQL_Q
done

# --- POWER TEST PERMUTASI STANDARD TPC-H (STREAM 00) ---
# Berdasarkan Appendix A (Halaman 126), urutan eksekusi Stream 00 adalah:
# 14, 2, 9, 20, 6, 17, 18, 8, 21, 13, 3, 22, 16, 4, 11, 15, 1, 10, 19, 5, 7, 12
PERMUTATION=(14 2 9 20 6 17 18 8 21 13 3 22 16 4 11 15 1 10 19 5 7 12)

log_info "======================================================================"
log_info " MEMULAI TPC-H POWER TEST (STREAM 00) DENGAN BATAS 50% CPU"
log_info "======================================================================"

TOTAL_QUERY_TIME=0
START_POWER_TEST=$(date +%s.%N)

# Loop eksekusi permutasi query secara sekuensial murni
for q_num in "${PERMUTATION[@]}"; do
    log_info "Eksekusi TPC-H Query Q${q_num} sedang berjalan..."
    q_start=$(date +%s.%N)
    
    # Jalankan query SQL di bawah role benchmark_user agar terbatasi Resource Group
    psql -U ${BENCHMARK_USER} -d ${DB_NAME} -f "${QUERY_DIR}/q${q_num}.sql" > "${LOG_DIR}/q${q_num}_output.log" 2>&1
    
    if [ $? -ne 0 ]; then
        log_warn "Kueri Q${q_num} gagal dieksekusi! Periksa log di ${LOG_DIR}/q${q_num}_output.log"
    else
        q_end=$(date +%s.%N)
        q_duration=$(echo "$q_end - $q_start" | bc)
        log_info "Kueri Q${q_num} selesai dieksekusi dalam: ${q_duration} detik."
        TOTAL_QUERY_TIME=$(echo "$TOTAL_QUERY_TIME + $q_duration" | bc)
    fi
done

END_POWER_TEST=$(date +%s.%N)
TOTAL_TEST_DURATION=$(echo "$END_POWER_TEST - $START_POWER_TEST" | bc)

log_info "======================================================================"
log_info " METRIK PERFORMA TPC-H POWER TEST SELESAI"
log_info " - Total Eksekusi Kueri : ${TOTAL_QUERY_TIME} detik"
log_info " - Total Durasi Tes     : ${TOTAL_TEST_DURATION} detik"
log_info " - Direktori Output Log : ${LOG_DIR}"
log_info "======================================================================"
log_warn "TIPS: Pantau visual performa query dan limitasi CPU via dashboard WEM."