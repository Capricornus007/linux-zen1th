# linux-zen1th

自用的最尖端內核：**linux-next 尖端 ⊕ BORE(CachyOS) ⊕ zen-kernel ⊕ xanmod ⊕ lily(archlinuxcn) ⊕ cjktty**，
（lily＝archlinuxcn linux-lily：無源碼補丁，config 層修改——BBR 默認＋CJK 字體，已併入 keep.fragment 並進 PKGBUILD 自檢）
編譯工具鏈 **clang + lld + ThinLTO（`LLVM=1`）**；編譯目標 **znver3**（本機 Ryzen 5 5600U／Zen 3；`lfs-pacman` 的 91 包 64／32 位同值），模組按本機硬件精簡（localmodconfig + keep.fragment）。
CI 上**不開** `CONFIG_X86_NATIVE_CPU`：那會對準 GitHub runner 的 CPU，編出來的內核在本機可能直接非法指令。
主控台字型：**CJK = cjktty 的 Unifont**（16x16／32x32），**英數＝Spleen 2.3.0**（`ci/fonts/merge-spleen.py` 在 merge-bot 併入，
PKGBUILD 的 `prepare()` 再逐字自檢）。
另外附帶 **ZFS 核心模組**（OpenZFS 2.4.99 + `ci/zfs/` 四個 Linux 7.4 適配補丁，獨立 split 套件 `linux-zen1th-zfs`）。

與 `Capricornus007/linux-cachyos-cjktty`（7.x stable、CachyOS 腳本式補丁）**互不相干、各自存在**：
那位是 cachyos+cjktty，這裡是 next 全疊加棧。

## 結構

| 分支/檔案 | 用途 |
|---|---|
| `master` | 中樞：PKGBUILD、config、keep.fragment、lsmod.list、ci、workflows |
| `zen1th` | **整合快照分支**（merge-bot 每日全量重組）：next ⊕ zen ⊕ xanmod ⊕ BORE ⊕ cjktty 的實際源码＋根目錄 PKGBUILD/config/ci。**無上游歷史**（單提交鏈、≤30 代）——270 萬 commit 的 next 史整包推 GitHub 必 500（run #16–#19 實證），真實 next commit 記在 `.scm_version` |
| `pkgbuild/PKGBUILD` | 直接 `makepkg` 整合分支即可出包（split 出 `linux-zen1th`／`linux-zen1th-headers`／`linux-zen1th-zfs`） |
| `config/zen1th-x86_64.baseconfig` | 底 config（＝現機 7.3.1-cachyos-cjktty 實測可用版） |
| `config/keep.fragment` | localmodconfig 裁剪後強制補回的硬需求（NVME=y/EXT4=y/vfat/BTF/dae 16 項/RTL8852AE…） |
| `ci/lsmod.list` | 本機 `lsmod` 實錄，給 localmodconfig 當白名單 |
| `ci/fonts/` | Spleen 2.3.0 的 `spleen-8x16.bdf`／`spleen-16x32.bdf`（BSD-2-Clause，見 `spleen-LICENSE`）與 `merge-spleen.py`：把 Spleen 有涵蓋的 1018 個非 CJK 字形寫入 cjktty 的 `font_cjk_16x16.h`／`font_cjk_32x32.h`，CJK 保持 Unifont 不動 |
| `ci/zfs/` | OpenZFS 對 Linux 7.4 的四個適配補丁（`zfs-7.4-version.patch`、`zfs-7.4-mm.patch`、`zfs-7.4-procfs.patch`、`zfs-7.4-sysfs-must-init.patch`），build() 依序套用 |
| `ci/linux-zen1th-zfs.install` | zfs 套件安裝／升級／移除後跑 `depmod -a` |

## 流程（全自動）

1. `merge-bot.yml` 每日 09:00（UTC+8）全量重組：取 next 尖端，依 merge-base 算
   zen/xanmod **淨差量**逐檔 3way 套用（xanmod 漂移屬常態：衝突檔回退保留基座版＋
   清單推 `zen1th-conflicts` 分支＋::warning::；zen 差量衝突則必紅），
   再打 BORE（required）與 cjktty（required，衝突必紅）；
   接著把 repo 的 config／ci／PKGBUILD 放進快照樹，執行 `ci/fonts/merge-spleen.py` 併入 Spleen
   並跑 `--check` 自檢；快照樹硬校驗 PKGBUILD/.scm_version 在位後推單提交快照。
2. 合併成功 → repository_dispatch 觸發 `build.yml`：archlinux 容器 `makepkg`（clang + lld + ThinLTO），
   `prepare()` 自檢 Spleen 字形與 `CONFIG_CC_IS_CLANG=y`／`CONFIG_LD_IS_LLD=y`／`CONFIG_LTO_CLANG_THIN=y`／
   `CONFIG_MZEN3=y` 等硬項，再建核心（`LLVM=1 KCFLAGS=-O3`）與 ZFS 核心模組（OpenZFS 指定 commit
   ＋ `ci/zfs/*.patch`，只建 kernel-only 模組）。
   產物自檢（kernel／headers／zfs 三包；vmlinuz、amdgpu.ko、rtw89_8852ae.ko、config 各硬項、
   zfs 包內 `spl.ko.zst`／`zfs.ko.zst`；缺一即紅），打包並發佈到 `zen1th-repo` release
   （pacman 倉庫 `zen1th.db.tar.gz`＋三包＋`SHA256SUMS-kernel`），舊版本另以 `zen1th-<ver>` tag 歸檔。
3. 本機 `pacman -Sy linux-zen1th linux-zen1th-headers linux-zen1th-zfs`（或 `pacman -U *.pkg.tar.zst`）。

## 版本

`pkgver()`＝`核心版本.r<UTC日期>.g<快照sha>`（快照分支無 tag/無歷史，describe 不可用），
例如 `7.4.0rc1.r20261108.g83f0895`。每日自然遞增、pacman 升級排序安全。
`linux-zen1th-zfs` 與 `linux-zen1th` 共用同一 pkgver 且精確相依（`linux-zen1th=$pkgver-$pkgrel`）。
本地構建：`git clone -b zen1th … && makepkg -fs`（倉是 private，帶 token）。

## 已知代價（誠實記錄）

- BORE/zen/xanmod 合併區（kernel/sched、Kconfig、mm/）有衝突風險：merge-bot 會紅，
  修復=在整合分支上手動解一次（bot 之後只跟 next 新提交走，不會再撞舊衝突）。
- xanmod 的 7.3 分支若停更，重建時改用其當前 HEAD 分支（改 merge-bot 一行）。
- cjktty 補丁按主版本（v7.x）：next 大版本跳動時需新補丁，衝突即紅提醒。
- ZFS 固定在 OpenZFS 指定 commit（`pkgbuild/PKGBUILD` 的 `_zfscommit`），
  `ci/zfs/` 四個補丁是針對該版；OpenZFS／核心 API 再漂移時要更新補丁或 commit。
  其中 `zfs-7.4-sysfs-must-init.patch` 修的是：核心 `struct kobj_type.release` 加上 `__must_init` 後，
  clang 的 `-Wuninitialized-explicit-init` 會讓 OpenZFS 的 `default_groups` 探測編譯失敗
  （誤判成沒有 `default_groups`，進而撞到已從核心移除的 `default_attrs`）。
- Spleen 只覆蓋其 BDF 內有的 1018 個 codepoint（ASCII、Latin-1、Latin Ext-A、框線、區塊、點字等），
  沒有涵蓋的符號仍用 cjktty 原字形；CJK 一律用 cjktty 的 Unifont。
