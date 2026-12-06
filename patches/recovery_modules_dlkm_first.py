#!/usr/bin/env python3
"""Pemuat modul recovery: coba /vendor_dlkm dulu, /vendor hanya kalau modul masih kurang.

Masalah di ROM kernel 6.6: modul touch bawaan recovery (vendor/lib/modules/1.1) dibuat
untuk 5.10, jadi gagal dimuat dan pemuat lanjut ke modul ROM. Pemuat asli me-mount
partisi /vendor ROM DI ATAS /vendor milik ramdisk recovery, baru kemudian /vendor_dlkm.
Selama /vendor ROM terpasang, init menjalankan HAL getar (vibratorfeature dari
/vendor/bin/hw, HAL qcom dengan LD_LIBRARY_PATH /vendor/lib64) dari ROM, bukan dari
recovery. Akibatnya:
  - getar kadang ada kadang hilang (tergantung siapa yang menang balapan waktu boot)
  - "Gagal melepas '/vendor' (Device or resource busy)" karena HAL ROM masih memakainya
Di ROM 6.6 modul touch ada di /vendor_dlkm, jadi /vendor tidak perlu di-mount sama sekali.
Di ROM 5.10 modul ramdisk sudah termuat lebih dulu, bagian ini tidak dijalankan.

Pemakaian: recovery_modules_dlkm_first.py <bootable/recovery>
Aman dijalankan berulang (penanda [ingres-dlkm]).
"""
import os
import sys

MARK = "[ingres-dlkm]"

OLD = """	if (ven) {
		LOGINFO("Checking mounted /vendor\\n");
		ven->Mount(true);
	}
	if (ven_dlkm) {
		LOGINFO("Checking mounted /vendor_dlkm\\n");
		ven_dlkm->Mount(true);
	}

	for (auto&& module_dir:vendor_module_dirs) {
		modules_loaded += Try_And_Load_Modules(module_dir, true);
		if (modules_loaded >= expected_module_count) goto exit;
	}

	modules_loaded += Try_And_Load_Modules(vendor_dlkm_base_dir, true);
	if (modules_loaded >= expected_module_count) goto exit;
"""

NEW = """	// [ingres-dlkm] /vendor_dlkm dulu. /vendor ROM hanya di-mount kalau modul masih kurang,
	// supaya HAL recovery (getar dll.) tidak terjalankan dari /vendor ROM dan /vendor
	// tidak tertahan "busy" saat dilepas.
	if (ven_dlkm) {
		LOGINFO("Checking mounted /vendor_dlkm\\n");
		ven_dlkm->Mount(true);
		modules_loaded += Try_And_Load_Modules(vendor_dlkm_base_dir, true);
		if (modules_loaded >= expected_module_count) goto exit;
	}

	if (ven) {
		LOGINFO("Checking mounted /vendor\\n");
		ven->Mount(true);
	}

	for (auto&& module_dir:vendor_module_dirs) {
		modules_loaded += Try_And_Load_Modules(module_dir, true);
		if (modules_loaded >= expected_module_count) goto exit;
	}

	if (!ven_dlkm) {
		modules_loaded += Try_And_Load_Modules(vendor_dlkm_base_dir, true);
		if (modules_loaded >= expected_module_count) goto exit;
	}
"""


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    p = os.path.join(sys.argv[1], "kernel_module_loader.cpp")
    if not os.path.isfile(p):
        print(f"recovery_modules_dlkm_first: {p} tidak ada - dilewati")
        return
    s = open(p, encoding="utf-8").read()
    if MARK in s:
        print("recovery_modules_dlkm_first: vendor_dlkm dulu: sudah terpasang")
        return
    if s.count(OLD) != 1:
        print("recovery_modules_dlkm_first: pola pemuat modul tidak ketemu - dilewati (source berubah)")
        return
    open(p, "w", encoding="utf-8").write(s.replace(OLD, NEW))
    print("recovery_modules_dlkm_first: vendor_dlkm dulu: terpasang")


if __name__ == "__main__":
    main()
