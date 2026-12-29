#!/bin/sh
# 建置精簡 ZBM（ZFSBootMenu）UEFI bundle，全部核心皆走 Wyrm＋GCC＋Clang＋LLVM＋LLD＋LTO。
#
# 用法：build-zbm.sh <meta-dir> <kernel-src> <zfs-src> <zbm-src> <out-efi>
#   meta-dir   ：本倉檢出（ci/、config/）
#   kernel-src ：7.4 zen1th 快照（與系統核心同一份，套用相同 GCC LTO 補丁）
#   zfs-src    ：OpenZFS master（尚未 copy-builtin）
#   zbm-src    ：Capricornus007/zfsbootmenu xiaoxin-single 分支
#   out-efi    ：輸出 ZFSBootMenu-slim.EFI
#
# 與系統核心的差異：ZBM 只用 host-only 驅動，關閉音效／GPU／USB 網路／BPF／debug，
# 不內嵌系統 dracut rootfs；ZBM initramfs 以 mkinitcpio miser + busybox 精簡，
# 由 generate-zbm 打成單一 .EFI（.linux + .initrd + .cmdline + EFI stub）。
set -eu

META=${1:?meta-dir}
KSRC=${2:?kernel-src}
ZFSRC=${3:?zfs-src}
ZBMSRC=${4:?zbm-src}
OUT=${5:?out-efi}
JOBS=${JOBS:-4}
WYRM_CC=${WYRM_CC:-wyrm-cc}
LLVM=${LLVM:-/opt/llvm24-dist/bin/}
LOCALVERSION=${ZEN1TH_LOCALVERSION:--zen1th}

log() { echo "=== [$(date -u +%H:%M:%S)] $* ==="; }
fail() { echo "ERROR: $*" >&2; exit 1; }
mk() { make LLVM="$LLVM" CC="$WYRM_CC" "$@"; }

# ---- 1. 核心樹：與系統核心同版本、同 Wyrm 工具鏈，僅 Kconfig 大幅精簡 ----
cd "$KSRC"
log "ZBM 核心：zen1th 快照 $(git rev-parse HEAD)"
echo "${LOCALVERSION}-zbm" > localversion.20-pkgname

# 與 build-apk.sh 同因：Wyrm 單一 TU 模式編壞 bzImage 解壓器（zstd corrupt／xz 卡死），
# 只把開機前解壓器改用 clang 24 原生編譯，ZBM 核心本體仍 100% Wyrm 全套。
if ! grep -q 'WYRM_NATIVE_DECOMPRESSOR' arch/x86/boot/compressed/Makefile; then
  sed -i '1i override CC := clang # WYRM_NATIVE_DECOMPRESSOR' arch/x86/boot/compressed/Makefile
fi

GLP="$META/ci/gcc-lto-7.4.patch"
[ -s "$GLP" ] || fail "找不到 GCC LTO 補丁：$GLP"
if patch -Np1 -R --dry-run -s < "$GLP" >/dev/null 2>&1; then
  echo "GCC LTO 補丁已套用"
else
  patch -Np1 < "$GLP" || fail "GCC LTO 補丁套用失敗"
fi

# 與 build-apk.sh 相同的 Kconfig 可設定性修正（GPIOLIB_LEGACY／SOF probes 等），
# 這裡全程不用音效與 SOF，仍先移除 select 避免 olddefconfig 拉進不需要的依賴。
python3 - "$KSRC/sound/soc/sof/amd/Kconfig" "$KSRC/sound/soc/sof/amd/Makefile" <<'PY'
import pathlib, sys
k, m = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
s = k.read_text()
if "\tselect SND_SOC_SOF_ACP_PROBES\n" in s:
    k.write_text(s.replace("\tselect SND_SOC_SOF_ACP_PROBES\n", "", 1))
s = m.read_text()
if "acp-common.o" in s and "acp-probes.o" not in s:
    s = s.replace("snd-sof-amd-acp-objs := acp-common.o",
                  "snd-sof-amd-acp-objs := acp-common.o acp-probes.o", 1)
    m.write_text(s)
PY

