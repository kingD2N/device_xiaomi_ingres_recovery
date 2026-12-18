#!/usr/bin/env bash
# ==============================================================================
#  Build OrangeFox Recovery untuk ingres (POCO F4 GT) di server sendiri,
#  lalu upload hasilnya (recovery.img + zip OrangeFox + log) ke GoFile.
#
#  Isi sama dengan workflow "Recovery OFOX Build":
#  patch haptic, dukungan motor awinic, perbaikan openaes, foto maintainer, dll.
#
#  Lokasi resmi script ini: repo PUBLIC kingD2N/device_xiaomi_ingres_recovery (branch OFOX),
#  folder server/. Patch haptic ada di folder patches/ repo yang sama.
#
#  Pakai (jalankan di dalam byobu supaya aman kalau koneksi Termius putus):
#     bash build_ofox_ingres.sh                 -> MENU pilihan (manifest, branch, varian, patch)
#     bash <(curl -fsSL https://raw.githubusercontent.com/kingD2N/device_xiaomi_ingres_recovery/OFOX/server/build_ofox_ingres.sh)
#     bash build_ofox_ingres.sh fox_16.0        -> langsung build tanpa menu
#     bash build_ofox_ingres.sh fox_12.1        -> manifest fox_12.1
#  Argumen: [MANIFEST] [BRANCH_TREE] [VARIAN] [NOMOR_PATCH]
#     MANIFEST    : fox_12.1 | fox_16.0 | fox_14.1
#     BRANCH_TREE : OFOX | OFOX_New | BETA
#     VARIAN      : Default | HyperOS
#     NOMOR_PATCH : 1..10
#  Source yang sudah di-sync dipakai lagi di build berikutnya (tidak sync ulang).
#  Paksa sync ulang:  RESYNC=1 bash build_ofox_ingres.sh
#
#  Hasil akhir = zip rilis resmi OrangeFox (OrangeFox-R12.0_<patch>_<varian>-Unofficial-ingres.zip,
#  ditandatangani, sama seperti workflow GitHub) + recovery.img, disalin ke ~/ofox-ingres.
#  Zip rilis saja dari recovery.img yang sudah ada (tanpa build ulang):
#     bash build_ofox_ingres.sh zip [recovery-xxx.img] [NOMOR_PATCH]
# ==============================================================================

MODE_ZIP=0; ZIP_IMG=""; ZIP_PATCH=""
if [ "${1:-}" = zip ]; then MODE_ZIP=1; ZIP_IMG="${2:-}"; ZIP_PATCH="${3:-}"; set --; fi

MANIFEST="${1:-fox_12.1}"
TREE_BRANCH="${2:-OFOX}"
VARIANT="${3:-Default}"
PATCH_VERSION="${4:-4}"

# ------------------------------------------------------------------ Menu
# Tanpa argumen -> tampilkan menu pilihan. Tekan Enter = pilihan default (*).
pick() {
  # pick "Judul" default_index opsi1 opsi2 ... -> hasil di $PICKED
  local title="$1" def="$2" i=1 ans
  shift 2
  printf '\n\033[1;36m%s\033[0m\n' "$title" >&2
  for o in "$@"; do
    if [ "$i" = "$def" ]; then printf '  %d) %s  *\n' "$i" "$o" >&2; else printf '  %d) %s\n' "$i" "$o" >&2; fi
    i=$((i+1))
  done
  while :; do
    read -r -p "Pilih [1-$#, Enter=$def]: " ans
    [ -z "$ans" ] && ans="$def"
    if [[ "$ans" =~ ^[0-9]+$ ]] && [ "$ans" -ge 1 ] && [ "$ans" -le "$#" ]; then
      PICKED="${!ans}"; PICKED="${PICKED%% *}"; return 0
    fi
    echo "Pilihan tidak valid." >&2
  done
}

