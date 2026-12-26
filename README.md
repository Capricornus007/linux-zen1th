# linux-zen1th

自用的最尖端內核：**linux-next 尖端 ⊕ BORE(CachyOS) ⊕ zen-kernel ⊕ xanmod ⊕ lily(archlinuxcn) ⊕ cjktty**，
編譯工具鏈 **clang + lld + LTO**（預設 `ZEN1TH_LTO=wyrm`＝Wyrm（GCC plugin：GIMPLE→LLVM IR）＋GCC 17＋Clang 24＋LLVM 24＋LLD 24＋LTO，
CC=`wyrm-cc`，已在本機 xiaoxin 建置成功；`full`＝clang FullLTO；`gcc`＝GCC LTO／`CONFIG_LTO_GCC`，補丁 `ci/gcc-lto-7.4.patch`，
已在 GitHub 免費 16GB runner 搭配 32GB swap file 建置成功，數字見下方「已知代價」）；
編譯目標 **znver3**（本機 xiaoxin：Ryzen 5 5600U／Zen 3），模組按本機硬件精簡（localmodconfig + keep.fragment）。
CI 上**不開** `CONFIG_X86_NATIVE_CPU`：那會對準 GitHub runner 的 CPU，編出來的內核在本機可能直接非法指令。
主控台字型：**CJK = cjktty 的 Unifont**（16x16／32x32），**英數＝Spleen 2.3.0**
（`ci/fonts/merge-spleen.py` 在 merge-bot 併入，建置時再逐字自檢）。
**ZFS 核心內建**（OpenZFS master + `ci/zfs/` 四個 Linux 7.4 適配補丁，`CONFIG_ZFS=y`，
不再是獨立的 spl.ko／zfs.ko 模組套件）。
**PC 喇叭 `pcspkr` 徹底停用**（`CONFIG_PCSPKR_PLATFORM`／`CONFIG_INPUT_PCSPKR`／`CONFIG_SND_PCSP` 全關，
模組若出現在產物就讓建置紅）。
**SELinux／AppArmor 停用**（`CONFIG_SECURITY_SELINUX`／`CONFIG_SECURITY_APPARMOR` 全關）。
**不用 nouveau**（`CONFIG_DRM_NOUVEAU` 全關；NVIDIA MX450 改用 NVIDIA 官方驅動，
見下方「已知代價」）。
本機硬件補回在 `config/keep.fragment`：
`CONFIG_NLS_ISO8859_1=m`（/boot/efi 的 vfat 掛載用 iocharset=iso8859-1）、`CONFIG_NLS_UTF8=m`、
`CONFIG_VLAN_8021Q=m`（含 GVRP／MVRP／GARP／MRP／STP／LLC）、`CONFIG_MXM_WMI=m`、
`CONFIG_LENOVO_WMI_HOTKEY_UTILITIES=m`、`CONFIG_GPIOLIB_LEGACY=y`（NVIDIA 核心模組的 legacy GPIO 呼叫用）。

與 `Capricornus007/linux-cachyos-cjktty`（7.x stable、CachyOS 腳本式補丁）**互不相干、各自存在**：
那位是 cachyos+cjktty，這裡是 next 全疊加棧。

## 分支（2026-12-23 拆分，apk 為主分支）

| 分支 | 用途 |
|---|---|
| **`apk`（主分支）** | **apk 倉庫**：`build.yml` 用 archlinux 容器編譯核心，再用 Alpine 官方 `apk-tools-static` 打成已簽章的 apk（v3 格式），發佈到 `zen1th-apk-repo` release。也保有自 `pacman` 分支遷入的 `pkgbuild/PKGBUILD` 與 `.github/workflows/build-pacman.yml`（pacman 建置暫時放置，只留手動 `workflow_dispatch`，避免與 apk 每 3 小時建置同時跑）；不含 merge-bot 衝突區（整合中樞仍跑在預設分支）。 |
| `pacman` | **pacman 打包分支**：`pkgbuild/PKGBUILD` 與 `apk` 主分支同步（FullLTO、版本不含提交哈希），`build.yml` 只留手動 `workflow_dispatch`，發佈到 `zen1th-repo` release。 |
| `zen1th` | **整合快照分支（不是打包分支，不可刪）**：merge-bot 每日全量重組的 next ⊕ zen ⊕ xanmod ⊕ BORE ⊕ cjktty 實際源碼樹，附 `config/` 與 `ci/`。`build.yml` 與 `build-pacman.yml` 都用 `git clone --branch zen1th` 取核心源碼，刪掉就沒有源碼可編。無上游歷史（單提交鏈、≤30 代），真實 next commit 記在 `.scm_version`。 |
| `zen1th-conflicts` | merge-bot 失敗時的衝突清單（純文字紀錄，由 `merge-bot.yml` 自動推送；不是打包分支）。 |

舊的 `master` 分支（拆分前的 apk 主分支）已於 2026-12-23 刪除，內容已完整包含在 `apk` 分支。

## 結構