log "ZBM 核心：tinyconfig + 必要 host-only 驅動 + Wyrm/LTO/ZFS"
mk tinyconfig
scripts/config -e 64BIT -e SMP -e X86_64 -e PCI -e PCI_MSI -e ACPI \
  -e ACPI_EFI -e ACPI_TABLE_UPGRADE -e EFI -e EFI_STUB -e EFI_EARLYCON \
  -e BLK_DEV_INITRD -e RD_XZ -e RD_ZSTD -e RD_GZIP -e INITRAMFS_COMPRESSION_XZ \
  -e MICROCODE -e EXPERT \
  -e BLOCK -e BLK_DEV -e BLK_DEV_NVME -e NVME_CORE -e PARTITION_ADVANCED -e EFI_PARTITION \
  -e USB -e USB_XHCI_HCD -e USB_STORAGE -e USB_HID \
  -e INPUT -e INPUT_KEYBOARD -e KEYBOARD_ATKBD -e HID -e HID_GENERIC -e HID_USB \
  -e VT -e VT_CONSOLE -e FONT -e FONT_8x16 -e FB -e FB_EFI -e FB_SIMPLE \
  -e FRAMEBUFFER_CONSOLE -e UNIX -e PROC_FS -e SYSFS -e TMPFS -e DEVTMPFS \
  -e BINFMT_ELF -e MULTIUSER -e FILESYSTEM -e KEXEC -e BLK_DEV_BSG \
  -e FW_LOADER -e CRC32 -e CRC64 -e ZLIB_DEFLATE -e ZLIB_INFLATE \
  -e CRYPTO -e CRYPTO_SHA256 -e CRYPTO_SHA512 -e CRYPTO_AES -e CRYPTO_AES_X86_64 \
  -e CRYPTO_GCM -e CRYPTO_CCM -e CRYPTO_BLAKE3 \
  -e CRYPTO_DEFLATE \
  -d DEBUG_INFO -d DEBUG_INFO_BTF -d BPF -d BPF_SYSCALL -d SOUND -d DRM \
  -d MEDIA_SUPPORT -d WLAN -d BT -d INET -d IPV6 -d NETFILTER
scripts/config -d LTO_CLANG_FULL -d LTO_CLANG_THIN -d LTO_CLANG_THIN_DIST \
  -d LTO_NONE -e LTO_GCC -d DEBUG_INFO_BTF_MODULES
# 2026-12-28：本體從預設的 gzip 改 xz，和系統核心一致（開機端解壓支援已內建）。
scripts/config -e KERNEL_XZ -d KERNEL_GZIP
scripts/config -e CC_OPTIMIZE_FOR_PERFORMANCE -d CC_OPTIMIZE_FOR_SIZE

# 內嵌 AMD fam19h microcode（與系統核心同一份，sha256 鎖定）
UCODE_SHA=125fd67aa83e31e959a818906bc6581e0e3b9bc3fa348e175052cecacb495f2d
FW_DIR=/tmp/zbm-firmware
rm -rf "$FW_DIR" /tmp/microcode_amd_fam19h.bin
curl -fsSL --retry 3 --max-time 300 -o /tmp/microcode_amd_fam19h.bin \
  "https://github.com/Capricornus007/repo/releases/download/current-apk-repo/microcode_amd_fam19h.bin" \
  || fail "下載 microcode 失敗"
printf '%s  /tmp/microcode_amd_fam19h.bin\n' "$UCODE_SHA" | sha256sum -c - \
  || fail "microcode sha256 不符"
mkdir -p "$FW_DIR/amd-ucode"
cp /tmp/microcode_amd_fam19h.bin "$FW_DIR/amd-ucode/microcode_amd_fam19h.bin"
scripts/config --set-str EXTRA_FIRMWARE "amd-ucode/microcode_amd_fam19h.bin"
scripts/config --set-str EXTRA_FIRMWARE_DIR "$FW_DIR"
mk olddefconfig

KREL=$(mk -s kernelrelease)
log "ZBM 核心版本：$KREL（CC=$(sed -n 's/^CONFIG_CC_VERSION_TEXT=//p' .config)）"
grep -qx 'CONFIG_CC_IS_GCC=y' .config || fail "ZBM 核心非 GCC 前端"
grep -qx 'CONFIG_LD_IS_LLD=y' .config || fail "ZBM 核心非 LLD"
grep -qx 'CONFIG_LTO_GCC=y' .config || fail "ZBM 核心非 LTO_GCC"
grep -qx 'CONFIG_KEXEC=y' .config || fail "ZBM 核心未開 KEXEC"