if [ $# -eq 0 ] && [ -t 0 ] && [ "$MODE_ZIP" = 0 ]; then
  printf '\033[1;32m'
  echo '=================================================='
  echo '   OrangeFox Recovery -- ingres (POCO F4 GT)'
  echo '   Build di server + upload ke GoFile  | kingD2N'
  echo '=================================================='
  printf '\033[0m'
  pick "Aksi" 1 "Build    (recovery.img + zip rilis resmi)" "Zip      (zip rilis dari recovery.img terakhir, tanpa build)"
  [ "$PICKED" = "Zip" ] && MODE_ZIP=1
fi
if [ $# -eq 0 ] && [ -t 0 ] && [ "$MODE_ZIP" = 0 ]; then
  pick "Manifest OrangeFox" 1 "fox_12.1   (Android 12, versi utama: getar + efek haptic teruji)" "fox_16.0   (Android 16)" "fox_14.1   (Android 14, eksperimental)"
  MANIFEST="$PICKED"
  pick "Branch device tree ingres" 1 "OFOX       (versi utama: haptic, foto About, dll.)" "OFOX_New   (sama dengan OFOX, untuk uji coba)" "BETA"
  TREE_BRANCH="$PICKED"
  pick "Varian" 1 "Default    (ROM custom AOSP)" "HyperOS    (ROM stock/MIUI/HyperOS)"
  VARIANT="$PICKED"
  pick "Nomor patch (akhiran versi, mis. R12.0_4)" 4 1 2 3 4 5 6 7 8 9 10
  PATCH_VERSION="$PICKED"
  pick "Source OrangeFox" 1 "Pakai source yang sudah ada (cepat)" "Sync ulang dari awal (kalau source rusak / ingin terbaru)"
  [ "$PICKED" = "Sync" ] && export RESYNC=1
  printf '\n\033[1;33mRingkasan:\033[0m %s | tree %s | %s | patch %s | %s\n' \
    "$MANIFEST" "$TREE_BRANCH" "$VARIANT" "$PATCH_VERSION" "$([ "${RESYNC:-0}" = 1 ] && echo 'sync ulang' || echo 'source lama')"
  read -r -p "Mulai build? [Y/n]: " ok
  case "$ok" in n|N|t|T) echo "Dibatalkan."; exit 0 ;; esac
fi

DEVICE_NAME="ingres"
DEVICE_PATH="device/xiaomi/ingres"
DEVICE_TREE_URL="https://github.com/kingD2N/device_xiaomi_ingres_recovery"
SYNC_URL="https://gitlab.com/OrangeFox/sync.git"
MAKEFILE_NAME="twrp_ingres"
MAINTAINER="kingD2N"

# Server dipakai bersama: pakai setengah core saja.
JOBS="${JOBS:-$(( $(nproc) / 2 ))}"
[ "$JOBS" -lt 4 ] && JOBS=4

WORK="${WORK:-$HOME/ofox-ingres}"
# Folder terminal tempat script dijalankan bisa saja sudah dihapus (mis. ~/evox);
# git gagal "Unable to read current working directory" -> selalu pindah ke WORK.
mkdir -p "$WORK" && cd "$WORK" || { echo "Tidak bisa masuk ke $WORK"; exit 1; }
SRC="$WORK/$MANIFEST"
STAMP="$(date +%Y%m%d-%H%M)"
LOG="$WORK/build-$MANIFEST-$STAMP.log"

say()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31m[X] %s\033[0m\n' "$*"; upload_log; exit 1; }

case "$MANIFEST" in
  fox_12.1) SYNC_BRANCH=12.1; RELEASES="ap2a ap1a trunk_staging"; HAPTIC_DIR=bootable_recovery ;;
  fox_14.1) SYNC_BRANCH=14.1; RELEASES="ap2a ap1a ap3a ap4a trunk_staging"; HAPTIC_DIR="" ;;
  fox_16.0) SYNC_BRANCH=16.0; RELEASES="bp2a bp1a bp3a bp4a ap2a trunk_staging"; HAPTIC_DIR=bootable_recovery16 ;;
  *) echo "MANIFEST tidak dikenal: $MANIFEST (pilih fox_16.0 / fox_14.1 / fox_12.1)"; exit 1 ;;
esac
case "$VARIANT" in Default|HyperOS) ;; *) echo "VARIAN harus Default atau HyperOS"; exit 1 ;; esac

# ------------------------------------------------------------------ GoFile
gofile_upload() {
  # $1 = file. Cetak link download. Return 1 kalau gagal.
  local f="$1" resp link
  [ -f "$f" ] || return 1
  # upload.gofile.io sering "Error selecting upload server" -> coba server regional
  local h
  for h in upload upload-ap-sgp upload-ap-hkg upload-eu-par upload-na-phx; do
    resp=$(curl -sS --retry 3 --retry-delay 10 --connect-timeout 30 -F "file=@$f" "https://$h.gofile.io/uploadfile" 2>&1)
    case "$resp" in *'"status":"ok"'*) break ;; esac
    warn "GoFile $h gagal: $(printf '%s' "$resp" | tr '\n' ' ' | head -c 160) - coba server lain"
    sleep 5
  done
  link=$(printf '%s' "$resp" | python3 -c 'import sys,json
try:
    d=json.load(sys.stdin); print(d["data"]["downloadPage"] if d.get("status")=="ok" else "")
except Exception: print("")')
  if [ -n "$link" ]; then
    printf '   %-40s -> %s\n' "$(basename "$f")" "$link"
    echo "$(basename "$f") $link" >> "$WORK/gofile-links.txt"
  else
    warn "Upload $(basename "$f") gagal: $resp"
    return 1
  fi
}
upload_log() {
  [ -f "$LOG" ] || return 0
  say "Upload log build ke GoFile (kirim link/log ini ke Claude kalau gagal)"
  gofile_upload "$LOG" || warn "Log tetap ada di server: $LOG"
}

