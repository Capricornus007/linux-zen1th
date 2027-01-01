#!/bin/sh
# 建置 linux-zen1th 核心並整理成 apk 打包用的 staging 目錄。
#
# 用法：build-apk.sh <meta-dir> <kernel-src> <zfs-src> <stage-root>
#   meta-dir   ：apk 主分支檢出（config/、ci/）
#   kernel-src ：zen1th 快照（已 clone 的 git 樹）
#   zfs-src    ：已解壓的 OpenZFS master（尚未套 ci/zfs/*.patch）
#   stage-root ：輸出 staging（img/、mods/、info.txt）
#
# 這支腳本只做「建置＋ staging」，不呼叫 apk mkpkg；
# 打包與簽章在 pack-apk.sh（以 root 執行，確保包內檔案 root:root）。
set -eu

META=${1:?meta-dir}
KSRC=${2:?kernel-src}
ZFSRC=${3:?zfs-src}
STAGE=${4:?stage-root}
JOBS=${JOBS:-$(nproc)}
LTO=${ZEN1TH_LTO:-full}
# 2027-01-01 硬體 profile 分家（使用者裁定）：xiaoxin=Zen3/znver3、ideapad=Skylake。
# CPU choice、內嵌 rootfs/microcode、lsmod 種子全部由 HW 決定；預設 xiaoxin 保持
# 既有 CI 行為不變。
HW=${ZEN1TH_HW:-xiaoxin}
case "$HW" in xiaoxin|ideapad) ;; *) fail "ZEN1TH_HW 只允許 xiaoxin 或 ideapad（收到：$HW）";; esac
# Wyrm 的 lto1→libplugin→clang/lld 單一連結就非常吃記憶體；runner 16Gi+34Gi swap
# 仍在高並行時失聯且日誌遺失（run 51964098477／52008077554）。
# 限縮 wyrm 模式編譯與模組連結並行度換取穩定（full/gcc 模式不變）。
if [ "$LTO" = wyrm ]; then
  # 內嵌 rootfs 後 vmlinux 更大；run 52193364324 在 -j4 下 runner 失聯且日誌遺失，
  # 再降一階到 -j3 換取 LTO 連結時的記憶體餘量。
  [ "$JOBS" -gt 3 ] && JOBS=3
fi
# LLVM=1 使用系統 clang；也可指定工具鏈前綴（例如 /opt/llvm24-dist/bin/）以固定用 clang 24。
LLVM=${LLVM:-1}
LOCALVERSION=${ZEN1TH_LOCALVERSION:--zen1th}

log() { echo "=== [$(date -u +%H:%M:%S)] $* ==="; }
fail() { echo "ERROR: $*" >&2; exit 1; }

# LTO 模式：
#   full＝clang 24 + lld + FullLTO（預設）
#   gcc＝GCC + GNU ld + LTO（CONFIG_LTO_GCC）
#   wyrm＝Wyrm（GCC plugin：GIMPLE→LLVM IR）＋GCC 17＋Clang 24＋LLVM 24＋LLD 24＋LTO：
#         GCC 前端／GCC LTO 的 lto1 經 Wyrm 產生 LLVM IR，再由 clang＋lld 編譯連結。
# ZFS_ENV 傳給 OpenZFS configure 的編譯器設定：
#   full：KERNEL_LLVM 必須是與核心相同的 clang 24 前綴（例如 /opt/llvm24-dist/bin/）。
#         核心 .config 由 clang 24 產生，CONFIG_FTRACE_MCOUNT_USE_CC=y 會讓 Kbuild
#         加 -mrecord-mcount；若這裡傳 1（系統 clang 23）OpenZFS conftest 會報
#         「unsupported option '-mrecord-mcount' for target」而 configure 失敗
#         （run 51566747484 實錘）。
#   gcc ：不能傳 KERNEL_LLVM=0（Kbuild 視 LLVM=0 為 Invalid value，Makefile:455），
#         改傳 KERNEL_CC=gcc，讓 conftest 用 gcc。
#         另外必須清掉環境中的 LLVM：LLVM 非空時 Kbuild（Makefile:529-538）會把
#         LD 設成 ld.lld、AR 設成 llvm-ar 等；Kconfig 對 LLD 的
#         CONFIG_LD_VERSION 是 0（LLD 版本在 CONFIG_LLD_VERSION），而 LTO_GCC 的
#         Kconfig 依賴 includes LD_VERSION >= 22700，olddefconfig 就會把 LTO_GCC
#         改回 LTO_NONE（run 51629142175 實錘）。GCC LTO 要走 GNU ld + gcc-ar。
case "$LTO" in
  full) MK_ARGS="LLVM=$LLVM"; ZFS_ENV="KERNEL_LLVM=$LLVM" ;;
  gcc)  unset LLVM; MK_ARGS="CC=gcc"; ZFS_ENV="KERNEL_CC=gcc" ;;
  wyrm)
    WYRM_CC=${WYRM_CC:-wyrm-cc}
    command -v "$WYRM_CC" >/dev/null 2>&1 \
      || fail "找不到 Wyrm 編譯器驅動：$WYRM_CC（應由 wyrm APK 提供 /usr/bin/wyrm-cc）"
    command -v wyrm-lto >/dev/null 2>&1 \
      || fail "找不到 wyrm-lto（應由 wyrm APK 提供 /usr/bin/wyrm-lto）"
    MK_ARGS="LLVM=$LLVM CC=$WYRM_CC"
    ZFS_ENV="KERNEL_LLVM=$LLVM KERNEL_CC=$WYRM_CC"
    ;;
  *)    fail "ZEN1TH_LTO 只允許 full（clang FullLTO）、gcc（GCC LTO）或 wyrm（Wyrm＋GCC＋Clang＋LLVM＋LLD＋LTO）；收到：$LTO" ;;
esac
mk() { make $MK_ARGS "$@"; }

cd "$KSRC"
log "zen1th 快照 $(git rev-parse HEAD)"
# 核心 release 固定是 <kernelrelease>-zen1th，不再附提交哈希（使用者 2026-12-23 要求）
echo "${LOCALVERSION}" > localversion.20-pkgname

