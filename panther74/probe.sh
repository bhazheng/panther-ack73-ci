#!/usr/bin/env bash
set -euo pipefail
cd linux
export ARCH=arm64 LLVM=1 LOCALVERSION=""
case "$1" in
  dt)
    gs=google-modules/soc/gs
    src=$gs/arch/arm64/boot/dts/google
    compile() {
      clang -E -x assembler-with-cpp -nostdinc -undef -D__DTS__ \
        -I "$gs/include/dtc" -I scripts/dtc/include-prefixes "$src/$1" |
        dtc -@ -I dts -O dtb -i "$src" -o "$2"
    }
    compile gs201-panther-mp.dtso panther.dtbo
    test "$(fdtget -t x panther.dtbo / board_id)" = 30406
    test "$(fdtget -t x panther.dtbo / board_rev)" = 10000
    for rev in a0 b0 b0_v2-ipop; do
      compile "gs201-$rev.dts" base.dtb
      fdtoverlay -i base.dtb -o merged.dtb panther.dtbo
      fdtget merged.dtb / model | grep -Fx 'GS201 PANTHER MP based on GS201'
      # A shared USI port may have several protocol nodes across / and /usi-*,
      # but only one owner may be enabled per hardware address.
      declare -A owner=()
      ports=0
      for parent in / /usi-i2c /usi-spi /usi-uart; do
        fdtget -l merged.dtb "$parent" > usi-nodes.txt 2>/dev/null || continue
        prefix=${parent%/}
        while read -r node; do
          [[ $node =~ ^(spi|hsi2c|serial)@([[:xdigit:]]+)$ ]] || continue
          addr=${BASH_REMATCH[2],,}
          status=$(fdtget -t s -d okay merged.dtb "$prefix/$node" status)
          [[ $status == okay || $status == ok ]] || continue
          if [[ -n ${owner[$addr]:-} ]]; then
            echo "ERROR: $rev enables both ${owner[$addr]} and $prefix/$node" >&2
            exit 1
          fi
          owner[$addr]="$prefix/$node"
          ((ports+=1))
        done < usi-nodes.txt
      done
      (( ports > 0 ))
      echo "Verified $rev ($ports active SPI, I2C and serial controllers)"
    done
    ;;
  build|soc|modules|image)
    version=$(make -s kernelversion)
    if [[ $version == 7.3.* || $version == 7.4.* ]]; then
      export KCONFIG_EXT_PREFIX=google-modules/soc/gs/
      export KCONFIG_SOC_GS_PREFIX=$KCONFIG_EXT_PREFIX
      export KCONFIG_EXT_MODULES_PREFIX=./
      export dtstree=${KCONFIG_EXT_PREFIX}arch/arm64/boot/dts
      export DTC_INCLUDE="$PWD/${KCONFIG_EXT_PREFIX}include/dtc"
      export KCFLAGS="${KCFLAGS:-} -D__ANDROID_COMMON_KERNEL__ -fstrict-flex-arrays=0"
    fi
    if [[ $1 == modules ]]; then
      exec make O=out -k -j"$(nproc)" google-modules/
    elif [[ $1 == image ]]; then
      exec make O=out -j"$(nproc)" Image modules
    fi
    if [[ $version == 7.3.* || $version == 7.4.* ]]; then
      # Normalize changed Kconfig types before parsing the 6.12 seed, and
      # enable ACK 7.3/7.4 GKI gates + sidharthify-clang.yml defconfig addons
      # adapted for ACK 7.4 (ColorOS 17 bring-up, Rust + Rust Binder, KSU/SUSFS).
      mkdir -p out
      cp arch/arm64/configs/gs201_defconfig out/.config
      if [[ $version == 7.4.* ]]; then
        make O=out rustavailable
        scripts/config --file out/.config \
          -e RUST -e ANDROID_BINDER_IPC_RUST -d ANDROID_BINDER_IPC -e ANDROID_WRAPFD \
          -e LTO_NONE -d LTO_CLANG_THIN -e GENDWARFKSYMS -d BASIC_MODVERSIONS
      else
        scripts/config --file out/.config -d ANDROID_BINDER_IPC_RUST \
          -d LTO_NONE -d GENDWARFKSYMS -e LTO_CLANG_THIN -e BASIC_MODVERSIONS \
          -e ANDROID_WRAPFD
      fi
      scripts/config --file out/.config \
        -e GPIO_SHARED_PROXY -e CRC_CCITT -d ARM64_GCS -d PANIC_ON_OOPS \
        --set-val LOG_BUF_SHIFT 18 \
        --set-val BOOTPARAM_SOFTLOCKUP_PANIC 0 --set-val BOOTPARAM_HUNG_TASK_PANIC 0 \
        --set-val PANIC_TIMEOUT 10 --set-val DEFAULT_HUNG_TASK_TIMEOUT 120 \
        -e NETFILTER_XTABLES_LEGACY -e PM_USERSPACE_AUTOSLEEP \
        -e CGROUP_PIDS -e CGROUP_FAVOR_DYNMODS \
        -e IPV6_SUBTREES -e CFG80211_CERTIFICATION_ONUS -e CFG80211_REG_CELLULAR_HINTS \
        -e TMPFS_XATTR -e TMPFS_POSIX_ACL \
        -e IP_NF_TARGET_TTL -e IP6_NF_TARGET_HL -e IP6_NF_MATCH_HL \
        -e NET_ACT_CONNMARK -e IP_SET -e NETFILTER_XT_SET \
        -e NETFILTER_XT_MATCH_ADDRTYPE -e NETFILTER_XT_MATCH_RECENT \
        -e IP6_NF_NAT -e IP6_NF_TARGET_MASQUERADE \
        -e NETFILTER_XT_TARGET_HMARK -e NETFILTER_XT_MATCH_TCPMSS \
        -e IPV6_PIMSM_V2 -e NET_SCH_CAKE -e NET_SCH_FQ_CODEL -e NET_SCH_DEFAULT \
        -e NETWORK_FILESYSTEMS -e NETFS_SUPPORT -e KEYS -e CIFS -e CIFS_XATTR -e CIFS_POSIX \
        -e NTSYNC \
        -e EROFS_FS_ZIP_LZMA -e EROFS_FS_ZIP_DEFLATE -e EROFS_FS_ZIP_ZSTD \
        -d F2FS_CHECK_FS -d KUNIT -d NET_SELFTESTS \
        -d KASAN -d KASAN_HW_TAGS -d KASAN_VMALLOC \
        -d MEM_ALLOC_PROFILING \
        -d PID_IN_CONTEXTIDR -e PM_DEBUG -e PM_ADVANCED_DEBUG -d DPM_WATCHDOG -d PM_TEST_SUSPEND \
        -e PREEMPT_LAZY -d PREEMPT -e BLK_WBT -e BLK_WBT_MQ \
        -e ZRAM_DEF_COMP_LZ4 -d ZRAM_DEF_COMP_LZORLE \
        -d EPROBE_EVENTS -d UPROBE_EVENTS -d HIST_TRIGGERS -d TRACE_REMOTE -d NVHE_EL2_TRACING \
        -d DEBUG_KERNEL -e DEBUG_FS -e DEBUG_BUGVERBOSE -d DEBUG_LIST -d DEBUG_STACK_USAGE \
        -d SLUB_DEBUG -d KFENCE -d PAGE_OWNER \
        -e PRINTK_TIME -e PRINTK_CALLER -d DYNAMIC_DEBUG -d MAGIC_SYSRQ \
        -d DETECT_HUNG_TASK -d SOFTLOCKUP_DETECTOR -d RUST_OVERFLOW_CHECKS \
        -d FUNCTION_TRACER -d PSTORE_FTRACE \
        -e PSTORE -e PSTORE_COMPRESS -e PSTORE_CONSOLE -e PSTORE_PMSG -e PSTORE_RAM \
        -e SERIAL_AMBA_PL011 -e SERIAL_AMBA_PL011_CONSOLE -e SERIAL_EARLYCON \
        -e BLK_DEV_INITRD -e RD_GZIP -d DEVTMPFS -d DEVTMPFS_MOUNT \
        -d SCHEDSTATS -d ARM64_PTR_AUTH -d ARM64_BTI -d ARM64_MTE -d ARM64_SVE \
        -e VIRTIO -e VIRTIO_MMIO -e VIRTIO_BLK -e VIRTIO_CONSOLE \
        -d IOMMU_DEFAULT_DMA_STRICT -e IOMMU_DEFAULT_DMA_LAZY \
        -e CMDLINE_EXTEND -d CMDLINE_FROM_BOOTLOADER \
        --set-val NR_CPUS 8 \
        -e SECURITY_SELINUX_BOOTPARAM -e FS_VERITY_BUILTIN_SIGNATURES
      make O=out olddefconfig
      # Dependent sub-options that become visible once parent gates (IP_SET, IP6_NF_NAT, CIFS) are =y
      scripts/config --file out/.config \
        --set-val IP_SET_MAX 65534 \
        -e IP_SET_BITMAP_IP -e IP_SET_BITMAP_IPMAC -e IP_SET_BITMAP_PORT \
        -e IP_SET_HASH_IP -e IP_SET_HASH_IPMARK -e IP_SET_HASH_IPPORT \
        -e IP_SET_HASH_IPPORTIP -e IP_SET_HASH_IPPORTNET -e IP_SET_HASH_IPMAC \
        -e IP_SET_HASH_MAC -e IP_SET_HASH_NETPORTNET -e IP_SET_HASH_NET \
        -e IP_SET_HASH_NETNET -e IP_SET_HASH_NETPORT -e IP_SET_HASH_NETIFACE \
        -e IP_SET_LIST_SET \
        -e NETFILTER_XT_SET -e IP6_NF_TARGET_MASQUERADE \
        -e DEFAULT_FQ_CODEL -d DEFAULT_PFIFO_FAST \
        -e CIFS_XATTR -e CIFS_POSIX
    else
      make O=out gs201_defconfig
    fi
    if [[ $version == 7.3.* || $version == 7.4.* ]]; then
      if [[ $version == 7.4.* ]]; then
        scripts/config --file out/.config --set-str LOCALVERSION '-android18-7-panther' \
          -d LOCALVERSION_AUTO \
          -e RUST -e ANDROID_BINDER_IPC_RUST -d ANDROID_BINDER_IPC -e ANDROID_WRAPFD \
          -e LTO_NONE -d LTO_CLANG_THIN -e GENDWARFKSYMS -d BASIC_MODVERSIONS \
          -e KVM \
          -m GS_ACPM_THERMAL -d EXYNOS_ACPM_THERMAL -m VH_SCHED -m PIXEL_EM -d VH_PREEMPTIRQ_TRACEPOINTS \
          -e RVH_SCHED_LIB -e USE_VENDOR_GROUP_UTIL -e USE_GROUP_THROTTLE \
          -d VH_PRIO_INHERITANCE
      else
        scripts/config --file out/.config --set-str LOCALVERSION '-android18-7-panther' \
          -d LOCALVERSION_AUTO \
          -d RUST -d ANDROID_BINDER_IPC_RUST -e ANDROID_BINDER_IPC \
          -m VH_SCHED -m PIXEL_EM -d VH_PREEMPTIRQ_TRACEPOINTS \
          -e RVH_SCHED_LIB -e USE_VENDOR_GROUP_UTIL -e USE_GROUP_THROTTLE \
          -d VH_PRIO_INHERITANCE
      fi
      if [[ -d drivers/kernelsu ]]; then
        scripts/config --file out/.config -e KSU -e KPROBES -e OVERLAY_FS -e EXT4_FS \
          -d KSU_THRONE_TRACKER_ALWAYS_THREADED \
          -d KSU_SAMSUNG_KDP -d KSU_SAMSUNG_RKP -d KSU_SAMSUNG_DEFEX -d KSU_SAMSUNG_NO_PATCH_TEXT
        if [[ -f fs/susfs.c ]]; then
          scripts/config --file out/.config -e KSU_SUSFS
        else
          scripts/config --file out/.config -d KSU_SUSFS
        fi
      fi
      if [[ -d fs/nomount ]]; then
        scripts/config --file out/.config -e NOMOUNT -e KEYS
      fi
    else
      scripts/config --file out/.config --set-str LOCALVERSION '-panther74-dev'
    fi
    make O=out olddefconfig
    cp out/.config ../logs/resolved.config
    scripts/diffconfig arch/arm64/configs/gs201_defconfig out/.config > ../logs/config.diff
    for option in SOC_GOOGLE SOC_GS201 OF MODULES; do
      grep -Fx "CONFIG_$option=y" out/.config || { echo "Missing $option"; exit 1; }
    done
    if [[ $version == 7.3.* || $version == 7.4.* ]]; then
      if [[ $version == 7.4.* ]]; then
        grep -Fx "CONFIG_GS_ACPM_THERMAL=m" out/.config || exit 1
        binder_lto_opts=(RUST RUSTC_CLANG_LLVM_COMPATIBLE CMDLINE_EXTEND ANDROID_WRAPFD ANDROID_BINDER_IPC_RUST LTO_NONE MODVERSIONS GENDWARFKSYMS KVM IOMMU_DEFAULT_DMA_LAZY PSTORE PSTORE_COMPRESS PSTORE_CONSOLE PSTORE_PMSG PSTORE_RAM SERIAL_AMBA_PL011 SERIAL_AMBA_PL011_CONSOLE)
      else
        binder_lto_opts=(ANDROID_BINDER_IPC ANDROID_BINDERFS LTO_CLANG_THIN MODVERSIONS BASIC_MODVERSIONS GPIO_SHARED_PROXY)
      fi
      for option in "${binder_lto_opts[@]}" ANDROID_VENDOR_HOOKS SCSI_UFSHCD SCSI_UFS_CRYPTO \
        CRC_CCITT \
        NETFILTER_XTABLES_LEGACY IP_NF_IPTABLES_LEGACY IP_NF_FILTER IP_NF_NAT \
        IP6_NF_IPTABLES_LEGACY IP6_NF_FILTER IP6_NF_NAT IP6_NF_TARGET_MASQUERADE \
        IP_SET NETFILTER_XT_SET NET_SCH_CAKE NET_SCH_FQ_CODEL NET_SCH_DEFAULT DEFAULT_FQ_CODEL TCP_CONG_BBR WIREGUARD \
        TMPFS_XATTR TMPFS_POSIX_ACL CIFS CIFS_XATTR NTSYNC \
        PM_USERSPACE_AUTOSLEEP PM_DEBUG PM_ADVANCED_DEBUG PREEMPT_LAZY BLK_WBT_MQ ZRAM_DEF_COMP_LZ4 CGROUP_PIDS \
        F2FS_FS EROFS_FS EROFS_FS_ZIP_LZMA EROFS_FS_ZIP_DEFLATE EROFS_FS_ZIP_ZSTD \
        DM_VERITY DM_CRYPT DM_DEFAULT_KEY BLK_INLINE_ENCRYPTION BLK_INLINE_ENCRYPTION_FALLBACK \
        FS_ENCRYPTION FS_ENCRYPTION_INLINE_CRYPT \
        FS_VERITY FS_VERITY_BUILTIN_SIGNATURES CGROUP_FREEZER ASHMEM \
        SECURITY_SELINUX SECURITY_SELINUX_BOOTPARAM F2FS_FS_SECURITY EXT4_FS_SECURITY; do
        grep -Fx "CONFIG_$option=y" out/.config || { echo "Missing $option"; exit 1; }
      done
      grep -Fx 'CONFIG_DEFAULT_NET_SCH="fq_codel"' out/.config || { echo "Missing DEFAULT_NET_SCH=fq_codel"; exit 1; }
      if grep -Eq '^CONFIG_(DEVTMPFS|DEVTMPFS_MOUNT|SCHEDSTATS|ARM64_PTR_AUTH|ARM64_PTR_AUTH_KERNEL|ARM64_BTI|ARM64_BTI_KERNEL|ARM64_MTE|ARM64_SVE)=y$' out/.config; then
        echo "Unexpected enabled DEVTMPFS/SCHEDSTATS/unused-ISA option"
        grep -E '^CONFIG_(DEVTMPFS|DEVTMPFS_MOUNT|SCHEDSTATS|ARM64_PTR_AUTH|ARM64_PTR_AUTH_KERNEL|ARM64_BTI|ARM64_BTI_KERNEL|ARM64_MTE|ARM64_SVE)=' out/.config
        exit 1
      fi
      if [[ -d drivers/kernelsu ]]; then
        for option in KSU KPROBES OVERLAY_FS EXT4_FS; do
          grep -Fx "CONFIG_$option=y" out/.config || { echo "Missing $option"; exit 1; }
        done
        if [[ -f fs/susfs.c ]]; then
          grep -Fx "CONFIG_KSU_SUSFS=y" out/.config || { echo "Missing KSU_SUSFS"; exit 1; }
        fi
        if [[ -d fs/nomount ]]; then
          grep -Fx "CONFIG_NOMOUNT=y" out/.config || { echo "Missing NOMOUNT"; exit 1; }
        fi
        # Install UAPI headers for KSU embedded preinit runner + adb_root, and build
        # security/selinux/avc.o first so out/security/selinux/flask.h is generated
        # before drivers/kernelsu/ compiles in parallel.
        make O=out -j"$(nproc)" headers_install
        make O=out -j"$(nproc)" security/selinux/avc.o
        test -f out/usr/include/linux/unistd.h || { echo "Missing UAPI unistd.h for KSU preinit"; exit 1; }
        test -f out/security/selinux/flask.h || { echo "Missing generated security/selinux/flask.h"; exit 1; }
      fi
      for option in GS_ACPM EXYNOS_GS_COMMON_CLK SAMSUNG_IOMMU SCSI_UFS_EXYNOS_GS \
        VH_SCHED PIXEL_EM; do
        grep -Ex "CONFIG_$option=[ym]" out/.config || { echo "Missing $option"; exit 1; }
      done
      for rev in a0 b0 b0_v2-ipop; do
        make O=out -j"$(nproc)" "google/gs201-panther-mp-gs201-$rev.dtb"
      done
      make O=out -k -j"$(nproc)" google-modules/soc/gs/drivers/scsi/ufs/
    else
      make O=out -j"$(nproc)" google/gs201-panther-mp-gs201-b0.dtb
    fi
    if [[ $version == 7.3.* || $version == 7.4.* ]]; then
      extra_targets=()
      if [[ -d drivers/kernelsu ]]; then
        extra_targets+=(drivers/kernelsu/)
      fi
      if [[ -d fs/nomount ]]; then
        extra_targets+=(fs/nomount/)
      fi
      if [[ -f fs/susfs.c ]]; then
        extra_targets+=(
          fs/susfs.o fs/exec.o fs/namei.o fs/namespace.o fs/notify/fdinfo.o
          fs/open.o fs/readdir.o fs/stat.o fs/statfs.o fs/super.o fs/read_write.o
          fs/proc/base.o fs/proc/bootconfig.o fs/proc/fd.o fs/proc/task_mmu.o
          fs/proc_namespace.o block/ioprio.o drivers/input/input.o
          kernel/reboot.o kernel/sys.o mm/memory.o
          security/selinux/avc.o security/selinux/hooks.o security/selinux/selinuxfs.o
          security/selinux/ss/services.o security/selinux/status.o
        )
      fi
      make O=out -k -j"$(nproc)" google-modules/soc/gs/ \
        "${extra_targets[@]}" \
        arch/arm64/kernel/debug-monitors.o drivers/android/vendor_hooks.o \
        drivers/usb/core/driver.o drivers/usb/host/xhci-ring.o \
        drivers/usb/typec/tcpm/tcpm.o kernel/trace/power-traces.o
    fi
    if [[ $1 == build ]]; then
      make O=out -k -j"$(nproc)" google-modules/
      make O=out -j"$(nproc)" Image modules
    fi
    ;;
  *) exit 2 ;;
esac