| 檔案 | 用途 |
|---|---|
| `config/zen1th-x86_64.baseconfig` | 底 config |
| `config/keep.fragment` | localmodconfig 裁剪後強制補回的硬需求（NVME=y／EXT4=y／vfat／BTF／dae 16 項／RTL8852AE／停用 PCSPKR／停用 nouveau／停用 SELinux／AppArmor…） |
| `ci/lsmod.list` | 本機 `lsmod` 實錄（2026-12-23 在 xiaoxin 重新採集，排除 nouveau／zfs／spl），給 localmodconfig 當白名單 |
| `ci/build-apk.sh` | 建置核心（clang + lld + LTO + znver3 + Spleen 自檢 + ZFS copy-builtin）並 staging |
| `ci/pack-apk.sh` | 用 `apk mkpkg`／`apk mkndx` 打包簽章並建立 `Packages.adb`（`linux-zen1th`／`-modules`／`-headers` 三個套件） |
| `ci/apk-version.py` | 把核心版本轉成合法 apk 版本字串 |
| `ci/fonts/` | Spleen 2.3.0 BDF（BSD-2-Clause）與 `merge-spleen.py`：只覆蓋 Spleen 有的 1018 個非 CJK 字形，CJK 保持 cjktty 的 Unifont 不動 |
| `ci/zfs/` | OpenZFS 對 Linux 7.4 的四個適配補丁（`zfs-7.4-version.patch`、`zfs-7.4-mm.patch`、`zfs-7.4-procfs.patch`、`zfs-7.4-sysfs-must-init.patch`） |
| `ci/xanmod-adapted/` | xanmod 層跟 next 長期衝突的手工三路合併適配版 |
| `patches/` | BORE 官方補丁的 next 適配版；`nvidia-620.85.02-linux7.4.patch` 是 NVIDIA 620.85.02 閉源核心模組對 Linux 7.4（新 procfs API、`dma_fence_init()` 多一參數、`rdmsrq()`）的相容補丁 |

## 流程（全自動）

1. `merge-bot.yml` 每日 09:00（UTC+8）全量重組：取 next 尖端，
   依 merge-base 算 zen/xanmod **淨差量**逐檔 3way 套用，再打 BORE 與 cjktty，
   把 repo 的 `config/`、`ci/` 放進快照樹，執行 `ci/fonts/merge-spleen.py` 併入 Spleen 並 `--check`，
   硬校驗 `ci/build-apk.sh`／`ci/pack-apk.sh`／`ci/apk-version.py`／config／fonts／ZFS 補丁在位後推單提交快照。
2. 合併成功 → `repository_dispatch` 觸發 `apk` 主分支的 `build.yml`：
   - 下載 OpenZFS master tarball（跟最新，不固定 commit）。
   - `ci/build-apk.sh`：baseconfig → localmodconfig → keep.fragment → znver3 → LTO 模式 → olddefconfig；
     Spleen 字形自檢；OpenZFS 套四個補丁、`configure --with-config=kernel --enable-linux-builtin`、
     `./copy-builtin`；`CONFIG_ZFS=y` 後分段執行 `make LLVM=1 KCFLAGS=-O3 vmlinux` → `modules` → `bzImage`
     （避免 FullLTO 連結時其他編譯同時吃記憶體）。
   - `ci/pack-apk.sh`：打出 `linux-zen1th-<apkver>.apk`（vmlinuz／System.map／config）、
     `linux-zen1th-modules-<apkver>.apk`（模組，depends 精確鎖同版本）與
     `linux-zen1th-headers-<apkver>.apk`（`/usr/src/linux-headers-<krel>/`＋`/lib/modules/<krel>/build`，
     外部模組編譯用），建 `Packages.adb`。
   - 產物自檢（config／LTO／PCSPKR 停用／System.map 有 `zfs_init`／模組無 pcspkr／headers 樹／驗簽）後
     發佈到 `zen1th-apk-repo` release（只留最新一組），舊版本另以 `zen1th-apk-<ver>` tag 歸檔。
3. xiaoxin 端：`/etc/apk/repositories` 已加 GitHub 倉庫
   ```
   ndx https://github.com/Capricornus007/linux-zen1th/releases/download/zen1th-apk-repo/Packages.adb
   ```
   然後 `apk update && apk add --upgrade linux-zen1th linux-zen1th-modules linux-zen1th-headers`。
   簽章公鑰是 xiaoxin 原本的 `/etc/apk/keys/xiaoxin-local.rsa.pub`，
   對應私鑰放在本倉 GitHub secret `APK_PRIVATE_KEY`。

## 版本

核心 release 固定是 `核心版本 + localversion + localversion-next + localversion.20-pkgname`，
**不再附提交哈希**（使用者 2026-12-23 要求），例如
`7.4.0-xanmod2-next-20261221-zen1th`（`localversion`=`-xanmod2`、
`localversion-next`=`-next-20261221`、`localversion.20-pkgname`=`-zen1th`）。
apk 版本語法只允許 `digit{.digit}{letter}{_suffix}` 等有限格式（見 `src/version.c`），
所以 apk 版本取 `7.4.0.20261221-r1`（核心數字版本＋上游 next 日期＋`-r修訂號`；
rc 核心為 `7.4.0.20261218_rc7-r1`；不用 apk 的 `~hash` 是因為
GitHub release asset 名稱會把 `~` 換成 `.`），由 `ci/apk-version.py` 生成並在打包時驗證。
同一快照重建時可用 `workflow_dispatch` 的 `apk_rev` 輸入把修訂號改大（預設 1）。