# 2026-12-29：Wyrm 單一 TU 模式（無 -flto，wyrm-lto 的 COMPILE_ONLY 分支）在
# bzImage 解壓器（arch/x86/boot/compressed＋lib/zstd、lib/xz）產生的 LLVM IR
# 會讓 zstd 解壓報 "ZSTD-compressed data is corrupt"、xz 卡死，永遠到不了
# start_kernel（實錘：Dec 27 25.9M zstd、r2 33.9M xz、兩版 ZBM EFI；同一原始碼
# 與 config 改用原生 GCC 16 或 clang 23 編解壓器即正常開機）。
# 只把開機前解壓器改用 clang 24 原生編譯，核心本體仍 100% Wyrm＋GCC 17＋
# LLVM 24＋FullLTO＋LLD，六最不變。
if [ "$LTO" = wyrm ]; then
  log "bzImage 解壓器改用 clang 24 原生編譯（Wyrm 單一 TU IR 壞 zstd/xz 解壓器）"
  if ! grep -q 'WYRM_NATIVE_DECOMPRESSOR' arch/x86/boot/compressed/Makefile; then
    sed -i '1i override CC := clang # WYRM_NATIVE_DECOMPRESSOR' arch/x86/boot/compressed/Makefile
  fi
fi

# GCC LTO 需要內核本身沒有的 CONFIG_LTO_GCC（上游 7.4 只有 Clang LTO）。
# 補丁本倉 patch 放在 ci/gcc-lto-7.4.patch（apk 分支；merge-bot 會同步進 zen1th 快照）。
if [ "$LTO" = gcc ] || [ "$LTO" = wyrm ]; then
  log "套用 GCC LTO 補丁（ci/gcc-lto-7.4.patch）"
  GLP="$META/ci/gcc-lto-7.4.patch"
  [ -s "$GLP" ] || fail "找不到 GCC LTO 補丁：$GLP"
  if patch -Np1 -R --dry-run -s < "$GLP" >/dev/null 2>&1; then
    echo "GCC LTO 補丁已套用：$(basename "$GLP")"
  else
    patch -Np1 < "$GLP" || fail "GCC LTO 補丁套用失敗：$GLP"
  fi
fi

# 核心 7.4 把 GPIOLIB_LEGACY 的提示藏在 COMPILE_TEST 下（drivers/gpio/Kconfig：
# bool "Legacy GPIO interfaces" if COMPILE_TEST）。localmodconfig 精簡後已沒有驅動
# select 它（舊 .config 是靠 VIDEO_EM28XX／DVB_CXD2820R select 進來的），
# olddefconfig 就會把它砍回 n，NVIDIA 核心模組（nv-gpio.c）便編不過。
# 讓這個選項可設定，keep.fragment 的 CONFIG_GPIOLIB_LEGACY=y 才會生效。
log "drivers/gpio/Kconfig：讓 GPIOLIB_LEGACY 可設定（原提示藏在 COMPILE_TEST 下）"
python3 - "$KSRC/drivers/gpio/Kconfig" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
old = '\tbool "Legacy GPIO interfaces" if COMPILE_TEST\n'
new = '\tbool "Legacy GPIO interfaces"\n'
if old in s:
    p.write_text(s.replace(old, new, 1))
elif new not in s:
    raise SystemExit("找不到 Legacy GPIO interfaces 提示行")
PY
grep -q '^	bool "Legacy GPIO interfaces"$' drivers/gpio/Kconfig \
  || fail "drivers/gpio/Kconfig 的 GPIOLIB_LEGACY 提示修改失敗"

# 2026-12-25 精簡：AMD ACP machine common Kconfig 強制 select 了一整排本機沒有的 codec。
# 本機（Lenovo 82L7，Renoir/Cezanne ACP）只用 NAU8821；移除其他 6 個 select，
# 搭配 config/keep.fragment 停用那些 codec。
log "sound/soc/amd/acp/Kconfig：移除未使用 codec 的 select（只留 SND_SOC_NAU8821）"
python3 - "$KSRC/sound/soc/amd/acp/Kconfig" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
for sym in ["SND_SOC_RT5682_I2C", "SND_SOC_RT1019", "SND_SOC_MAX98357A",
            "SND_SOC_RT5682S", "SND_SOC_NAU8825", "SND_SOC_MAX98388"]:
    s = s.replace(f"\tselect {sym}\n", "", 1)
p.write_text(s)
PY
for sym in SND_SOC_RT5682_I2C SND_SOC_RT1019 SND_SOC_MAX98357A SND_SOC_RT5682S SND_SOC_NAU8825 SND_SOC_MAX98388; do
  grep -qE "select ${sym}$" "$KSRC/sound/soc/amd/acp/Kconfig" \
    && fail "sound/soc/amd/acp/Kconfig 仍 select $sym"
done
grep -qE 'select SND_SOC_NAU8821$' "$KSRC/sound/soc/amd/acp/Kconfig" \
  || fail "sound/soc/amd/acp/Kconfig 少了 select SND_SOC_NAU8821"

# 2026-12-26 修正：SND_SOC_SOF_AMD_COMMON → select SND_SOC_SOF_ACP_PROBES →
# select SND_SOC_SOF_DEBUG_PROBES，導致即使 baseconfig/keep.fragment 都寫
# "# CONFIG_SND_SOC_SOF_DEBUG_PROBES is not set"，olddefconfig 仍會把它開成 =m，
# 觸發 config 自檢失敗（run 51949483137／51951072504）。
# acp-common.c 無條件引用 acp_probes_register／acp_probes_unregister（由
# acp-probes.c 提供），而 acp-probes.c 沒有 CONFIG_SND_SOC_SOF_DEBUG_PROBES
# 條件編譯，sof_client_dev_register 也只依賴 CONFIG_SND_SOC_SOF_CLIENT（仍為 m）；
# 因此移除 Kconfig 的 select，改為無條件把 acp-probes.o 編進 snd-sof-amd-acp.o，
# 既徹底關掉 DEBUG_PROBES，也不會讓 acp-common.c 出現 undefined symbol。
python3 - "$KSRC/sound/soc/sof/amd/Kconfig" "$KSRC/sound/soc/sof/amd/Makefile" <<'PY'
import pathlib, sys
kconfig = pathlib.Path(sys.argv[1])
makefile = pathlib.Path(sys.argv[2])
old_sel = "\tselect SND_SOC_SOF_ACP_PROBES\n"
s = kconfig.read_text()
if old_sel in s:
    kconfig.write_text(s.replace(old_sel, "", 1))
