# Maintainer: Capricornus007 <sihaogang at gmail dot com>
# linux-zen1th —— 一切去尖端：
#   基座 = linux-next（torvalds next 尖端，merge-bot 每日合入；補丁全部已合入整合分支）
#   ⊕ BORE（CachyOS sched 補丁）⊕ zen-kernel ⊕ xanmod ⊕ cjktty
#   編譯工具鏈 = clang + lld + ThinLTO（LLVM=1；取代 GCC -O3）
#   主控台字型：CJK = cjktty 的 Unifont（16x16／32x32），英數 = Spleen
#                 （merge-bot 用 ci/fonts/merge-spleen.py 併入，prepare 再自檢）
#   外加 ZFS 核心模組（OpenZFS + Linux 7.4 適配補丁，獨立 split 套件）
#   編譯目標 znver3（用戶 CPU：Ryzen 5 5600U / Zen 3，2026-11-09 定案；
#                     lfs-pacman 的 91 包 64/32 位也是同一個目標）
#   模組精簡 = localmodconfig（ci/lsmod.list）＋ config/keep.fragment 硬需求補回
# 來源 = 本倉 zen1th 整合分支（merge-bot.yml 維護，衝突即紅、絕不假裝成功）
_pkgbase=linux-zen1th
pkgbase=$_pkgbase
pkgname=("$_pkgbase" "$_pkgbase-headers" "$_pkgbase-zfs")
_RepoOwner=Capricornus007
_integration_branch=zen1th
_zfscommit=085295464d51469991162079372b26e5214a1466
_zfsver=2.4.99
_zfsdir="zfs-${_zfscommit}"
pkgver=0.r0.g0000000
pkgrel=1
pkgdesc="The Linux -next kernel with BORE, Zen, XanMod and cjktty optimizations; znver3, hw-trimmed"
arch=(x86_64)
url="https://github.com/$_RepoOwner/linux-zen1th"
license=(GPL2)
makedepends=(git bc flex bison openssl python perl rsync cpio kmod zstd
             clang lld llvm pahole libtirpc)
options=(!debug)
source=(
  "git+https://github.com/$_RepoOwner/linux-zen1th.git#branch=$_integration_branch"
  # OpenZFS 指定 commit（2.4.99 master，ci/zfs 三補丁即針對此版測試）
  "zfs-${_zfscommit}.tar.gz::https://github.com/openzfs/zfs/archive/${_zfscommit}.tar.gz"
)
sha256sums=('SKIP'
            '455324fde4380e6f0f6652a820414f6bb6b1757ca00085b0f0ff61f38302cc88')
_srcname=linux-zen1th

pkgver() {
  cd "$srcdir/$_srcname"
  # zen1th 是無上游歷史的快照分支（見 merge-bot.yml：整包推 next 史會 500），
  # describe/rev-list --count 都失去意義。版本用「核心版本.r<UTC日期>.g<快照sha>」：
  # 每日構建自然遞增、跨快照鏈重開也單調，pacman 升級排序安全。
  # .scm_version 存整合時的真實 next commit（追溯用，不進版本號）。
  local kv
  kv=$(make -s kernelversion | tr -d '-')
  printf '%s.r%s.g%s' "$kv" "$(date -u +%Y%m%d)" "$(git rev-parse --short HEAD)"
}

