# linux-zen1th

自用的最尖端內核：**linux-next 尖端 ⊕ BORE(CachyOS) ⊕ zen-kernel ⊕ xanmod ⊕ lily(archlinuxcn) ⊕ cjktty**，
編譯工具鏈 **clang + lld + LTO（`LLVM=1`）**（可用 `ZEN1TH_LTO=full|thin|thin-dist|none` 選擇，預設 ThinLTO；
FullLTO 已實作但 GitHub 免費 16GB runner 連結時 OOM（Error 137），見下方「已知代價」）；
編譯目標 **znver3**（本機 xiaoxin：Ryzen 5 5600U／Zen 3），模組按本機硬件精簡（localmodconfig + keep.fragment）。
CI 上**不開** `CONFIG_X86_NATIVE_CPU`：那會對準 GitHub runner 的 CPU，編出來的內核在本機可能直接非法指令。
主控台字型：**CJK = cjktty 的 Unifont**（16x16／32x32），**英數＝Spleen 2.3.0**
（`ci/fonts/merge-spleen.py` 在 merge-bot 併入，建置時再逐字自檢）。
**ZFS 核心內建**（OpenZFS master + `ci/zfs/` 四個 Linux 7.4 適配補丁，`CONFIG_ZFS=y`，
不再是獨立的 spl.ko／zfs.ko 模組套件）。
**PC 喇叭 `pcspkr` 徹底停用**（`CONFIG_PCSPKR_PLATFORM`／`CONFIG_INPUT_PCSPKR`／`CONFIG_SND_PCSP` 全關，
模組若出現在產物就讓建置紅）。
本機硬件補回在 `config/keep.fragment`：`CONFIG_DRM_NOUVEAU=m`（NVIDIA MX450）、
`CONFIG_NLS_ISO8859_1=m`（/boot/efi 的 vfat 掛載用 iocharset=iso8859-1）、`CONFIG_NLS_UTF8=m`、
`CONFIG_VLAN_8021Q=m`（含 GVRP／MVRP／GARP／MRP／STP／LLC）、`CONFIG_MXM_WMI=m`、
`CONFIG_LENOVO_WMI_HOTKEY_UTILITIES=m`。

與 `Capricornus007/linux-cachyos-cjktty`（7.x stable、CachyOS 腳本式補丁）**互不相干、各自存在**：
那位是 cachyos+cjktty，這裡是 next 全疊加棧。

## 分支（2026-12-23 拆分）

| 分支 | 用途 |
|---|---|
| **`master`（主分支）** | **apk 倉庫**：`build.yml` 用 archlinux 容器編譯核心，再用 Alpine 官方 `apk-tools-static` 打成已簽章的 apk（v3 格式），發佈到 `zen1th-apk-repo` release。 |
| `pacman` | **pacman 打包**：保有 `pkgbuild/PKGBUILD`（split 出 `linux-zen1th`／`linux-zen1th-headers`／`linux-zen1th-zfs`），由該分支 `build.yml` 手動觸發，發佈到 `zen1th-repo` release。不含 merge-bot（整合中樞只在 master）。 |
| `zen1th` | **整合快照分支**（merge-bot 每日全量重組）：next ⊕ zen ⊕ xanmod ⊕ BORE ⊕ cjktty 的實際源碼，附 `config/` 與 `ci/`。無上游歷史（單提交鏈、≤30 代），真實 next commit 記在 `.scm_version`。 |
| `zen1th-conflicts` | merge-bot 衝突清單。 |

## 結構

| 檔案 | 用途 |
|---|---|
| `config/zen1th-x86_64.baseconfig` | 底 config |
| `config/keep.fragment` | localmodconfig 裁剪後強制補回的硬需求（NVME=y／EXT4=y／vfat／BTF／dae 16 項／RTL8852AE／停用 PCSPKR…） |
| `ci/lsmod.list` | 本機 `lsmod` 實錄，給 localmodconfig 當白名單 |
| `ci/build-apk.sh` | 建置核心（clang + lld + LTO + znver3 + Spleen 自檢 + ZFS copy-builtin）並 staging |
| `ci/pack-apk.sh` | 用 `apk mkpkg`／`apk mkndx` 打包簽章並建立 `Packages.adb`（`linux-zen1th`／`-modules`／`-headers` 三個套件） |
| `ci/apk-version.py` | 把核心版本轉成合法 apk 版本字串 |
| `ci/fonts/` | Spleen 2.3.0 BDF（BSD-2-Clause）與 `merge-spleen.py`：只覆蓋 Spleen 有的 1018 個非 CJK 字形，CJK 保持 cjktty 的 Unifont 不動 |
| `ci/zfs/` | OpenZFS 對 Linux 7.4 的四個適配補丁（`zfs-7.4-version.patch`、`zfs-7.4-mm.patch`、`zfs-7.4-procfs.patch`、`zfs-7.4-sysfs-must-init.patch`） |
| `ci/xanmod-adapted/` | xanmod 層跟 next 長期衝突的手工三路合併適配版 |
| `patches/` | BORE 官方補丁的 next 適配版 |