elif "select SND_SOC_SOF_ACP_PROBES" in s:
    raise SystemExit("sound/soc/sof/amd/Kconfig 仍有 select SND_SOC_SOF_ACP_PROBES")
m = makefile.read_text()
old_obj = "snd-sof-amd-acp-$(CONFIG_SND_SOC_SOF_ACP_PROBES) += acp-probes.o"
new_obj = "snd-sof-amd-acp-y += acp-probes.o"
if old_obj in m:
    makefile.write_text(m.replace(old_obj, new_obj, 1))
elif new_obj not in m:
    raise SystemExit("sound/soc/sof/amd/Makefile 找不到 acp-probes.o 目標")
PY
! grep -qE 'select SND_SOC_SOF_ACP_PROBES' "$KSRC/sound/soc/sof/amd/Kconfig" \
  || fail "sound/soc/sof/amd/Kconfig 仍 select SND_SOC_SOF_ACP_PROBES"
grep -qxF 'snd-sof-amd-acp-y += acp-probes.o' "$KSRC/sound/soc/sof/amd/Makefile" \
  || fail "sound/soc/sof/amd/Makefile 未無條件編入 acp-probes.o"

# 2026-12-25 精簡：以下 Kconfig 會 select ACPI_NHLT／SND_INTEL_NHLT／SND_INTEL_SOUNDWIRE_ACPI，
# 本機（AMD）不需要 Intel NHLT／SoundWire ACPI；移除所有 select，搭配 config/keep.fragment 停用。
# intel-nhlt.h／acpi/nhlt.h 對這三個選項都有 inline fallback，關掉仍可編譯。
log "sound Kconfig：移除對 ACPI_NHLT／SND_INTEL_NHLT／SND_INTEL_SOUNDWIRE_ACPI 的 select"
python3 - \
  "$KSRC/sound/hda/core/Kconfig" \
  "$KSRC/sound/soc/sof/Kconfig" \
  "$KSRC/sound/soc/sof/intel/Kconfig" \
  "$KSRC/sound/soc/intel/Kconfig" <<'PATCHPY'
import pathlib, re, sys
pat = re.compile(
    r"^[ \t]*select (?:ACPI_NHLT|SND_INTEL_NHLT|SND_INTEL_SOUNDWIRE_ACPI)(?: if .*)?\n",
    re.M)
for arg in sys.argv[1:]:
    p = pathlib.Path(arg)
    if not p.exists():
        continue
    s = p.read_text()
    s2, n = pat.subn("", s)
    if n:
        p.write_text(s2)
PATCHPY
for f in sound/hda/core/Kconfig sound/soc/sof/Kconfig sound/soc/sof/intel/Kconfig sound/soc/intel/Kconfig; do
  [ -e "$KSRC/$f" ] || continue
  grep -qE '^[[:space:]]*select (ACPI_NHLT|SND_INTEL_NHLT|SND_INTEL_SOUNDWIRE_ACPI)( if .*)?$' "$KSRC/$f" \
    && fail "$f 仍 select ACPI_NHLT／SND_INTEL_NHLT／SND_INTEL_SOUNDWIRE_ACPI"
done

# 2026-12-25 精簡：USB_RTL8153_ECM 是隱藏 tristate default y（depends on USB_NET_CDCETHER），
# olddefconfig 會自動打開；改成 default n。USB_USBNET 原本 select MII，移除 select，
# 搭配 drivers/net/usb/usbnet.c 的 CONFIG_MII fallback（見下方）。
log "drivers/net/usb/Kconfig：USB_RTL8153_ECM default n、USB_USBNET 不再 select MII"
python3 - "$KSRC/drivers/net/usb/Kconfig" <<'PATCHPY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
m = re.search(r"config USB_RTL8153_ECM\n(?:.*\n)*?\tdefault y\n", s)
if m:
    s = s[:m.start()] + m.group(0)[:-len("\tdefault y\n")] + "\tdefault n\n" + s[m.end():]
s, n = re.subn(
    r'(config USB_USBNET\n\ttristate "Multi-purpose USB Networking Framework"\n)\tselect MII\n',
    r'\1', s, count=1)
if n != 1:
    raise SystemExit("找不到 USB_USBNET 的 select MII")
p.write_text(s)
PATCHPY
python3 - "$KSRC/drivers/net/usb/Kconfig" <<'PATCHPY'
import pathlib, sys
s = pathlib.Path(sys.argv[1]).read_text()
blk = s.split("config USB_RTL8153_ECM", 1)[1].split("\nconfig ", 1)[0]
assert "\tdefault n\n" in blk and "\tdefault y\n" not in blk, "USB_RTL8153_ECM default 修改失敗"
blk2 = s.split("config USB_USBNET", 1)[1].split("\nconfig ", 1)[0]
assert "\tselect MII\n" not in blk2, "USB_USBNET 仍 select MII"
PATCHPY