# ------------------------------------------------------------------ Zip rilis
# Zip rilis format resmi OrangeFox (lihat server/ofox_zip_rilis.sh). Script perakit diambil dari
# device tree; kalau branch tree belum punya, diunduh dari branch OFOX.
ZIPPER_URL="https://raw.githubusercontent.com/kingD2N/device_xiaomi_ingres_recovery/OFOX/server/ofox_zip_rilis.sh"
rakit_zip_rilis() {
  # $1 = recovery.img, $2 = varian, $3 = patch, $4 = prop.default (boleh kosong). Hasil: $ZIP_RILIS
  local z="$SRC/$DEVICE_PATH/server/ofox_zip_rilis.sh" out
  if [ ! -f "$z" ]; then
    z="$WORK/bin/ofox_zip_rilis.sh"; mkdir -p "$WORK/bin"
    curl -fsSL -o "$z.new" "$ZIPPER_URL?t=$(date +%s)" && bash -n "$z.new" && mv -f "$z.new" "$z"
  fi
  [ -f "$z" ] || { warn "Script perakit zip tidak bisa diambil"; return 1; }
  out=$(bash "$z" "$1" "$SRC" "$WORK" "$2" "$3" "$4" 2>&1)
  printf '%s\n' "$out" | grep -v '^ZIP_RILIS='
  ZIP_RILIS=$(printf '%s\n' "$out" | sed -n 's/^ZIP_RILIS=//p' | tail -n1)
  [ -f "$ZIP_RILIS" ]
}