## 流程（全自動）

1. `merge-bot.yml` 每日 09:00（UTC+8）全量重組：取 next 尖端，
   依 merge-base 算 zen/xanmod **淨差量**逐檔 3way 套用，再打 BORE 與 cjktty，
   把 repo 的 `config/`、`ci/` 放進快照樹，執行 `ci/fonts/merge-spleen.py` 併入 Spleen 並 `--check`，
   硬校驗 `ci/build-apk.sh`／`ci/pack-apk.sh`／`ci/apk-version.py`／config／fonts／ZFS 補丁在位後推單提交快照。
2. 合併成功 → `repository_dispatch` 觸發 master 的 `build.yml`：
   - 下載 OpenZFS master tarball（跟最新，不固定 commit）。
   - `ci/build-apk.sh`：baseconfig → localmodconfig → keep.fragment → znver3 → LTO 模式 → olddefconfig；
     Spleen 字形自檢；OpenZFS 套四個補丁、`configure --with-config=kernel --enable-linux-builtin`、
     `./copy-builtin`；`CONFIG_ZFS=y` 後 `make LLVM=1 KCFLAGS=-O3`。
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

核心 release＝`核心版本 + localversion` 串接 `-zen1th.g<快照sha>`，例如
`7.4.0-xanmod2-next-20261221-zen1th.g89e22e01706e`（與 `localversion*`、`localversion-next` 一致）。
pacman 套件 pkgver 把 `-` 換成 `.` 與之對應；apk 版本語法只允許
`digit{.digit}{letter}{_suffix}` 等有限格式（見 `src/version.c`），
所以 apk 版本取 `7.4.0.<next日期>.<快照提交時間>.<sha十進位>-r1`
（rc 核心為 `7.4.0.<日期>.<時間>.<sha十進位>_rcN-rN`；不用 apk 的 `~hash` 是因為
GitHub release asset 名稱會把 `~` 換成 `.`），由 `ci/apk-version.py` 生成並在打包時驗證。

pacman 分支的 `pkgver()` 同樣由核心 release 推導（`7.4.0.xanmod2.next.20261221.zen1th.g<sha>`），
`prepare()` 會寫入 `localversion.20-pkgname` 並自檢 `pkgver` 與 `make kernelrelease` 一致。

## 已知代價（誠實記錄）

- FullLTO 吃記憶體與時間，比 ThinLTO 久很多；2026-12-23 實測 GitHub 16GB runner 兩次 OOM（Error 137：
  run 51247569894 在 `LD vmlinux.o`、run 51256195850 在 `LD [M] amdgpu.o`）。
  第二次雖已加 `--lto-partitions=16`，但 workflow 的 swap 步驟看到 runner 自帶 3GB zram swap 就跳過，
  沒有真的加 swap。現已改為「總 swap < 32GB 就依可用空間建立 swap file（優先 /mnt，至少留 6GB
  給建置，上限 32GB）」並加回 `--privileged`；建置改成先 `make vmlinux` 再 `make modules`，
  避免 FullLTO 連結時其他編譯同時吃記憶體。
  CI 預設仍 ThinLTO，workflow 的 `lto` 輸入可選 `full`／`thin`／`thin-dist`／`none`。
- BORE/zen/xanmod 合併區（kernel/sched、Kconfig、mm/）有衝突風險：merge-bot 會紅，
  修復＝在整合分支上手動解一次。
- OpenZFS 跟 master 最新：API 漂移時 `ci/zfs/` 四個補丁可能要更新，建置會紅提醒。
  其中 `zfs-7.4-sysfs-must-init.patch` 修的是核心 `struct kobj_type.release` 加 `__must_init` 後，
  clang 的 `-Wuninitialized-explicit-init` 讓 OpenZFS 的 `default_groups` 探測誤判。
- Spleen 只覆蓋 BDF 內有的 1018 個 codepoint；CJK 一律用 cjktty 的 Unifont。