log "drivers/net/usb/usbnet.c：CONFIG_MII 關閉時以 IS_ENABLED(CONFIG_MII) 提供 fallback"
python3 - "$KSRC/drivers/net/usb/usbnet.c" <<'PATCHPY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
repls = [
("""\tif (!dev->mii.mdio_read)
\t\treturn -EOPNOTSUPP;

\tmii_ethtool_get_link_ksettings(&dev->mii, cmd);

\treturn 0;""",
 """#if IS_ENABLED(CONFIG_MII)
\tif (!dev->mii.mdio_read)
\t\treturn -EOPNOTSUPP;

\tmii_ethtool_get_link_ksettings(&dev->mii, cmd);

\treturn 0;
#else
\t(void)dev;
\treturn -EOPNOTSUPP;
#endif"""),
("""\tif (!dev->mii.mdio_write)
\t\treturn -EOPNOTSUPP;

\tretval = mii_ethtool_set_link_ksettings(&dev->mii, cmd);

\t/* link speed/duplex might have changed */
\tif (dev->driver_info->link_reset)
\t\tdev->driver_info->link_reset(dev);

\t/* hard_mtu or rx_urb_size may change in link_reset() */
\tusbnet_update_max_qlen(dev);

\treturn retval;""",
 """#if IS_ENABLED(CONFIG_MII)
\tif (!dev->mii.mdio_write)
\t\treturn -EOPNOTSUPP;

\tretval = mii_ethtool_set_link_ksettings(&dev->mii, cmd);

\t/* link speed/duplex might have changed */
\tif (dev->driver_info->link_reset)
\t\tdev->driver_info->link_reset(dev);

\t/* hard_mtu or rx_urb_size may change in link_reset() */
\tusbnet_update_max_qlen(dev);

\treturn retval;
#else
\t(void)dev;
\t(void)retval;
\treturn -EOPNOTSUPP;
#endif"""),
("""\t/* if the device has mii operations, use those */
\tif (dev->mii.mdio_read)
\t\treturn mii_link_ok(&dev->mii);""",
 """\t/* if the device has mii operations, use those */
#if IS_ENABLED(CONFIG_MII)
\tif (dev->mii.mdio_read)
\t\treturn mii_link_ok(&dev->mii);
#endif"""),
("""\tif (!dev->mii.mdio_write)
\t\treturn -EOPNOTSUPP;

\treturn mii_nway_restart(&dev->mii);""",
 """#if IS_ENABLED(CONFIG_MII)
\tif (!dev->mii.mdio_write)
\t\treturn -EOPNOTSUPP;

\treturn mii_nway_restart(&dev->mii);
#else
\t(void)dev;
\treturn -EOPNOTSUPP;
#endif"""),
("""\treturn generic_mii_ioctl(&dev->mii, if_mii(rq), cmd, NULL);""",
 """#if IS_ENABLED(CONFIG_MII)
\treturn generic_mii_ioctl(&dev->mii, if_mii(rq), cmd, NULL);
#else
\t(void)dev;
\treturn -EOPNOTSUPP;
#endif"""),
]
for old, new in repls:
    if old not in s:
        raise SystemExit("找不到 usbnet.c 目標片段")
    s = s.replace(old, new, 1)
p.write_text(s)
PATCHPY

log "config：baseconfig + localmodconfig + keep.fragment + hw=$HW + LTO=$LTO"
cp "$META/config/zen1th-x86_64.baseconfig" .config
# 2027-01-01：lsmod 種子按硬體 profile 分開（ideapad 用它自己的 live lsmod）。
case "$HW" in
  ideapad) LSMOD_FILE="$META/ci/lsmod-ideapad.list" ;;
  *)       LSMOD_FILE="$META/ci/lsmod.list" ;;
esac
[ -f "$LSMOD_FILE" ] || fail "缺 $LSMOD_FILE"
mk LSMOD="$LSMOD_FILE" localmodconfig
while IFS= read -r line; do
  # 2026-12-25：加 -k（--keep-case），否則 scripts/config 會把 SND_SOC_AMD_ACP3x 轉成
  # 全大寫 SND_SOC_AMD_ACP3X，靜默地沒關到選項（build13 前實測）。
  case "$line" in
    CONFIG_*=y)  opt=${line#CONFIG_}; opt=${opt%%=y}; scripts/config -k -e "$opt";;
    CONFIG_*=m)  opt=${line#CONFIG_}; opt=${opt%%=m}; scripts/config -k -m "$opt";;
    '# CONFIG_'*' is not set') opt=${line#'# CONFIG_'}; opt=${opt%% is not set}; scripts/config -k -d "$opt";;
  esac
done < "$META/config/keep.fragment"
# 2027-01-01 硬體 profile 分家：CPU choice 由 HW 決定（baseconfig 改中性
# GENERIC_CPU，這裡覆寫）。ideapad 需快照的 xanmod choice 有 MSKYLAKE。
case "$HW" in
  xiaoxin)
    scripts/config -d X86_NATIVE_CPU -d GENERIC_CPU -d MZEN4 -e MZEN3 ;;
  ideapad)
    grep -q 'config MSKYLAKE' arch/x86/Kconfig.cpu \
      || fail "此快照無 MSKYLAKE CPU 選項（xanmod choice 缺 skylake）"
    scripts/config -d X86_NATIVE_CPU -d GENERIC_CPU -d MZEN3 -d MZEN4 -e MSKYLAKE
    grep -q 'skylake' scripts/Makefile.x86 || fail "scripts/Makefile.x86 無 skylake 映射" ;;
esac
scripts/config -e CC_OPTIMIZE_FOR_PERFORMANCE -d CC_OPTIMIZE_FOR_SIZE
# PCSPKR_PLATFORM 的 Kconfig 提示藏在 EXPERT 下（init/Kconfig），不開 EXPERT 時
# olddefconfig 會用 default y 把我們 -d 掉的 PCSPKR_PLATFORM 又開回來（run 51245770179 實錘）。
scripts/config -e EXPERT
scripts/config -k -d SND_SOC_SOF_DEBUG_PROBES
case "$LTO" in
  full) scripts/config -e LTO_CLANG_FULL     -d LTO_CLANG_THIN -d LTO_CLANG_THIN_DIST -d LTO_NONE -d LTO_GCC ;;
  gcc)  scripts/config -d LTO_CLANG_FULL     -d LTO_CLANG_THIN -d LTO_CLANG_THIN_DIST -d LTO_NONE -e LTO_GCC ;;
  wyrm) scripts/config -d LTO_CLANG_FULL     -d LTO_CLANG_THIN -d LTO_CLANG_THIN_DIST -d LTO_NONE -e LTO_GCC
        # 2026-12-26：Wyrm 不產生 DWARF debug info，pahole 無法為模組產生 split BTF
        # （modfinal 會報「FAILED: load BTF from <module>.ko.BTF.1」）。
        # 關閉模組 BTF；核心 BTF 仍保留（type 資訊僅有基礎型別）。
        scripts/config -d DEBUG_INFO_BTF_MODULES ;;
  *) fail "ZEN1TH_LTO 只允許 full、gcc 或 wyrm（收到：$LTO）";;
esac
scripts/config -e SCHED_BORE -e CACHY -e IKCONFIG -e IKCONFIG_PROC -e DEBUG_INFO_BTF