prepare() {
  cd "$_srcname"
  echo "=== zen1th prepare @ $(git rev-parse --short HEAD) ==="
  echo "-zen1th" > localversion.20-pkgname

  echo "--- config：用戶機底 + localmodconfig 精簡 + KEEP 補回 + znver3 ---"
  cp config/zen1th-x86_64.baseconfig .config
  make LLVM=1 LSMOD=ci/lsmod.list localmodconfig
  local opt line
  while IFS= read -r line; do
    case "$line" in
      CONFIG_*=y)  opt=${line#CONFIG_}; opt=${opt%%=y}; scripts/config -e "$opt";;
      CONFIG_*=m)  opt=${line#CONFIG_}; opt=${opt%%=m}; scripts/config -m "$opt";;
      '# CONFIG_'*' is not set') opt=${line#'# CONFIG_'}; opt=${opt%% is not set}; scripts/config -d "$opt";;
    esac
  done < config/keep.fragment
  # znver3（2026-11-09 用戶定案：內核與 lfs-pacman 的 91 包一起對準本機 Zen 3）。
  # 2026-11-26 上游重構：x86-64 CPU 選擇變成 choice（X86_NATIVE_CPU/MK8/…/MZEN3/…/GENERIC_CPU），
  # march 映射移入 scripts/Makefile.x86（MZEN3 → -march=znver3 + Rust -Ctarget-cpu=znver3）。
  # 舊 hack（改 arch/x86/Makefile 的 else 分支）已無對象，sed 會靜默 no-op，
  # 且 X86_NATIVE_CPU 變成 choice 成員後 scripts/config -d 壓不住 olddefconfig 的
  # choice 默認回選（run 45729943004 自檢實錘）。正路＝直接選 MZEN3。
  scripts/config -d X86_NATIVE_CPU -d MZEN4 -e MZEN3
  # v2.25：套件線開 -O3，內核同步。官方 linux-next init/Kconfig 只有
  # CC_OPTIMIZE_FOR_PERFORMANCE(-O2) 與 CC_OPTIMIZE_FOR_SIZE(-Os)，
  # 沒有 CC_OPTIMIZE_FOR_PERFORMANCE_O3（那是 CachyOS/zen 補丁），
  # 所以用官方支援的 KCFLAGS（top Makefile:1224 `KBUILD_CFLAGS += $(KCFLAGS)`
  # 排在 CONFIG 的 -O2 之後，會蓋過去），見 build()。
  scripts/config -e CC_OPTIMIZE_FOR_PERFORMANCE -d CC_OPTIMIZE_FOR_SIZE
  # 2026-12-22：改 clang + lld + ThinLTO（LLVM=1）。LTO 選項只有 LTO_CLANG_*，
  # GCC 工具鏈下 olddefconfig 會落回 LTO_NONE；現在顯式打開 ThinLTO（建置快、
  # 記憶體低於 FullLTO，本機實測編譯與開機正常）。
  scripts/config -e LTO_CLANG_THIN -d LTO_NONE -d LTO_CLANG_FULL
  scripts/config -e SCHED_BORE -e CACHY -e IKCONFIG -e IKCONFIG_PROC -e DEBUG_INFO_BTF
  make LLVM=1 olddefconfig

  echo "--- Spleen 英數字形自檢（英數＝Spleen、CJK＝cjktty Unifont）---"
  python3 ci/fonts/merge-spleen.py --check \
    lib/fonts/font_cjk_16x16.h lib/fonts/font_cjk_32x32.h \
    ci/fonts/spleen-8x16.bdf ci/fonts/spleen-16x32.bdf \
    || { echo "Spleen 字形自檢失敗"; exit 1; }

  echo "--- 開機硬項自檢（任一不符即停，絕不產出開不了機的包）---"
  local o
  for o in CONFIG_BLK_DEV_NVME=y CONFIG_EXT4_FS=y CONFIG_VFAT_FS=y CONFIG_EXFAT_FS=y \
           CONFIG_BPF_SYSCALL=y CONFIG_DEBUG_INFO_BTF=y "CONFIG_TUN=m" \
           CONFIG_MZEN3=y CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE=y \
           CONFIG_CC_IS_CLANG=y CONFIG_LD_IS_LLD=y CONFIG_LTO_CLANG_THIN=y \
           CONFIG_SCHED_BORE=y CONFIG_DRM_AMDGPU=m \
           CONFIG_RTW89_8852AE=m CONFIG_IKCONFIG=y \
           CONFIG_USB_NET_DRIVERS=m CONFIG_USB_USBNET=m CONFIG_USB_NET_CDCETHER=m \
           CONFIG_USB_NET_CDC_NCM=m CONFIG_USB_NET_CDC_MBIM=m CONFIG_USB_NET_RNDIS_HOST=m \
           "CONFIG_DEFAULT_TCP_CONG=\"bbr\"" CONFIG_FONT_CJK_16x16=y CONFIG_FONT_CJK_32x32=y; do
    grep -qx "$o" .config || { echo "config 自檢失敗：$o"; exit 1; }
  done
  # znver3 落地自檢（映射在 scripts/Makefile.x86，2026-11-26 上游重構後的新位置）
  grep -q 'march=znver3' scripts/Makefile.x86 || { echo "自檢失敗：scripts/Makefile.x86 無 znver3 映射"; exit 1; }
}

build() {
  cd "$_srcname"
  # KCFLAGS 由 top Makefile 加在 KBUILD_CFLAGS 尾端，蓋掉 CONFIG 的 -O2。
  make -j"${JOBS:-4}" LLVM=1 KCFLAGS=-O3

  echo "--- ZFS 核心模組（OpenZFS $_zfsver + Linux 7.4 適配補丁）---"
  cd "$srcdir/$_zfsdir"
  local p
  for p in "$srcdir/$_srcname"/ci/zfs/*.patch; do
    if patch -Np1 -R --dry-run -s < "$p" >/dev/null 2>&1; then
      echo "ZFS 補丁已套用：$(basename "$p")"
    else
      echo "套用 ZFS 補丁：$(basename "$p")"
      patch -Np1 < "$p" || { echo "ZFS 補丁套用失敗：$p"; exit 1; }
    fi
  done
  # OpenZFS META 宣告支援到 7.3；只放寬版本上限宣告，不改原始碼語意
  sed -i 's/^Linux-Maximum:.*/Linux-Maximum: 7.4/' META
  ./autogen.sh
  # 只建核心模組（不建 userland／不裝 zpool 等指令）
  KERNEL_LLVM=1 ./configure --with-config=kernel \
    --with-linux="$srcdir/$_srcname" --with-linux-obj="$srcdir/$_srcname" \
    --prefix=/usr --sysconfdir=/etc --localstatedir=/var
  make -j"${JOBS:-4}" LLVM=1
}