if [ "$MODE_ZIP" = 1 ]; then
  [ -n "$ZIP_IMG" ] || ZIP_IMG=$(ls -t "$WORK"/recovery-*.img 2>/dev/null | head -n1)
  [ -f "$ZIP_IMG" ] || { echo "Tidak ada recovery-*.img di $WORK. Build OrangeFox dulu."; exit 1; }
  B=$(basename "$ZIP_IMG" .img)
  M=$(printf '%s' "$B" | sed -n 's/^recovery-\(fox_[0-9.]*\)-.*/\1/p'); MANIFEST="${M:-$MANIFEST}"
  V=$(printf '%s' "$B" | sed -n 's/^recovery-fox_[0-9.]*-\([A-Za-z]*\)-.*/\1/p'); VARIANT="${V:-$VARIANT}"
  ST=$(printf '%s' "$B" | sed -n 's/.*-\([0-9]\{8\}-[0-9]\{4\}\)$/\1/p')
  SRC="$WORK/$MANIFEST"
  # nomor patch: argumen ke-3, atau dari baris judul log build yang sama
  P="$ZIP_PATCH"
  [ -n "$P" ] || P=$(head -c 8000 "$WORK/build-$MANIFEST-$ST.log" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' \
                    | sed -n 's/.*| patch \([0-9][0-9]*\) |.*/\1/p' | head -n1)
  if [ -z "$P" ]; then
    if [ -t 0 ]; then pick "Nomor patch recovery ini (akhiran versi, mis. R12.0_10)" 10 1 2 3 4 5 6 7 8 9 10; P="$PICKED"
    else P="$PATCH_VERSION"; fi
  fi
  LOG="$WORK/zip-rilis-$STAMP.log"
  exec > >(tee -a "$LOG") 2>&1
  say "Zip rilis OrangeFox dari $(basename "$ZIP_IMG") | $MANIFEST | $VARIANT | patch $P"
  [ -d "$SRC/vendor/recovery" ] || { echo "Source $SRC tidak ada (dibutuhkan file installer OrangeFox)."; exit 1; }
  ROUT="$SRC/out/target/product/$DEVICE_NAME"
  PROP=""; cmp -s "$ROUT/recovery.img" "$ZIP_IMG" && [ -f "$ROUT/recovery/root/prop.default" ] && PROP="$ROUT/recovery/root/prop.default"
  rakit_zip_rilis "$ZIP_IMG" "$VARIANT" "$P" "$PROP" || { echo "Gagal membuat zip rilis"; exit 1; }
  say "Upload zip rilis ke GoFile"
  gofile_upload "$ZIP_RILIS" || warn "Zip tetap ada di server: $ZIP_RILIS"
  say "SELESAI ✓  $(basename "$ZIP_RILIS")"
  echo "Lokasi: $ZIP_RILIS (+ .md5)"
  exit 0
fi

mkdir -p "$WORK"
exec > >(tee -a "$LOG") 2>&1
say "Build OrangeFox ingres | $MANIFEST | tree $TREE_BRANCH | $VARIANT | patch $PATCH_VERSION | -j$JOBS"
echo "Log lengkap: $LOG"
df -h "$WORK" | tail -1
free -h | head -2

# Soong (lunch/build) minta batas file terbuka >= 16000. Naikkan soft limit ke batas
# maksimal (hard); kalau hard limit server-nya sendiri kecil, berhenti sekarang dengan
# penjelasan, bukan gagal di tengah build.
ulimit -n "$(ulimit -Hn)" 2>/dev/null
NOFILE=$(ulimit -n)
echo "Batas file terbuka: $NOFILE (hard $(ulimit -Hn))"
if [ "$NOFILE" != unlimited ] && [ "$NOFILE" -lt 16000 ]; then
  warn "Batas file terbuka di sesi ini cuma $NOFILE, soong butuh >= 16000 (build pasti gagal)."
  cat <<'EOT'
Penyebab: sesi byobu/terminal ini dibuka dengan batas kecil (atur server, bukan source).
Cek:  ulimit -Hn   di sesi byobu, lalu di tab Termius baru (login SSH baru, di luar byobu).
  - Tab baru lebih besar  -> byobu lama mewarisi batas lama. Saat TIDAK ada build jalan,
    tutup byobu (byobu kill-server), login lagi, lalu build ulang.
  - Tab baru juga 1024    -> batas diatur pemilik server; minta naikkan nofile >= 16384.
EOT
  die "Batas file terbuka terlalu kecil ($NOFILE)"
fi

# ------------------------------------------------------------------ 1. Sync
# Launcher "repo" bawaan server (fork Shra1V32) memaksa cookie googlesource, jadi tanpa cookie
# repo init/sync OrangeFox gagal; di GitHub Actions launcher-nya resmi, makanya lancar. Sama
# seperti skrip build ROM: setiap "repo init" (dipanggil orangefox_sync.sh) diarahkan ke
# git-repo resmi Gerrit lewat pembungkus di $WORK/bin. Cookie tidak wajib lagi.
REPO_GIT="https://github.com/GerritCodeReview/git-repo.git"
pasang_repo_resmi() {
  local real="" bin="$WORK/bin"
  real=$(PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$bin" | paste -sd:) command -v repo 2>/dev/null)
  if [ -z "$real" ]; then
    mkdir -p "$WORK/repo-launcher"
    curl -fsSL -o "$WORK/repo-launcher/repo" https://raw.githubusercontent.com/GerritCodeReview/git-repo/main/repo \
      && chmod +x "$WORK/repo-launcher/repo" || die "Gagal mengunduh launcher repo"
    real="$WORK/repo-launcher/repo"
  fi
  mkdir -p "$bin"
  cat > "$bin/repo" <<EOR
#!/usr/bin/env bash
# dibuat build_ofox_ingres.sh: repo init selalu memakai git-repo resmi (tanpa cookie googlesource)
if [ "\${1:-}" = init ]; then
  shift
  exec "$real" init --repo-url=$REPO_GIT --repo-branch=main --no-repo-verify "\$@"
fi
exec "$real" "\$@"
EOR
  chmod +x "$bin/repo"
  case ":$PATH:" in *":$bin:"*) ;; *) export PATH="$bin:$PATH" ;; esac
  echo "repo: launcher $real, init memakai git-repo resmi Gerrit"
  # alat repo dari launcher fork yang tertinggal di source lama -> hapus, diganti saat init
  if [ -d "$SRC/.repo/repo/.git" ] && ! git -C "$SRC/.repo/repo" config remote.origin.url 2>/dev/null | grep -q GerritCodeReview; then
    rm -rf "$SRC/.repo/repo"
    echo "repo: alat repo lama (fork) di $SRC dihapus"
  fi
}

# Cookie googlesource opsional (hanya menambah kuota kalau sync kena batas 429).
# Kalau ~/.gitcookies ada tapi belum dipasang di git, pasang. Isi cookie tidak pernah ditampilkan.
cek_cookie() {
  local cf
  cf=$(git config --global --get http.cookiefile 2>/dev/null)
  cf="${cf/#\~/$HOME}"
  if [ -n "$cf" ] && [ -s "$cf" ]; then
    echo "Cookie googlesource: terpasang ($cf)"
  elif [ -s "$HOME/.gitcookies" ]; then
    git config --global http.cookiefile "$HOME/.gitcookies"
    chmod 600 "$HOME/.gitcookies" 2>/dev/null
    echo "Cookie googlesource: ~/.gitcookies dipasang ke git (http.cookiefile)"
  else
    echo "Cookie googlesource: tidak ada (tidak wajib)"
  fi
  return 0
}