# 2026-12-28 單一 vmlinuz 路線：ZBM 只接受單一內核檔，故把已驗證的 dracut rootfs
# 與 AMD fam19h microcode 直接編進 bzImage（CONFIG_INITRAMFS_SOURCE +
# CONFIG_EXTRA_FIRMWARE），讓 /boot 只放一颗 vmlinuz 就能掛起 ZFS root。
# 兩份原料由 xiaoxin 產生、上傳 Capricornus007/repo release current-apk-repo，
# 以 sha256 鎖定；日後 rootfs／microcode 更新都要重跑本 CI（整套 Wyrm 參與）。
EMBED=${ZEN1TH_EMBED_INITRAMFS:-}
case "$HW" in
  ideapad) [ -n "$EMBED" ] || EMBED=0 ;;   # 首顆 ideapad 內核：無內嵌，initrd 放 ESP
  *)       [ -n "$EMBED" ] || EMBED=1 ;;
esac
if [ "$EMBED" = 1 ]; then
  # 內嵌原料按 HW 分開：xiaoxin=自家 dracut rootfs＋AMD fam19h microcode；
  # ideapad=Intel Skylake-U ucode（06-5e-03），rootfs 日後另出。
  case "$HW" in
    ideapad)
      ROOTFS_ASSET="ideapad-rootfs.tar.zst"
      ROOTFS_SHA="${ZEN1TH_ROOTFS_SHA:?ideapad 內嵌 rootfs 需顯式 ZEN1TH_ROOTFS_SHA}"
      UCODE_ASSET="intel-ucode-06-5e-03"
      UCODE_SHA="${ZEN1TH_UCODE_SHA:?ideapad 內嵌 ucode 需顯式 ZEN1TH_UCODE_SHA}"
      FW_SUBDIR="intel-ucode"; FW_FILE="06-5e-03"
      ROOTFS_DIR="${ZEN1TH_ROOTFS_DIR:-/tmp/ideapad-rootfs}" 
      FW_DIR="${ZEN1TH_FW_DIR:-/tmp/ideapad-firmware}" ;;
    *)
      ROOTFS_ASSET="xiaoxin-dracut-rootfs.tar.zst"
      ROOTFS_SHA="${ZEN1TH_ROOTFS_SHA:-8042fa77f4669e178872e44c66a5af59b807cf7cf5ca48402d321151c5cd0149}"
      UCODE_ASSET="microcode_amd_fam19h.bin"
      UCODE_SHA="${ZEN1TH_UCODE_SHA:-125fd67aa83e31e959a818906bc6581e0e3b9bc3fa348e175052cecacb495f2d}"
      FW_SUBDIR="amd-ucode"; FW_FILE="microcode_amd_fam19h.bin"
      ROOTFS_DIR="${ZEN1TH_ROOTFS_DIR:-/tmp/xiaoxin-dracut-rootfs}" 
      FW_DIR="${ZEN1TH_FW_DIR:-/tmp/xiaoxin-firmware}" ;;
  esac
  REL_URL="https://github.com/Capricornus007/repo/releases/download/current-apk-repo"
  log "下載內嵌 rootfs 與 microcode（sha256 鎖定，hw=$HW）"
  rm -rf "$ROOTFS_DIR" "$FW_DIR" "/tmp/$ROOTFS_ASSET" "/tmp/$UCODE_ASSET"
  curl -fsSL --retry 3 --max-time 300 -o "/tmp/$ROOTFS_ASSET" "$REL_URL/$ROOTFS_ASSET" \
    || fail "下載 $ROOTFS_ASSET 失敗"
  curl -fsSL --retry 3 --max-time 300 -o "/tmp/$UCODE_ASSET" "$REL_URL/$UCODE_ASSET" \
    || fail "下載 $UCODE_ASSET 失敗"
  printf '%s  /tmp/%s\n' "$ROOTFS_SHA" "$ROOTFS_ASSET" | sha256sum -c - || fail "rootfs sha256 不符"
  printf '%s  /tmp/%s\n' "$UCODE_SHA" "$UCODE_ASSET" | sha256sum -c - || fail "microcode sha256 不符"
  mkdir -p "$ROOTFS_DIR" "$FW_DIR/$FW_SUBDIR"
  tar --zstd -xf "/tmp/$ROOTFS_ASSET" -C "$ROOTFS_DIR" \
    || fail "解開 $ROOTFS_ASSET 失敗"
  chown -R 0:0 "$ROOTFS_DIR" "$FW_DIR"
  cp "/tmp/$UCODE_ASSET" "$FW_DIR/$FW_SUBDIR/$FW_FILE"
  [ -x "$ROOTFS_DIR/init" ] || fail "內嵌 rootfs 缺 /init"
  # 2026-12-28：hwdb.bin 是 udev 的硬體資料庫（11.4M 未壓縮），對「找到並掛起 ZFS root」
  # 的 initramfs 沒有用途；移除後 xz 約少 1.5M（實測 11,708,532 → 10,179,776 B）。
  rm -f "$ROOTFS_DIR/etc/udev/hwdb.bin"
  [ -s "$FW_DIR/$FW_SUBDIR/$FW_FILE" ] || fail "內嵌 microcode 為空"
  # 路徑在首次 olddefconfig 前就固定，之後 ZFS copy-builtin 的 olddefconfig 不改動字串，
  # 第一次 vmlinux 編譯即把完整 rootfs 與 microcode 編入 bzImage。
  scripts/config --set-str INITRAMFS_SOURCE "$ROOTFS_DIR"
  scripts/config --set-str EXTRA_FIRMWARE "$FW_SUBDIR/$FW_FILE"
  scripts/config --set-str EXTRA_FIRMWARE_DIR "$FW_DIR"
  # 2026-12-28 內嵌 rootfs 改用 xz：同一份 44.9M rootfs，zstd -19 約 12.9M，
  # xz -9 約 11.7M（再去掉 hwdb.bin 約 10.1M）。核心已內建 CONFIG_RD_XZ。
  scripts/config -e MICROCODE -e INITRAMFS_COMPRESSION_XZ -d INITRAMFS_COMPRESSION_ZSTD -d INITRAMFS_COMPRESSION_GZIP