# OpenZFS 內建（copy-builtin 才會把 CONFIG_ZFS=y 寫進 .config）
cd "$ZFSRC"
for p in "$META"/ci/zfs/*.patch; do
  if patch -Np1 -R --dry-run -s < "$p" >/dev/null 2>&1; then
    echo "ZFS 補丁已套用：$(basename "$p")"
  else
    patch -Np1 < "$p" || fail "ZFS 補丁套用失敗：$p"
  fi
done
sed -i 's/^Linux-Maximum:.*/Linux-Maximum: 7.4/' META
./autogen.sh
# tinyconfig 沒開 CONFIG_MODULES，Makefile 的 modules_prepare 目標不存在（make 會靜默略過），
# 故用永遠存在的 prepare 產生 include/generated/utsrelease.h 供 OpenZFS configure 讀取。
(cd "$KSRC" && mk -j"$JOBS" prepare)
if ! env KERNEL_LLVM="$LLVM" KERNEL_CC="$WYRM_CC" ./configure \
  --with-config=kernel --with-linux="$KSRC" --with-linux-obj="$KSRC" \
  --enable-linux-builtin --prefix=/usr --sysconfdir=/etc --localstatedir=/var; then
  tail -n 80 config.log >&2
  fail "OpenZFS configure 失敗"
fi
./copy-builtin "$KSRC"

cd "$KSRC"
scripts/config -e ZFS -d ZFS_DEBUG -d ZFS_INJECT_POINTS
mk olddefconfig
grep -qx 'CONFIG_ZFS=y' .config || fail "copy-builtin 後 ZFS 未啟用"
log "編譯 ZBM 核心（$JOBS jobs，無模組）"
mk -j"$JOBS" KCFLAGS=-O3 bzImage
[ -s arch/x86/boot/bzImage ] || fail "ZBM bzImage 未產生"
log "ZBM bzImage 大小：$(stat -c %s arch/x86/boot/bzImage) B"
ZBM_BZIMAGE="$KSRC/arch/x86/boot/bzImage"

# ---- 2. 安裝 ZBM 使用者態與 mkinitcpio 零件 ----
cd "$ZBMSRC"
log "安裝 ZBM 執行環境（ $(git rev-parse --short=7 HEAD) ）"
# mkinitcpio 與 busybox／fzf／kexec-tools／systemd stub 由 workflow 預裝；
# make install 直接裝到 /usr/lib/initcpio、/usr/share/zfsbootmenu、/etc/zfsbootmenu。
make install PREFIX=/usr || fail "ZBM make install 失敗"

cat > /etc/mkinitcpio.conf <<'EOF'
MODULES=()
BINARIES=()
FILES=()
HOOKS=(base udev zfsbootmenu)
COMPRESSION="xz"
COMPRESSION_OPTIONS=(-9)
EOF
# 告知 ZBM 接受無外部 initramfs 的單一內核檔（寫進 /etc/zfsbootmenu.conf）
cat > /etc/zfsbootmenu/dracut.conf.d/zbm-single.conf <<'EOF'
zfsbootmenu_allow_no_initramfs=1
zfsbootmenu_allow_no_modules=1
EOF
export zfsbootmenu_allow_no_initramfs=1
export zfsbootmenu_allow_no_modules=1
export ZBM_ALLOW_NO_MODULES=1
export zfsbootmenu_miser=yes

# Arch 官方 repo 沒有 zfs-utils（在 AUR）；直接取 xiaoxin 上已驗證的
# OpenZFS 2.4.99 strip 後的 zfs/zpool/zdb/mount.zfs 與四個 lib（sha256 鎖定）。
ZUSER_SHA=f1e0275d766fc3384c895265bfbfaa5fd06f5e38dfd524f8f324473fa10c22f0
curl -fsSL --retry 3 --max-time 300 -o /tmp/zfs-userspace-static.tar.zst \
  "https://github.com/Capricornus007/repo/releases/download/current-apk-repo/zfs-userspace-static.tar.zst" \
  || fail "下載 zfs userspace 失敗"