if [ "${RESYNC:-0}" = "1" ] || [ ! -f "$SRC/build/envsetup.sh" ]; then
  say "1/6 Sync source OrangeFox $MANIFEST (pertama kali agak lama)"
  pasang_repo_resmi
  cek_cookie
  rm -rf "$WORK/sync"
  git clone -q "$SYNC_URL" "$WORK/sync" || die "Clone repo sync gagal"
  echo "Commit sync: $(git -C "$WORK/sync" log -1 --format='%h %cI %s')"
  ok=0
  for i in 1 2 3; do
    ( cd "$WORK/sync" && ./orangefox_sync.sh --branch "$SYNC_BRANCH" --path "$SRC" ) && true
    [ -f "$SRC/build/envsetup.sh" ] && { ok=1; break; }
    warn "Sync belum lengkap (percobaan $i/3), ulang 30 detik lagi..."
    sleep 30
  done
  if [ "$ok" != 1 ]; then
    cat <<'EOT'
Kalau di log ada "429", "RESOURCE_EXHAUSTED" atau "Quota", googlesource membatasi IP server.
Pasang cookie (sekali per akun server), lalu build lagi:
  1. Buka https://www.googlesource.com/new-password di browser, login akun Google.
  2. bash <(curl -fsSL https://raw.githubusercontent.com/kingD2N/Device_ingres_aospa/main/termius/gitcookies.sh)
EOT
    die "Sync gagal: $SRC/build/envsetup.sh tidak ada"
  fi
else
  say "1/6 Source $MANIFEST sudah ada -- sync dilewati (RESYNC=1 untuk sync ulang)"
fi

# ------------------------------------------------------------------ 2. Tree + patch
say "2/6 Device tree ingres ($TREE_BRANCH)"
if [ -d "$SRC/$DEVICE_PATH/.git" ]; then
  git -C "$SRC/$DEVICE_PATH" fetch -q origin "$TREE_BRANCH" || die "Fetch device tree gagal"
  git -C "$SRC/$DEVICE_PATH" checkout -q -B "$TREE_BRANCH" "origin/$TREE_BRANCH" || die "Checkout $TREE_BRANCH gagal"
else
  rm -rf "${SRC:?}/${DEVICE_PATH:?}"
  git clone -q -b "$TREE_BRANCH" "$DEVICE_TREE_URL" "$SRC/$DEVICE_PATH" || die "Clone device tree gagal"
fi
echo "Device tree: $(git -C "$SRC/$DEVICE_PATH" log -1 --oneline)"
# File patch ikut di device tree (folder patches/), jadi tidak perlu akses repo OFOX-PROJECT- (private).
PATCH_ROOT="$SRC/$DEVICE_PATH/patches"
[ -d "$PATCH_ROOT" ] || warn "Folder patches/ tidak ada di branch $TREE_BRANCH -- patch haptic dilewati"

# ------------------------------------------------------------------ 3. Perbaikan source
say "3/6 Perbaikan source (sama seperti workflow)"
cd "$SRC" || die "cd $SRC gagal"

if [ "$MANIFEST" != "fox_12.1" ]; then
  DM="$DEVICE_PATH/device.mk"
  if grep -q 'inherit-product, \$(SRC_TARGET_DIR)/product/gsi_keys.mk)' "$DM"; then
    sed -i 's#inherit-product, \$(SRC_TARGET_DIR)/product/gsi_keys.mk)#inherit-product-if-exists, $(SRC_TARGET_DIR)/product/developer_gsi_keys.mk)#' "$DM"
    echo "device.mk: gsi_keys.mk -> developer_gsi_keys.mk"
  fi
  if grep -q '^BOARD_API_LEVEL := ' "$DM" && ! grep -q 'ifndef RELEASE_BOARD_API_LEVEL' "$DM"; then
    sed -i 's/^BOARD_API_LEVEL := \(.*\)$/ifndef RELEASE_BOARD_API_LEVEL\nBOARD_API_LEVEL := \1\nendif/' "$DM"
    echo "device.mk: BOARD_API_LEVEL dibungkus ifndef"
  fi
fi

if [ -d external/se_omapi ] && [ ! -f external/se_omapi/.ingres_stub ]; then
  rm -rf external/se_omapi && mkdir -p external/se_omapi
  printf 'soong_namespace {\n}\n' > external/se_omapi/Android.bp
  touch external/se_omapi/.ingres_stub
  echo "Distub: external/se_omapi"
fi
rm -rf hardware/interfaces/vibrator/aidl/default/example_java_client

for f in bootable/recovery/openaes/src/oaes_lib.c bootable/recovery/openaes/src/isaac/rand.h bootable/recovery/openaes/src/isaac/rand.c; do
  if [ -f "$f" ] && ! grep -q 'Wunknown-warning-option' "$f"; then
    sed -i '1i #pragma clang diagnostic ignored "-Wunknown-warning-option"\n#pragma clang diagnostic ignored "-Wdeprecated-non-prototype"' "$f"
    echo "Dipatch: $f"
  fi
done
MK=bootable/recovery/openaes/Android.mk
if [ -f "$MK" ] && ! grep -q 'ingres-openaes-std' "$MK"; then
  sed -i 's/^\([[:space:]]*\)include \$(BUILD_\(SHARED_LIBRARY\|STATIC_LIBRARY\|EXECUTABLE\))/\1LOCAL_CONLYFLAGS += -std=gnu17 # ingres-openaes-std\n&/' "$MK"
  grep -q 'ingres-openaes-std' "$MK" && echo "Dipatch: openaes -> -std=gnu17" || warn "openaes/Android.mk: pola include tidak ketemu"
fi

# Haptic: menu Haptic feedback (patch yudharn)
HAPTIC_MENU="Getar biasa"
if [ -n "$HAPTIC_DIR" ]; then
  for P in "$PATCH_ROOT/$HAPTIC_DIR"/*.patch; do
    [ -f "$P" ] || continue
    # Source dari build sebelumnya: patch sudah ada lalu ditambah tambalan lain (thread HAL,
    # 120 FPS), jadi cek -R tidak cocok lagi. Penanda [ofox-haptics] = sudah terpasang.
    if grep -q 'ofox-haptics' bootable/recovery/minuitwrp/events.cpp 2>/dev/null; then
      echo "$(basename "$P") sudah terpasang (dari build sebelumnya)"; HAPTIC_MENU="Menu Haptic feedback"
    elif git -C bootable/recovery apply -R --check "$P" 2>/dev/null; then
      echo "$(basename "$P") sudah terpasang"; HAPTIC_MENU="Menu Haptic feedback"
    elif git -C bootable/recovery apply --check "$P" 2>/dev/null; then
      git -C bootable/recovery apply "$P" && { echo "Diterapkan: $(basename "$P")"; HAPTIC_MENU="Menu Haptic feedback"; }
    else
      warn "$(basename "$P") tidak cocok dengan bootable/recovery -- dilewati"
    fi
  done
fi

# Haptic: panggilan HAL efek (perform/compose) dipindah ke thread terpisah.
# HAL vibrator Xiaomi ingres memblok sampai getaran selesai; kalau dipanggil di thread UI,
# setiap sentuhan menunggu HAL -> touchscreen terasa lag selama vibrator aktif.
# (vibrate() biasa ditangani TW_SUPPORT_INPUT_AIDL_HAPTICS_FIX_OFF di BoardConfig.mk.)
if [ "$HAPTIC_MENU" = "Menu Haptic feedback" ]; then
  python3 - "bootable/recovery/minuitwrp/events.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
changed = []

# 1) vibrate(): AServiceManager_getService MENUNGGU (sampai beberapa detik) kalau HAL belum/tidak
#    terdaftar -> setiap sentuhan tertahan. checkService langsung kembali; kalau HAL tidak ada, lewati getar.
old = "IVibrator::fromBinder(ndk::SpAIBinder(AServiceManager_getService(haptic_pick_instance().c_str()))); // [ofox-haptics]"
new = "IVibrator::fromBinder(ndk::SpAIBinder(AServiceManager_checkService(haptic_pick_instance().c_str()))); // [ofox-haptics] [ingres-nonblock]"
if "[ingres-nonblock]" not in s and s.count(old) == 1:
    s = s.replace(old, new); changed.append("vibrate() checkService")

# 2) vibrate_effect(): perform() di thread terpisah
old = """    int32_t dur = 0;
    if (!vib->perform(static_cast<Effect>(effect), static_cast<EffectStrength>(strength), nullptr, &dur).isOk())
        return -1;
    haptic_schedule_off(vib, dur);
    return 0;"""
new = """    // [ingres-async] perform() di thread terpisah supaya UI/touch tidak menunggu HAL
    std::thread([vib, effect, strength] {
        int32_t dur = 0;
        if (vib->perform(static_cast<Effect>(effect), static_cast<EffectStrength>(strength), nullptr, &dur).isOk())
            haptic_schedule_off(vib, dur);
    }).detach();
    return 0;"""
if s.count(old) == 1:
    s = s.replace(old, new); changed.append("perform async")

# 3) haptic_compose(): compose() di thread terpisah
old = """    if (!vib->compose(comp, nullptr).isOk()) return -1;
    int total = 0;
    for (const auto& c : comp) {
        int32_t d = 0;
        if (!vib->getPrimitiveDuration(c.primitive, &d).isOk()) d = 20;
        total += c.delayMs + d;
    }
    haptic_schedule_off(vib, total);
    return 0;"""
new = """    // [ingres-async] compose() di thread terpisah supaya UI/touch tidak menunggu HAL
    std::thread([vib, comp] {
        if (!vib->compose(comp, nullptr).isOk()) return;
        int total = 0;
        for (const auto& c : comp) {
            int32_t d = 0;
            if (!vib->getPrimitiveDuration(c.primitive, &d).isOk()) d = 20;
            total += c.delayMs + d;
        }
        haptic_schedule_off(vib, total);
    }).detach();
    return 0;"""
if s.count(old) == 1:
    s = s.replace(old, new); changed.append("compose async")

if "[ingres-async]" in s and "#include <thread> // [ingres-async]" not in s:
    s = s.replace("#include <atomic> // [ofox-haptics]", "#include <atomic> // [ofox-haptics]\n#include <thread> // [ingres-async]", 1)

ok = all(m in s for m in ("[ingres-nonblock]", "[ingres-async] perform", "[ingres-async] compose"))
if changed:
    open(p, "w").write(s)
print("events.cpp anti-lag: " + (", ".join(changed) if changed else "sudah terpasang") + ("" if ok else "  [PERINGATAN: sebagian pola tidak ketemu]"))
PY
fi

# Haptic: motor awinic ingres di HAL qcom (hanya layout lama, fox_12.1)
HAPTIC_HAL="Xiaomi"
V=vendor/qcom/opensource/vibrator; F="$V/aidl/Vibrator.cpp"
if [ -f "$F" ]; then
  grep -q '"awinic_haptic"' "$F" || sed -i '0,/strcmp(name, "qti-haptics")/s//strcmp(name, "qti-haptics") \&\& strcmp(name, "awinic_haptic") \&\& strcmp(name, "aw8697_haptic")/' "$F"
  if grep -q '"awinic_haptic"' "$F"; then touch "$V/.ingres_awinic"; HAPTIC_HAL="qcom (efek) + Xiaomi"; fi
fi
echo "Haptic: $HAPTIC_MENU | HAL $HAPTIC_HAL"

# Foto maintainer di About
IMG="$DEVICE_PATH/misc/kingD2N.png"
DST="bootable/recovery/gui/theme/portrait_hdpi/images/Default/About/maintainer.png"
if [ -f "$IMG" ] && [ -f "$DST" ] && file "$IMG" | grep -q 'PNG image data, 192 x 192'; then
  cp -f "$IMG" "$DST" && echo "Foto maintainer dipasang"
fi

# Rapikan teks sambutan (bahasa Indonesia) supaya titik dua sejajar
[ -f "$DEVICE_PATH/patches/ofox_rapikan_welcome.py" ] && python3 "$DEVICE_PATH/patches/ofox_rapikan_welcome.py" bootable/recovery

# Tampilan 120: GUI 120 FPS (TW_FRAMERATE di BoardConfig tidak dibaca source fox_12.1, bawaan 30)
# + catat mode panel (Hz) ke recovery.log. Cek di recovery: grep ingres-120 /tmp/recovery.log
DISPLAY120="GUI 30 FPS"
if [ -f "$DEVICE_PATH/patches/recovery_display_120.py" ]; then
  D120_OUT=$(python3 "$DEVICE_PATH/patches/recovery_display_120.py" bootable/recovery 2>&1)
  echo "$D120_OUT"
  case "$D120_OUT" in *": GUI 120 FPS |"*) DISPLAY120="GUI 120 FPS" ;; esac
fi

# Pemuat modul: /vendor_dlkm dulu (ROM kernel 6.6). Tanpa ini /vendor ROM di-mount di atas
# /vendor recovery -> getar kadang hilang + "Gagal melepas '/vendor' (busy)".
[ -f "$DEVICE_PATH/patches/recovery_modules_dlkm_first.py" ] && python3 "$DEVICE_PATH/patches/recovery_modules_dlkm_first.py" bootable/recovery

# ------------------------------------------------------------------ 4. lunch
say "4/6 lunch"
# shellcheck disable=SC1091
source build/envsetup.sh >/dev/null
export ALLOW_MISSING_DEPENDENCIES=true
export LC_ALL=C
export OF_MAINTAINER="$MAINTAINER"
export FOX_MAINTAINER_PATCH_VERSION="$PATCH_VERSION"
export FOX_VARIANT="$VARIANT"
if [ "$VARIANT" = "Default" ]; then export FOX_VANILLA_BUILD=1; else export FOX_VANILLA_BUILD=0; fi
export OF_SCREEN_H=2400
[ -f "$SRC/$IMG" ] && export OF_MAINTAINER_AVATAR="$SRC/$IMG"
unset OUT_DIR

LUNCH_OK=0
if [ "$MANIFEST" = "fox_12.1" ] && lunch "${MAKEFILE_NAME}-eng"; then
  LUNCH_OK=1
else
  for REL in $RELEASES; do
    echo "-- lunch ${MAKEFILE_NAME}-${REL}-eng"
    if lunch "${MAKEFILE_NAME}-${REL}-eng"; then LUNCH_OK=1; break; fi
  done
  [ "$LUNCH_OK" = 1 ] || { lunch "${MAKEFILE_NAME}-eng" && LUNCH_OK=1; }
fi
[ "$LUNCH_OK" = 1 ] || die "Semua percobaan lunch gagal"

# ------------------------------------------------------------------ 5. Build
say "5/6 Build recovery (-j$JOBS)"
# zip lama di out/ dibuang supaya yang diunggah pasti hasil build ini
rm -f "$SRC/out/target/product/$DEVICE_NAME"/OrangeFox-*.zip "$SRC/out/target/product/$DEVICE_NAME"/OrangeFox-*.zip.md5
command -v zip >/dev/null 2>&1 || warn "Perintah 'zip' tidak ada di server: zip rilis dirakit ofox_zip_rilis.sh setelah build"
START=$(date +%s)
mka adbd recoveryimage -j"$JOBS"
RC=$?
echo "Lama build: $(( ($(date +%s) - START) / 60 )) menit"
[ "$RC" -eq 0 ] || die "Build GAGAL (exit $RC). Cari baris 'FAILED:' di log."

# ------------------------------------------------------------------ 6. Upload
say "6/6 Upload hasil ke GoFile"
OUT="$SRC/out/target/product/$DEVICE_NAME"
RIMG="$OUT/recovery.img"
# baris log OrangeFox berwarna ("\e[..mRecovery zip:\e[0m ...") -> buang kode warna dulu
RZIP=$(sed 's/\x1b\[[0-9;]*m//g' "$LOG" 2>/dev/null | grep -a -m1 '^Recovery zip:' | sed 's/^Recovery zip:[[:space:]]*//')
[ -f "$RZIP" ] || RZIP=$(ls -t "$OUT"/OrangeFox-*.zip 2>/dev/null | head -n1)
[ -f "$RIMG" ] || [ -f "$RZIP" ] || die "Build selesai tapi recovery.img / zip OrangeFox tidak ditemukan di $OUT"
if [ ! -f "$RZIP" ]; then
  warn "OrangeFox tidak membuat zip sendiri. Jejak di log:"
  sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -a -E 'Creating the OrangeFox zip|Running ZIP command|zip: |command not found|java-8 cannot|Skip creating recovery zip|I cannot find magiskboot' | tail -n 8
  echo "Zip rilis dirakit dari recovery.img (format sama dengan workflow GitHub)..."
  PROP=""; [ -f "$OUT/recovery/root/prop.default" ] && PROP="$OUT/recovery/root/prop.default"
  rakit_zip_rilis "$RIMG" "$VARIANT" "$PATCH_VERSION" "$PROP" && RZIP="$ZIP_RILIS" || warn "Zip rilis gagal dibuat, hanya recovery.img yang diunggah"
elif [ "$(dirname "$(readlink -f "$RZIP")")" != "$(readlink -f "$WORK")" ]; then
  cp -f "$RZIP" "$WORK/" && RZIP="$WORK/$(basename "$RZIP")"
  ( cd "$WORK" && md5sum "$(basename "$RZIP")" > "$(basename "$RZIP").md5" )
fi
: > "$WORK/gofile-links.txt"
[ -f "$RZIP" ] && gofile_upload "$RZIP"
[ -f "$RIMG" ] && { cp -f "$RIMG" "$WORK/recovery-$MANIFEST-$VARIANT-$STAMP.img"; gofile_upload "$WORK/recovery-$MANIFEST-$VARIANT-$STAMP.img"; }
upload_log
[ -f "$RZIP" ] && echo "Zip rilis: $RZIP"

say "SELESAI ✓  ($MANIFEST | $VARIANT | Haptic: $HAPTIC_MENU, HAL $HAPTIC_HAL | $DISPLAY120)"
echo "Link GoFile juga tersimpan di: $WORK/gofile-links.txt"