fi
mk olddefconfig

KREL=$(mk -s kernelrelease)
KV=$(mk -s kernelversion)
echo "kernelrelease=$KREL"
echo "kernelversion=$KV"
log "編譯器：$(sed -n 's/^CONFIG_CC_VERSION_TEXT=//p' .config)"
if [ "$LTO" = gcc ]; then
  grep -qx 'CONFIG_CC_IS_GCC=y' .config || fail "核心必須用 gcc 編譯（CONFIG_CC_IS_GCC 不是 y）"
  grep -qx 'CONFIG_LD_IS_BFD=y' .config || fail "GCC LTO 必須使用 GNU ld（CONFIG_LD_IS_BFD 不是 y）"
  grep -qx 'CONFIG_LTO_GCC=y' .config || fail "核心必須啟用 CONFIG_LTO_GCC=y"
elif [ "$LTO" = wyrm ]; then
  # Wyrm＝GCC 前端／GCC LTO（lto1）＋Wyrm plugin（GIMPLE→LLVM IR）＋clang＋lld：
  # CC 是 wyrm-cc（gcc），LD 必須是 LLD（LLVM 前綴），LTO 是 CONFIG_LTO_GCC。
  grep -qx 'CONFIG_CC_IS_GCC=y' .config || fail "Wyrm 模式必須由 GCC 前端編譯（CONFIG_CC_IS_GCC 不是 y）"
  grep -qx 'CONFIG_LD_IS_LLD=y' .config || fail "Wyrm 模式必須使用 lld（CONFIG_LD_IS_LLD 不是 y；LLVM=$LLVM）"
  LLD_VER=$(sed -n 's/^CONFIG_LLD_VERSION=//p' .config)
  [ "$LLD_VER" -ge 190100 ] 2>/dev/null || fail "Wyrm 模式需要 LLD >= 19.1（目前 CONFIG_LLD_VERSION=${LLD_VER:-0}）"
  GCC_VER=$(sed -n 's/^CONFIG_GCC_VERSION=//p' .config)
  [ "$GCC_VER" -ge 100300 ] 2>/dev/null || fail "Wyrm 模式需要 GCC >= 10.3（目前 CONFIG_GCC_VERSION=${GCC_VER:-0}）"
  grep -qx 'CONFIG_LTO_GCC=y' .config || fail "核心必須啟用 CONFIG_LTO_GCC=y"
  log "Wyrm 工具鏈：CC=$WYRM_CC、LLVM=$LLVM、LLD_VERSION=$LLD_VER、GCC_VERSION=$GCC_VER"
else
  CLANG_VER=$(sed -n 's/^CONFIG_CLANG_VERSION=//p' .config)
  log "CONFIG_CLANG_VERSION=${CLANG_VER:-0}"
  if [ "${CLANG_VER:-0}" -lt 240000 ]; then
    fail "核心必須用 clang 24 以上編譯（目前 CONFIG_CLANG_VERSION=${CLANG_VER:-0}；LLVM=$LLVM）"
  fi
fi

log "Spleen 英數字形自檢（英數＝Spleen、CJK＝cjktty Unifont）"
python3 "$META/ci/fonts/merge-spleen.py" --check \
  lib/fonts/font_cjk_16x16.h lib/fonts/font_cjk_32x32.h \
  "$META/ci/fonts/spleen-8x16.bdf" "$META/ci/fonts/spleen-16x32.bdf" \
  || fail "Spleen 字形自檢失敗"

log "OpenZFS master → 核心內建（--enable-linux-builtin + copy-builtin）"
cd "$ZFSRC"
for p in "$META"/ci/zfs/*.patch; do
  if patch -Np1 -R --dry-run -s < "$p" >/dev/null 2>&1; then
    echo "ZFS 補丁已套用：$(basename "$p")"
  else
    echo "套用 ZFS 補丁：$(basename "$p")"
    patch -Np1 < "$p" || fail "ZFS 補丁套用失敗：$p"
  fi
done
sed -i 's/^Linux-Maximum:.*/Linux-Maximum: 7.4/' META
./autogen.sh
log "核心樹 modules_prepare（OpenZFS configure 需要已準備好的標頭與 scripts）"
(cd "$KSRC" && mk -j"$JOBS" modules_prepare)
log "OpenZFS configure（--with-config=kernel --enable-linux-builtin；$ZFS_ENV）"
if ! env $ZFS_ENV ./configure \
  --with-config=kernel \
  --with-linux="$KSRC" --with-linux-obj="$KSRC" \
  --enable-linux-builtin \
  --prefix=/usr --sysconfdir=/etc --localstatedir=/var; then
  echo "ERROR: OpenZFS configure 失敗（$ZFS_ENV）" >&2
  for f in build/conftest/build.log build/build.log config.log; do
    if [ -s "$f" ]; then
      echo "--- $f（最後 80 行）---" >&2
      tail -n 80 "$f" >&2
    fi
  done
  exit 1
fi
./copy-builtin "$KSRC"

cd "$KSRC"
scripts/config -e ZFS -d ZFS_DEBUG -d ZFS_INJECT_POINTS
mk olddefconfig

