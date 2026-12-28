# Pixel 7 (Panther, GS201) Android 18 ACK 7.4 Kernel

This directory builds, tests, and packages the Android 18 ACK 7.4 (`7.4.0-android18-7-panther`) kernel for Google Pixel 7 (`panther`, GS201) with Rust Binder, KernelSU-Next, SUSFS, and NoMount.

## Directory Layout

- `patches/`: `26` ordered subsystem patches (`0001` to `0026`) and `series` applied on top of clean ACK 7.4 (`116161e7387044245ab0aa3345118053d9b0f69a`, merged cleanly from `android18-7.3-lts` `7.3.6` and Linux `v7.4` `87b69755cfd30f028f8f8822a7f1ea88036f7d88`) plus pinned GS201 `google-modules` donor (`0224ca015a5cb909aa479108ea2f0caf2af4f3fa`).
- `apply-patches.sh`: Verifies and applies `patches/series` with `--whitespace=error`.
- `probe.sh`: Verifies Panther device tree overlays (`a0`, `b0`, `b0_v2-ipop`), applies ACK 7.4 Kconfig options, compiles `google-modules/soc/gs`, all Google modules, `Image`, and loadable `.ko` modules.
- `pahole.sh`: Installs pinned `pahole v1.29` for BTF generation.
- `package-ci.sh` and `check_modules.py`: Strips `.ko` debug symbols, verifies uniform vermagic and cross-partition `depmod` closure, and packs `Image.lz4`, `dtb.img`, `dtbo.raw.img`, `vendor_kernel_boot.ramdisk.lz4`, `vendor_dlkm.raw.img`, and `system_dlkm.raw.img`.
- `package_yaap.py`: Local Windows/Python script to assemble and AVB-sign flashable images (`boot.img`, `vendor_kernel_boot.img`, `dtbo.img`, `vendor_dlkm.img`, `system_dlkm.img`, `vbmeta.img`, `vbmeta_system.img`).
- `yaap-pack/`: Panther partition metadata (`ko_list.txt`, `modules.load`, `modules.blocklist`, `init.insmod.panther.cfg`, `etc/build.prop`).
- `ksu/`, `susfs/`, `nomount/`: Local hardening patches and ACK 7.4 SUSFS sources.

## Patch Series Categories (`patches/series`)

1. **Kbuild and Core ACK 7.4 Hooks (`0001`-`0004`):** Kbuild integration, GS201 vendor hooks, USB/UFS/OF/mailbox compatibility, scheduler exports, and Android 17 `netbpfload` compatibility.
2. **GS201 Device Tree (`0005`):** GS201 base DTS and Panther overlay fixes for ACK 7.4.
3. **GS201 SoC Platform Drivers (`0006`-`0013`):** `vh_sched` / `pixel_em`, PCIe / IOMMU / DMA / S2MPU, CPIF modem transport, clock / cpufreq / devfreq / thermal / ACPM / EH, UFS / USB / PHY, pinctrl / bus / PMIC / input, G2D / MFC / SMFC, and PM / debug / GSA / `pixel_stat`.
4. **Google Subsystems (`0014`-`0021`):** Display / DRM / panels, Mali Valhall / `pixel_gpu`, BMS / chargers / BCL, BCM4389 Wi-Fi, AoC / ALSA / amplifiers, LWIS / BigWave, EdgeTPU / GXP / GCIP / Trusty, and touch / GPS / NFC / UWB / Bluetooth / fingerprint.
5. **Panther Power and Performance Tuning (`0022`-`0026`):** `mm` / RCU / TCP defaults, Mali GPU 30 ms idle hysteresis, `vh_sched` tapered DVFS headroom and `uclamp` filters, and CPIF / Exynos PCIe modem wake-time link-cycle optimizations, and suspend/resume log trimming.

## Applying Patches Locally

Start from a clean checkout of pinned ACK 7.4 with the donor `google-modules/` tree and `arch/arm64/configs/gs201_defconfig` present at the kernel root:

```bash
bash panther74/apply-patches.sh linux
```

To import the `26` patches as Git commits:

```bash
mapfile -t series < <(grep -Ev '^(#|$)' panther74/patches/series)
git -C linux am --whitespace=error "${series[@]/#/../panther74/patches/}"
```

## CI Verification

Push to `panther-7.4-bringup` to run `.github/workflows/panther74.yml`. CI installs stable Rust plus matched LLVM and `pahole v1.29`, verifies the Panther device tree overlay, builds `Image` and all `338` `.ko` modules, boots the kernel in QEMU `aarch64` EL2/pKVM (`QEMU_BOOT_SUCCESS`), verifies cross-partition `depmod` closure, and uploads `panther-yaap-pack`, `panther-kernel-build`, and `panther-kernel-diagnostics`.
