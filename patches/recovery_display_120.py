#!/usr/bin/env python3
# Tampilan 120 untuk recovery ingres (TWRP dan OrangeFox) -- tahap 1.
#
#  1. GUI 120 FPS: gui/objects.hpp punya "#define TW_FRAMERATE 30" sebagai nilai bawaan.
#     Setelan TW_FRAMERATE di BoardConfig.mk TIDAK pernah dibaca source TWRP 12.1 maupun
#     OrangeFox fox_12.1, jadi recovery selalu jalan 30 FPS. Nilai bawaan diganti 120.
#  2. Catat semua mode panel (resolusi @ Hz) ke recovery.log saat layar diinisialisasi,
#     supaya kelihatan apakah panel ingres jalan di 60 Hz atau 120 Hz di recovery.
#     Cek di recovery:  grep ingres-120 /tmp/recovery.log
#     Mode layar BELUM diubah (masih mode "preferred" bawaan panel) -- itu tahap 2.
#
# Usage: python3 recovery_display_120.py <path ke bootable/recovery>
# Aman dijalankan berulang; kalau pola tidak ketemu, bagian itu dilewati dengan peringatan.

import sys

MARK = "[ingres-120]"


def warn(msg):
    print(f"::warning::recovery_display_120: {msg}")


def patch(path, old, new, what):
    try:
        with open(path) as f:
            src = f.read()
    except OSError as e:
        warn(f"{what}: tidak bisa baca {path}: {e}")
        return False
    if MARK in src:
        print(f"recovery_display_120: {what}: sudah terpasang")
        return True
    if src.count(old) != 1:
        warn(f"{what}: pola tidak ketemu di {path}, dilewati")
        return False
    with open(path, "w") as f:
        f.write(src.replace(old, new))
    print(f"recovery_display_120: {what}: terpasang")
    return True


FPS_OLD = "#define TW_FRAMERATE 30\n"
FPS_NEW = f"#define TW_FRAMERATE 120 // {MARK} layar ingres 120 Hz (bawaan TWRP 30)\n"

MODE_OLD = """    *mode_index = 0;
    for (int modes = 0; modes < main_monitor_connector->count_modes; modes++) {
        if (main_monitor_connector->modes[modes].type &
                DRM_MODE_TYPE_PREFERRED) {
            *mode_index = modes;
            break;
        }
    }
"""
MODE_NEW = MODE_OLD + f"""
    // {MARK} catat semua mode panel ke recovery.log (cek: grep ingres-120 /tmp/recovery.log)
    for (int m = 0; m < main_monitor_connector->count_modes; m++) {{
        const drmModeModeInfo* mi = &main_monitor_connector->modes[m];
        printf("I:{MARK} mode %d: %ux%u @ %u Hz%s%s\\n", m,
               (unsigned)mi->hdisplay, (unsigned)mi->vdisplay, (unsigned)mi->vrefresh,
               (mi->type & DRM_MODE_TYPE_PREFERRED) ? " (preferred)" : "",
               m == (int)*mode_index ? " <- dipakai recovery" : "");
    }}
"""


def main():
    if len(sys.argv) != 2:
        print("usage: recovery_display_120.py <bootable/recovery>")
        return 1
    rec = sys.argv[1].rstrip("/")
    fps = patch(rec + "/gui/objects.hpp", FPS_OLD, FPS_NEW, "GUI 120 FPS")
    log = patch(rec + "/minuitwrp/graphics_drm.cpp", MODE_OLD, MODE_NEW, "catat mode panel")
    print("recovery_display_120: " + ("GUI 120 FPS" if fps else "GUI tetap 30 FPS")
          + " | " + ("mode panel dicatat" if log else "mode panel tidak dicatat"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