`pkgbuild/PKGBUILD`（apk 主分支內，自 `pacman` 分支遷入）的 `pkgver()` 同樣由核心 release 推導（無提交哈希），
`prepare()` 會寫入 `localversion.20-pkgname` 並自檢 `pkgver` 與 `make kernelrelease` 一致。

## 已知代價（誠實記錄）

- FullLTO 吃記憶體與時間，比 ThinLTO 久很多：
  - 失敗紀錄：run 51247569894 在 `LD vmlinux.o` 被 OOM 殺（Error 137）；run 51256195850
    在 `LD [M] amdgpu.o` 被 OOM 殺（swap 步驟當時看到 runner 自帶 3GB zram swap 就跳過）。
  - 修正：workflow 改為「總 swap < 32GB 就依可用空間建立 swap file（優先 /mnt → /__w → /home → /，
    至少留 6GB 給建置，上限 32GB）」並加回 `--privileged`；建置改成先 `vmlinux` 再 `modules` 再 `bzImage`。
  - 2026-12-23 實測（run 51312222632）：swap 3G zram ＋ `/__w/swapfile` 32G＝34Gi；
    10:44:29Z 開始建置、11:03:06Z 進行 `LD vmlinux.o`、11:40:39Z `bzImage is ready`、11:41:01Z 打包完成，
    產物 `linux-zen1th-…-r1.apk` 24,124,167 bytes／`-modules` 21,343,553 bytes／`-headers` 17,197,003 bytes。
    前一次 run 51300319416 其實已編完 FullLTO 的 vmlinux 與 modules，只因為分段後漏掉 `bzImage` 目標而失敗，
    已在 commit 0633ba7ee 補上。
  - 預設使用 Wyrm（`ZEN1TH_LTO=wyrm`：Wyrm：GCC 前端與 lto1 經 GCC plugin 產生 LLVM IR，再由 clang 24＋lld 24 編譯連結，
    `CC=wyrm-cc`、`CONFIG_LTO_GCC=y`、`CONFIG_LD_IS_LLD=y`），已在本機 xiaoxin 完整建出 `vmlinux.o`、`vmlinux`、modules 與 `bzImage`；
    workflow 的 `lto` 輸入另有 `full`（Clang FullLTO）與 `gcc`（GCC LTO，`CONFIG_LTO_GCC=y`）。
    注意：Wyrm 目前不輸出 DWARF debug info，pahole 無法由 DWARF 產生完整的 BTF；wyrm 模式因此停用
    `CONFIG_DEBUG_INFO_BTF_MODULES`（模組沒有 split BTF，核心 `.BTF` 只含基礎型別），其餘 LTO 模式不受影響。
- 用 `linux-zen1th-headers` 編譯外部模組時，內附的 `tools/objtool/objtool` 是在 Arch CI 容器編的，
  動態相依 `libxxhash.so.0`（以及 libelf／libsframe／libz／libzstd）；xiaoxin 已從源碼（xxHash 0.8.4，
  `-O3 -march=znver3`）編好 `libxxhash-0.8.4-r0.apk` 安裝在 `/usr/lib/libxxhash.so.0`。
- NVIDIA MX450 的官方驅動（620.85.02 閉源核心模組，來自 NVIDIA 官方 .run）不在核心樹內，需另外編譯成外部模組並安裝
  NVIDIA 使用者空間函式庫；核心已停用 nouveau。核心 7.4 把 legacy GPIO API 移到 `CONFIG_GPIOLIB_LEGACY`，
  已寫進 `config/keep.fragment`（`ci/build-apk.sh` 另把 `drivers/gpio/Kconfig` 的 `if COMPILE_TEST` 拿掉，否則
  localmodconfig 後 `olddefconfig` 會把它砍回 n，不開的話 `nv-gpio.c` 會報 `gpio_get_value` 未宣告）。
  NVIDIA 620.85.02 源碼對 Linux 7.4 的相容修正（新 `proc_read_buf`／`proc_write_buf` procfs 介面、
  `dma_fence_init()` 第六個參數、`rdmsrq()`）記在 `patches/nvidia-620.85.02-linux7.4.patch`。
- BORE/zen/xanmod 合併區（kernel/sched、Kconfig、mm/）有衝突風險：merge-bot 會紅，
  修復＝在整合分支上手動解一次。
- OpenZFS 跟 master 最新：API 漂移時 `ci/zfs/` 四個補丁可能要更新，建置會紅提醒。
  其中 `zfs-7.4-sysfs-must-init.patch` 修的是核心 `struct kobj_type.release` 加 `__must_init` 後，
  clang 的 `-Wuninitialized-explicit-init` 讓 OpenZFS 的 `default_groups` 探測誤判。
- Spleen 只覆蓋 BDF 內有的 1018 個 codepoint；CJK 一律用 cjktty 的 Unifont。