log "config 自檢（開機硬項、LTO 模式、PCSPKR 停用、ZFS 內建）"
check_cfg() {
  grep -qxF "$1" .config || fail "config 自檢失敗：$1"
}
for o in CONFIG_BLK_DEV_NVME=y CONFIG_EXT4_FS=y CONFIG_VFAT_FS=y CONFIG_EXFAT_FS=y \
         CONFIG_BPF_SYSCALL=y CONFIG_DEBUG_INFO_BTF=y CONFIG_TUN=m \
         CONFIG_MZEN3=y CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE=y \
         CONFIG_LTO=y \
         CONFIG_SCHED_BORE=y CONFIG_DRM_AMDGPU=m \
         CONFIG_RTW89_8852AE=m CONFIG_IKCONFIG=y \
         CONFIG_USB_NET_DRIVERS=m CONFIG_USB_USBNET=m CONFIG_USB_NET_CDCETHER=m \
         CONFIG_USB_NET_CDC_NCM=m CONFIG_USB_NET_CDC_MBIM=m CONFIG_USB_NET_RNDIS_HOST=m \
         'CONFIG_DEFAULT_TCP_CONG="bbr"' CONFIG_FONT_CJK_16x16=y CONFIG_FONT_CJK_32x32=y \
         CONFIG_ZFS=y \
         CONFIG_NLS_ISO8859_1=m CONFIG_NLS_UTF8=m \
         CONFIG_VLAN_8021Q=m CONFIG_GARP=m CONFIG_MRP=m CONFIG_STP=m CONFIG_LLC=m \
         CONFIG_LENOVO_WMI_HOTKEY_UTILITIES=m \
         CONFIG_SND_HDA_INTEL=m CONFIG_SND_HDA_CODEC_ALC269=m \
         CONFIG_SND_HDA_CODEC_HDMI=m CONFIG_SND_HDA_CODEC_HDMI_GENERIC=m \
         CONFIG_SND_HDA_CODEC_HDMI_ATI=m \
         CONFIG_SND_SOC_AMD_RENOIR=m CONFIG_SND_SOC_AMD_RENOIR_MACH=m \
         CONFIG_SND_SOC_AMD_LEGACY_MACH=m CONFIG_SND_SOC_NAU8821=m \
         CONFIG_GPIOLIB_LEGACY=y; do
  check_cfg "$o"
done
case "$LTO" in
  full) check_cfg CONFIG_CC_IS_CLANG=y; check_cfg CONFIG_LD_IS_LLD=y; check_cfg CONFIG_LTO_CLANG_FULL=y ;;
  gcc)  check_cfg CONFIG_CC_IS_GCC=y;   check_cfg CONFIG_LD_IS_BFD=y;  check_cfg CONFIG_LTO_GCC=y ;;
  wyrm) check_cfg CONFIG_CC_IS_GCC=y;   check_cfg CONFIG_LD_IS_LLD=y;  check_cfg CONFIG_LTO_GCC=y ;;
esac
# 停用的選項在 .config 可能整行不出現（依賴被關時 Kconfig 可能省略），
# 所以檢查「沒有 CONFIG_X=y/m」而不是硬找 not set 行。
for o in PCSPKR_PLATFORM INPUT_PCSPKR SND_PCSP DRM_NOUVEAU SECURITY_SELINUX SECURITY_APPARMOR \
         MEDIA_ANALOG_TV_SUPPORT MEDIA_DIGITAL_TV_SUPPORT MEDIA_RADIO_SUPPORT \
         MEDIA_SUBDRV_AUTOSELECT DVB_CORE MEDIA_TUNER \
         MEDIA_TUNER_MC44S803 MEDIA_TUNER_MT20XX MEDIA_TUNER_SIMPLE \
         MEDIA_TUNER_TDA18271 MEDIA_TUNER_TDA827X MEDIA_TUNER_TDA8290 \
         MEDIA_TUNER_TDA9887 MEDIA_TUNER_TEA5761 MEDIA_TUNER_TEA5767 \
         MEDIA_TUNER_XC2028 MEDIA_TUNER_XC4000 MEDIA_TUNER_XC5000 VIDEO_IR_I2C \
         SND_HDA_CODEC_ALC260 SND_HDA_CODEC_ALC262 SND_HDA_CODEC_ALC268 \
         SND_HDA_CODEC_ALC662 SND_HDA_CODEC_ALC680 SND_HDA_CODEC_ALC861 \
         SND_HDA_CODEC_ALC861VD SND_HDA_CODEC_ALC880 SND_HDA_CODEC_ALC882 \
         SND_HDA_CODEC_HDMI_SIMPLE SND_HDA_CODEC_HDMI_INTEL \
         SND_HDA_CODEC_HDMI_NVIDIA SND_HDA_CODEC_HDMI_NVIDIA_MCP \
         SND_HDA_CODEC_HDMI_TEGRA \
         SND_SOC_MAX98357A SND_SOC_MAX98388 SND_SOC_NAU8825 SND_SOC_RL6231 \
         SND_SOC_RT1019 SND_SOC_RT5682 SND_SOC_RT5682_I2C SND_SOC_RT5682S \
         KVM_INTEL BT_INTEL_PCIE NET_SELFTESTS STEAL_GOVERNOR TDX_HOST_SERVICES \
         SND_SOC_SOF_DEBUG_PROBES SND_SOC_AMD_ACP3x SND_SOC_AMD_ACP5x \
         SND_SOC_AMD_ACP6x SND_SOC_AMD_PS SND_SOC_AMD_ACP7X \
         SND_SOC_AMD_ACP63_TOPLEVEL SND_AMD_SOUNDWIRE_ACPI \
         SND_SOC_SOF_AMD_VANGOGH SND_SOC_SOF_AMD_REMBRANDT \
         SND_SOC_SOF_AMD_ACP63 SND_SOC_SOF_AMD_ACP70 SND_SOC_SOF_AMD_ACP7X \
         SND_SOC_SOF_AMD_SOUNDWIRE_LINK_BASELINE SND_SOC_SOF_AMD_SOUNDWIRE \
         SOUNDWIRE SOUNDWIRE_AMD I2C_MUX ACPI_TAD MXM_WMI AMD_ATL VIRTIO_FS \
         USB_NET_AX8817X USB_NET_AX88179 USB_NET_NET1080 USB_NET_ZAURUS \
         ACPI_MDIO FWNODE_MDIO PHYLIB PHYLINK AX88796B_PHY \
         ACPI_NHLT SND_INTEL_NHLT SND_INTEL_SOUNDWIRE_ACPI USB_RTL8153_ECM MII; do
  if grep -qE "^CONFIG_${o}=" .config; then
    fail "config 自檢失敗：CONFIG_${o} 應停用"
  fi
done
echo "PCSPKR 相關 .config："; grep -E 'PCSPKR|SND_PCSP' .config || true
for o in DRM_NOUVEAU SECURITY_SELINUX SECURITY_APPARMOR; do
  grep -E "^(# )?CONFIG_${o}( |=" .config || echo "CONFIG_${o}：未設定"
