#!/usr/bin/env bash
# ==============================================================================
#  Rakit zip rilis OrangeFox (format resmi, sama seperti hasil workflow GitHub)
#  dari recovery.img yang sudah jadi:
#    recovery.img + installer META-INF (update-binary/updater-script) + magiskboot
#    + INSTALL.txt + sdcard/Fox (Magisk.zip, uninstall.zip, fox.bashrc)
#    + META-INF/debug (fox_build_vars.txt, default.prop) -> ditandatangani zipsigner.
#
#  Langkahnya meniru do_create_update_zip() di vendor/recovery/OrangeFox_A12.sh,
#  memakai file dari source OrangeFox yang sudah di-sync di server.
#
#  Pakai:
#    bash ofox_zip_rilis.sh <recovery.img> <source_fox> <folder_hasil> [Default|HyperOS] [nomor_patch] [prop.default]
#  Baris terakhir keluaran: ZIP_RILIS=<path zip>
# ==============================================================================
set -u

IMG="${1:-}"; SRC="${2:-}"; OUTDIR="${3:-}"
VARIANT="${4:-Default}"; PATCH="${5:-}"; PROP="${6:-}"
DEVICE="ingres"

die()  { printf '\033[1;31m[X] %s\033[0m\n' "$*" >&2; exit 1; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*" >&2; }

[ -n "$IMG" ] && [ -n "$SRC" ] && [ -n "$OUTDIR" ] || die "Pakai: $0 <recovery.img> <source_fox> <folder_hasil> [varian] [patch] [prop.default]"
[ -f "$IMG" ] || die "recovery.img tidak ditemukan: $IMG"
FOXV="$SRC/vendor/recovery"
DT="$SRC/device/xiaomi/$DEVICE"
[ -d "$FOXV/installer/META-INF" ] || die "vendor/recovery OrangeFox tidak ada di $SRC (source belum di-sync?)"
mkdir -p "$OUTDIR" || die "Tidak bisa membuat $OUTDIR"
IMG=$(readlink -f "$IMG"); OUTDIR=$(readlink -f "$OUTDIR")
export LC_ALL=C

# ---- versi: FOX_INTERNAL_RELEASE dari script OrangeFox di source (mis. R12.0)
REL=$(grep -h -m1 -oE '^export FOX_INTERNAL_RELEASE=[^ ;#]+' "$FOXV"/OrangeFox*.sh 2>/dev/null | head -n1 | cut -d= -f2 | tr -d '"')
[ -n "$REL" ] || REL="R12.0"
FOX_BUILD="$REL"; [ -n "$PATCH" ] && FOX_BUILD="${FOX_BUILD}_$PATCH"
NAME="OrangeFox-${FOX_BUILD}_${VARIANT}-Unofficial-${DEVICE}"
ZIP="$OUTDIR/$NAME.zip"

# ---- variabel FOX_/OF_ dari vendorsetup.sh device tree (sama seperti saat build)
VARS=$(FOX_BUILD_DEVICE="$DEVICE" FOX_VARIANT="$VARIANT" FOX_MAINTAINER_PATCH_VERSION="$PATCH" \
  FOX_INTERNAL_RELEASE="$REL" bash -c '
    [ -f "$1" ] && . "$1" "$2" >/dev/null 2>&1
    export FOX_DEVICE="$2" FOX_BUILD_TYPE=Unofficial FOX_VARIANT FOX_MAINTAINER_PATCH_VERSION FOX_INTERNAL_RELEASE
    export FOX_MANIFEST_VER="$3" FOX_OUT="$4" FOX_OUT_NAME="$5"
    export FOX_BUILD_DEBUG_MESSAGES="${FOX_BUILD_DEBUG_MESSAGES:-0}" OF_USE_MAGISKBOOT=1 OF_USE_MAGISKBOOT_FOR_ALL_PATCHES=1
    if [ "$FOX_VARIANT" = Default ]; then export FOX_VANILLA_BUILD=1; else export FOX_VANILLA_BUILD=0; fi
    [ -n "${FOX_SETTINGS_ROOT_DIRECTORY:-}" ] && [ -z "${FOX_MISCELLANEOUS_ROOT_DIRECTORY:-}" ] \
      && export FOX_MISCELLANEOUS_ROOT_DIRECTORY="$FOX_SETTINGS_ROOT_DIRECTORY"
    echo "__TARGET_DEVICE_ALT=\"${TARGET_DEVICE_ALT:-}\""
    export -p | sed -n "s/^declare -x //p" | grep -E "FOX_|OF_" \
      | grep -vE "FOX_BUILD_LOG_FILE|FOX_BUILD_DEVICE|FOX_LOCAL_CALLBACK_SCRIPT|FOX_USE_SPECIFIC_MAGISK_ZIP|FOX_MANIFEST_ROOT|FOX_PORTS_TMP|FOX_RAMDISK|FOX_WORK|FOX_VENDOR|OF_MAINTAINER|OLDPWD"
  ' _ "$DT/vendorsetup.sh" "$DEVICE" "$(basename "$SRC" | sed 's/^fox_//')" \
    "$SRC/out/target/product/$DEVICE" "$NAME")
val() { printf '%s\n' "$VARS" | sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" | head -n1; }
TARGET_DEVICE_ALT=$(val __TARGET_DEVICE_ALT)
SYS_PART=$(val FOX_RECOVERY_SYSTEM_PARTITION)
VEN_PART=$(val FOX_RECOVERY_VENDOR_PARTITION)
MISC_DIR=$(val FOX_MISCELLANEOUS_ROOT_DIRECTORY)
SET_DIR=$(val FOX_SETTINGS_ROOT_DIRECTORY)
VAB=$(val FOX_VIRTUAL_AB_DEVICE)
DEL_AROMA=$(val FOX_DELETE_AROMAFM)
DEL_INITD=$(val FOX_DELETE_INITD_ADDON)

# ---- susun isi zip di folder kerja sementara
W=$(mktemp -d "${TMPDIR:-/tmp}/ofoxzip.XXXXXX") || die "mktemp gagal"
trap 'rm -rf "$W"' EXIT
cd "$W" || die "cd $W gagal"
mkdir -p sdcard/Fox META-INF/debug
cp -p "$FOXV/Files/INSTALL.txt" . || die "INSTALL.txt tidak ada"
cp -p "$IMG" ./recovery.img || die "Salin recovery.img gagal"
cp -pr "$FOXV/installer/." . || die "Salin installer gagal"
[ -d "$FOXV/FoxFiles" ] && cp -a "$FOXV/FoxFiles" sdcard/Fox/
mkdir -p sdcard/Fox/FoxFiles

F="$W/META-INF/com/google/android/update-binary"
[ -f "$F" ] || die "update-binary tidak ada di installer"
sed -i -e "s|^TARGET_DEVICE=.*|TARGET_DEVICE=\"$DEVICE\"|" "$F"
sed -i -e "s/RELEASE_VER/$FOX_BUILD/" "$F"
sed -i -e "s/TODAY/$(date '+%d %B %Y')/" "$F"
[ -n "$SYS_PART" ] && sed -i -e "s|^SYSTEM_PARTITION=.*|SYSTEM_PARTITION=\"$SYS_PART\"|" "$F"
[ -n "$VEN_PART" ] && sed -i -e "s|^VENDOR_PARTITION=.*|VENDOR_PARTITION=\"$VEN_PART\"|" "$F"

# A/B (ingres): magiskboot ikut di zip untuk installer
MB="$FOXV/prebuilt/arm64/magiskboot"
[ -f "$MB" ] || die "magiskboot arm64 tidak ada di $FOXV/prebuilt/arm64"
cp -pf "$MB" ./magiskboot && chmod 0755 ./magiskboot
sed -i -e "s/^FOX_AB_DEVICE=.*/FOX_AB_DEVICE=\"1\"/" "$F"
[ "$VAB" = 1 ] && sed -i -e "s/^FOX_VIRTUAL_AB_DEVICE=.*/FOX_VIRTUAL_AB_DEVICE=\"1\"/" "$F"
[ "$VARIANT" = Default ] && sed -i -e "s/^FOX_VANILLA_BUILD=.*/FOX_VANILLA_BUILD=\"1\"/" "$F"
[ -n "$MISC_DIR" ] && sed -i -e "s|^FOX_MISCELLANEOUS_ROOT_DIRECTORY=.*|FOX_MISCELLANEOUS_ROOT_DIRECTORY=\"$MISC_DIR\"|" "$F"
[ -n "$SET_DIR" ] && sed -i -e "s|^FOX_SETTINGS_ROOT_DIRECTORY=.*|FOX_SETTINGS_ROOT_DIRECTORY=\"$SET_DIR\"|" "$F"
[ "$DEL_AROMA" = 1 ] && rm -rf sdcard/Fox/FoxFiles/AromaFM
if [ -f "$FOXV/Files/Magisk.zip" ]; then
  cp -pf "$FOXV/Files/Magisk.zip" sdcard/Fox/FoxFiles/Magisk.zip
  cp -pf "$FOXV/Files/Magisk.zip" sdcard/Fox/FoxFiles/uninstall.zip
fi
[ "$DEL_INITD" = 1 ] && rm -f sdcard/Fox/FoxFiles/OF_initd*.zip
[ -n "$TARGET_DEVICE_ALT" ] && sed -i -e "s/TARGET_DEVICE_ALT=.*/TARGET_DEVICE_ALT=\"$TARGET_DEVICE_ALT\"/" "$F"

# META-INF/debug
printf '%s\n' "$VARS" | grep -v '^__' | sort > META-INF/debug/fox_build_vars.txt
[ -n "$PROP" ] && [ -f "$PROP" ] && cp -f "$PROP" META-INF/debug/default.prop

# ---- buat zip (komentar zip = INSTALL.txt, seperti OrangeFox)
rm -f "$ZIP" "$ZIP.md5"
if command -v zip >/dev/null 2>&1; then
  zip -q --exclude='*.git*' -r9 "$ZIP" . -z < "$FOXV/Files/INSTALL.txt" || die "Perintah zip gagal"
else
  python3 -I - "$ZIP" "$W" "$FOXV/Files/INSTALL.txt" <<'PY' || die "Membuat zip (python) gagal"
import fnmatch, os, sys, zipfile
out, root, comment = sys.argv[1:4]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for dp, dns, fns in os.walk(root):
        dns.sort()
        for fn in sorted(fns):
            full = os.path.join(dp, fn)
            rel = os.path.relpath(full, root)
            if fnmatch.fnmatch(rel, "*.git*"):
                continue
            z.write(full, rel)
    with open(comment, "rb") as c:
        z.comment = c.read()
PY
fi
cd - >/dev/null 2>&1

# ---- tanda tangan (zipsigner-3.0.jar dari vendor/recovery, butuh java)
JAVA=""
for j in "${FOX_JAVA8_PATH:-}" "$(command -v java 2>/dev/null)" "$SRC"/prebuilts/jdk/jdk*/linux-x86/bin/java; do
  [ -n "$j" ] && [ -x "$j" ] && "$j" -version >/dev/null 2>&1 && { JAVA="$j"; break; }
done
SIGNER="$FOXV/signature/zipsigner-3.0.jar"
if [ -n "$JAVA" ] && [ -f "$SIGNER" ]; then
  if "$JAVA" -jar "$SIGNER" "$ZIP" "$ZIP.signed" >/dev/null 2>&1 && [ -s "$ZIP.signed" ]; then
    mv -f "$ZIP.signed" "$ZIP"; echo "Zip ditandatangani (zipsigner, java: $JAVA)"
  else
    rm -f "$ZIP.signed"; warn "Tanda tangan zip gagal, zip tetap bisa di-flash (tanpa tanda tangan)"
  fi
else
  warn "java/zipsigner tidak ditemukan, zip tidak ditandatangani"
fi

( cd "$OUTDIR" && md5sum "$(basename "$ZIP")" > "$(basename "$ZIP").md5" )
echo "Zip rilis: $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "ZIP_RILIS=$ZIP"