package_linux-zen1th() {
  depends=(coreutils kmod)
  optdepends=('linux-zen1th-headers: headers for external modules')
  provides=("linux" "kernel")
  conflicts=(linux)
  cd "$_srcname"
  local release; release=$(make -s kernelrelease)
  make INSTALL_MOD_PATH="$pkgdir" INSTALL_MOD_STRIP=1 modules_install
  # 不用 make install：7.4 的 scripts/install.sh 走 arch/x86/boot/install.sh，
  # 產出「無版本後綴」的 boot/vmlinuz 且結尾試圖跑 LILO（run 42443660615 實測，
  # 自检找 vmlinuz-* 找不到直接紅）。bzImage 直接擺放、帶版本名，GRUB 路徑固定。
  install -D -m644 arch/x86/boot/bzImage "$pkgdir/boot/vmlinuz-$release"
  install -D -m644 System.map "$pkgdir/boot/System.map-$release"
  install -D -m600 .config "$pkgdir/boot/config-$release"
}

package_linux-zen1th-headers() {
  pkgdesc="Headers and scripts for $pkgbase kernel"
  depends=(elfutils)
  provides=("linux-headers")
  cd "$_srcname"
  local release; release=$(make -s kernelrelease)
  make headers_install INSTALL_HDR_PATH="$pkgdir/usr"
  # DKMS／外部模組需要的是「已 configure 的內核編譯樹」，不是只有 UAPI headers。
  # 之前只裝 usr/include，NVIDIA DKMS 找不到 include/generated、Module.symvers、
  # scripts 與 arch/x86，必然編不過。這裡照 Arch linux-headers 的佈局安裝：
  #   /usr/src/linux-headers-<release>/
  #   /usr/lib/modules/<release>/build -> 上述目錄
  install -d "$pkgdir/usr/src/linux-headers-$release"
  tar -cf - \
    --exclude='.git' --exclude='*.o' --exclude='*.ko' --exclude='*.ko.*' \
    --exclude='*.cmd' --exclude='*.a' --exclude='*.mod' --exclude='*.mod.c' \
    --exclude='modules.order' --exclude='.tmp_*' \
    --exclude='vmlinux' --exclude='vmlinux.o' --exclude='System.map' \
    --exclude='arch/x86/boot/bzImage' \
    Makefile Kconfig .config Module.symvers arch block certs crypto drivers fs \
    init io_uring kernel lib mm net rust samples scripts security sound tools usr virt \
    | tar -xf - -C "$pkgdir/usr/src/linux-headers-$release"
  install -d "$pkgdir/usr/lib/modules/$release"
  ln -sfn "/usr/src/linux-headers-$release" "$pkgdir/usr/lib/modules/$release/build"
  ln -sfn "/usr/src/linux-headers-$release" "$pkgdir/usr/lib/modules/$release/source"
}

package_linux-zen1th-zfs() {
  pkgdesc="OpenZFS $_zfsver kernel modules for $pkgbase"
  depends=("$_pkgbase=$pkgver-$pkgrel")
  provides=("zfs" "zfs-kmod=$_zfsver")
  conflicts=("zfs-kmod")
  install=ci/linux-zen1th-zfs.install
  cd "$_srcname"
  local release; release=$(make -s kernelrelease)
  local moddir="$pkgdir/usr/lib/modules/$release/extra"
  install -d "$moddir"
  local m ko
  for m in spl zfs; do
    ko="$srcdir/$_zfsdir/module/$m.ko"
    if [ ! -f "$ko" ]; then
      ko=$(find "$srcdir/$_zfsdir" -name "$m.ko" -print -quit)
    fi
    [ -n "$ko" ] && [ -f "$ko" ] || { echo "找不到 ZFS 模組：$m.ko"; exit 1; }
    # 與核心套件 INSTALL_MOD_STRIP=1 一致：去 debug 段後 zstd 壓縮
    strip --strip-debug "$ko"
    zstd -T0 -19 -f -q -o "$moddir/$m.ko.zst" "$ko"
  done
  ls -l "$moddir"
}
# vim:set ts=2 sw=2 et:
