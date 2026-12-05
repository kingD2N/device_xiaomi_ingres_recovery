#!/system/bin/sh
#
# Suhu CPU untuk OrangeFox/TWRP ingres, untuk kernel 5.10 maupun 6.6.
# Nomor thermal_zone berbeda per kernel (5.10: zone50), jadi zona dicari dari namanya.
# Hasil (milli-derajat C) ditulis ke /dev/ingres_cpu_temp, file yang dibaca recovery
# (TW_CUSTOM_CPU_TEMP_PATH). Urutan: cpu_therm (termistor SoC, paling mewakili), kalau
# tidak ada rata-rata sensor inti cpu-*-* (tsens).
#
OUT=/dev/ingres_cpu_temp
echo 0 > "$OUT"

cari_zona() {
    CPU_THERM=""
    INTI=""
    for z in /sys/class/thermal/thermal_zone*; do
        t=$(cat "$z/type" 2>/dev/null)
        case "$t" in
            cpu_therm) CPU_THERM="$z/temp" ;;
            cpu-[0-9]-[0-9]*) INTI="$INTI $z/temp" ;;
        esac
    done
}

cari_zona
n=0
while true; do
    # zona cpu_therm (driver adc-tm) bisa muncul belakangan: cari ulang tiap ~30 detik
    if [ -z "$CPU_THERM" ] && [ $((n % 10)) -eq 0 ]; then cari_zona; fi
    n=$((n + 1))
    v=""
    if [ -n "$CPU_THERM" ]; then
        v=$(cat "$CPU_THERM" 2>/dev/null)
    fi
    if [ -z "$v" ] && [ -n "$INTI" ]; then
        jumlah=0; cacah=0
        for f in $INTI; do
            x=$(cat "$f" 2>/dev/null) || continue
            [ -n "$x" ] || continue
            jumlah=$((jumlah + x)); cacah=$((cacah + 1))
        done
        [ "$cacah" -gt 0 ] && v=$((jumlah / cacah))
    fi
    [ -n "$v" ] && echo "$v" > "$OUT"
    sleep 3
done