done
grep -q 'march=znver3' scripts/Makefile.x86 || fail "scripts/Makefile.x86 無 znver3 映射"
if [ "$EMBED" = 1 ]; then
  grep -qxF "CONFIG_INITRAMFS_SOURCE=\"$ROOTFS_DIR\"" .config \
    || fail "內嵌 rootfs 設定遺失（CONFIG_INITRAMFS_SOURCE）"
  grep -qxF 'CONFIG_EXTRA_FIRMWARE="amd-ucode/microcode_amd_fam19h.bin"' .config \
    || fail "內嵌 microcode 設定遺失（CONFIG_EXTRA_FIRMWARE）"
  grep -qxF 'CONFIG_MICROCODE=y' .config || fail "CONFIG_MICROCODE 未啟用"
fi

log "編譯核心（$MK_ARGS + LTO=$LTO + KCFLAGS=-O3｜先 vmlinux 再 modules 再 bzImage，避免連結時還並行編譯）"
mk -j"$JOBS" KCFLAGS=-O3 vmlinux
# Wyrm 模式的模組連結要跑 lto1 → libplugin → clang/lld，單一 amdgpu.ko 就吃很多記憶體；
# 以 -j$(nproc) 並行連結多個模組曾讓 runner 直接失聯、連日誌都遺失（run 51964098477）。
# 限縮並行度換取穩定（xiaoxin 上是序列連結完整通過）。
MOD_JOBS=$JOBS
[ "$LTO" = wyrm ] && MOD_JOBS=1
log "模組連結並行度：-j$MOD_JOBS（JOBS=$JOBS）"
mk -j"$MOD_JOBS" KCFLAGS=-O3 modules
mk -j"$JOBS" KCFLAGS=-O3 bzImage

log "產物自檢（ZFS 內建符號）"
# GCC LTO 會把只被內部呼叫的全域函式 inline／改名，zfs_init 不一定以原名留在
# System.map（run 51637517474：GCC LTO 建置成功、bzImage ready，但 grep
# ' zfs_init$' 失敗）。改統計所有含 zfs 的符號（clang 版 4215 個），避免誤判。
zfs_syms=$(grep -cE ' [A-Za-z0-9_.]*zfs[A-Za-z0-9_.]*$' System.map || true)
log "System.map 內 ZFS 相關符號數：${zfs_syms:-0}（zfs_init：$(grep -c ' zfs_init' System.map || true)）"
[ "${zfs_syms:-0}" -gt 100 ] || fail "System.map 內 ZFS 符號只有 ${zfs_syms:-0} 個（ZFS 沒編進核心）"
[ -s arch/x86/boot/bzImage ] || fail "找不到 arch/x86/boot/bzImage（bzImage 沒產生）"

log "安裝 staging（image／modules／headers）"
rm -rf "$STAGE"
mkdir -p "$STAGE/img/boot" "$STAGE/mods"
install -D -m644 arch/x86/boot/bzImage "$STAGE/img/boot/vmlinuz-$KREL"
install -D -m644 System.map "$STAGE/img/boot/System.map-$KREL"
install -D -m600 .config "$STAGE/img/boot/config-$KREL"
make INSTALL_MOD_PATH="$STAGE/mods" INSTALL_MOD_STRIP=1 modules_install
rm -f "$STAGE/mods/lib/modules/$KREL/build" "$STAGE/mods/lib/modules/$KREL/source"
rm -rf "$STAGE/mods/lib/modules/$KREL/extra"

# headers 套件：外部模組（nvidia 專有驅動等）編譯所需的最小完整樹。
# 實測 xiaoxin 上編譯 hello.ko 的最小集合：include／scripts／arch/x86/include／
# arch/x86/Makefile／tools/objtool／Makefile／.config／Module.symvers。
HDR="$STAGE/hdr/usr/src/linux-headers-$KREL"
mkdir -p "$HDR/arch/x86" "$HDR/tools" "$STAGE/hdr/lib/modules/$KREL"
cp -a include scripts "$HDR/"
cp -a arch/x86/include arch/x86/Makefile "$HDR/arch/x86/"
cp -a tools/objtool "$HDR/tools/"
cp -a Makefile .config Module.symvers "$HDR/"
ln -sfn "/usr/src/linux-headers-$KREL" "$STAGE/hdr/lib/modules/$KREL/build"
ln -sfn "/usr/src/linux-headers-$KREL" "$STAGE/hdr/lib/modules/$KREL/source"

log "staging 自檢"
[ -s "$STAGE/img/boot/vmlinuz-$KREL" ] || fail "缺 vmlinuz-$KREL"
[ -s "$STAGE/img/boot/config-$KREL" ] || fail "缺 config-$KREL"
[ -s "$STAGE/mods/lib/modules/$KREL/modules.dep" ] || fail "缺 modules.dep"
if find "$STAGE/mods" \( -name 'pcspkr*' -o -name 'snd-pcsp*' \) -print -quit | grep -q .; then
  fail "modules 內仍有 pcspkr／snd-pcsp"
fi
[ -x "$HDR/scripts/mod/modpost" ] || fail "headers 缺 scripts/mod/modpost"
[ -x "$HDR/tools/objtool/objtool" ] || fail "headers 缺 tools/objtool/objtool"
[ -s "$HDR/Module.symvers" ] || fail "headers 缺 Module.symvers"
[ -L "$STAGE/hdr/lib/modules/$KREL/build" ] || fail "headers 缺 build 符號連結"

# apk 版本：AUR 風格 X.Y.rN.g<7位hash>（見 apk-version.py）
KCOMMIT=$(git -C "$KSRC" rev-parse --short=7 HEAD 2>/dev/null || true)
APK_VER=$(python3 "$META/ci/apk-version.py" "$KREL" "$KV" "${APK_REV:-1}" "$KCOMMIT")
echo "apk_version=$APK_VER"
printf 'KERNEL_RELEASE=%s\nKERNEL_VERSION=%s\nAPK_VERSION=%s\nKCOMMIT=%s\nLTO=%s\nROOTFS_SHA=%s\nUCODE_SHA=%s\n' \
  "$KREL" "$KV" "$APK_VER" "$KCOMMIT" "$LTO" \
  "${ROOTFS_SHA:-none}" "${UCODE_SHA:-none}" > "$STAGE/info.txt"
log "建置完成：$KREL／apk $APK_VER"