printf '%s  /tmp/zfs-userspace-static.tar.zst\n' "$ZUSER_SHA" | sha256sum -c - \
  || fail "zfs userspace sha256 不符"
tar --zstd -xf /tmp/zfs-userspace-static.tar.zst -C /
for b in zfs zpool zdb mount.zfs; do [ -x "/usr/bin/$b" ] || fail "缺 /usr/bin/$b"; done

log "產出精簡 ZBM initramfs（mkinitcpio miser + busybox，ZFS 已內建無模組）"
# mkinitcpio 要求 /lib/modules/$KERNELVERSION 存在；ZBM 核心無可載入模組，給空目錄與空 modules.dep。
mkdir -p "/lib/modules/$KREL"
: > "/lib/modules/$KREL/modules.dep"
# mkinitcpio 可能因 _builderrors（ldd 探測到 not found）回非零但仍產出 initramfs；
# 不直接以回傳碼判定，改為解開 initramfs 逐檔 ldd 驗證，精確揪出缺失動態庫。
KERNELVERSION="$KREL" mkinitcpio -g /tmp/zbm-initramfs.img -k "$ZBM_BZIMAGE" \
  || echo "WARNING: mkinitcpio 回非零，繼續檢查 initramfs 完整性"
[ -s /tmp/zbm-initramfs.img ] || fail "mkinitcpio 未產出 initramfs"
stat -c 'ZBM initramfs：%s B' /tmp/zbm-initramfs.img
rm -rf /tmp/zbm-rootfs-check
mkdir -p /tmp/zbm-rootfs-check
# mkinitcpio 產出的是「串接資料流」：可能多段 newc cpio，段與段之間夾 zstd/gzip/xz
# 壓縮的 cpio（核心 init/initramfs.c 就是這樣逐段解析）。用 unpack-initramfs.py
# 照核心順序解，不再用單一解壓器猜格式（run 52221483054 的教訓）。
python3 "$META/ci/unpack-initramfs.py" /tmp/zbm-initramfs.img /tmp/zbm-rootfs-check || {
  od -An -tx1 -N16 /tmp/zbm-initramfs.img
  fail "解開 ZBM initramfs 失敗"
}
[ -x /tmp/zbm-rootfs-check/init ] || fail "ZBM initramfs 缺 /init"
for f in zfs zpool zdb mount.zfs; do
  [ -x "/tmp/zbm-rootfs-check/usr/bin/$f" ] || fail "ZBM initramfs 缺 /usr/bin/$f"
done
missing=0
for f in $(find /tmp/zbm-rootfs-check -type f); do
  if lddout="$(ldd "$f" 2>/dev/null)"; then
    if echo "$lddout" | grep -q 'not found'; then
      echo "缺失動態庫：$f"; echo "$lddout" | grep 'not found'; missing=1
    fi
  fi
done
[ "$missing" -eq 0 ] || fail "ZBM initramfs 內有缺失動態庫"
log "ZBM initramfs 完整性與動態庫檢查通過"

# ---- 3. 包成單一 UEFI bundle ----
STUB=/usr/lib/systemd/boot/efi/linuxx64.efi.stub
[ -s "$STUB" ] || fail "找不到 EFI stub：$STUB"
[ -r /etc/os-release ] || cp /usr/lib/os-release /etc/os-release
printf '%s' 'zbm.timeout=3 quiet loglevel=4' > /tmp/zbm-cmdline.txt
log "組裝 UEFI bundle"
objcopy \
  --add-section .osrel=/etc/os-release --change-section-vma .osrel=0x20000 \
  --add-section .cmdline=/tmp/zbm-cmdline.txt --change-section-vma .cmdline=0x30000 \
  --add-section .linux="$ZBM_BZIMAGE" --change-section-vma .linux=0x40000 \
  --add-section .initrd=/tmp/zbm-initramfs.img --change-section-vma .initrd=0x3000000 \
  "$STUB" "$OUT" || fail "objcopy 組裝 EFI 失敗"
stat -c 'ZBM EFI：%s B' "$OUT"
[ "$(stat -c %s "$OUT")" -lt 52428800 ] || fail "ZBM EFI 超過 50 MB"
log "完成：$OUT"
