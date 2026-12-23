# linux-zen1th（pacman 分支）

本分支保留 **pacman／makepkg 包裝**。主分支 `master` 已改為 **apk 主分支**（xiaoxin 使用 apk-tools v3）。

| 分支 | 用途 |
|---|---|
| **`master`** | apk 主分支：`ci/build-apk.sh`＋`ci/pack-apk.sh`，產出 `linux-zen1th`／`linux-zen1th-modules` apk（ZFS 內建），發佈到 `zen1th-apk-repo` release |
| **`pacman`（本分支）** | pacman 包裝：`pkgbuild/PKGBUILD` split 出 `linux-zen1th`／`linux-zen1th-headers`／`linux-zen1th-zfs`，由本分支 `build.yml` 手動觸發，發佈到 `zen1th-repo` release |
| `zen1th` | 整合快照分支（merge-bot 在 master 維護；含 next ⊕ zen ⊕ xanmod ⊕ BORE ⊕ cjktty、config/、ci/） |

## 本分支建置

`build.yml` 會：
1. clone `zen1th` 快照到 `/home/builder/src`
2. 從本分支取出 `pkgbuild/PKGBUILD` 放進 `/home/builder/src/PKGBUILD`（master 改為 apk 主分支後，快照不再放 PKGBUILD）
3. 在 archlinux 容器 `makepkg -fs --noconfirm`（clang + lld + LTO，預設 ThinLTO；FullLTO 已實作但 GitHub 16GB runner 會 OOM，可透過 `workflow_dispatch` 選 `full`／`thin`／`thin-dist`／`none`）
4. 產物自檢（kernel／headers／zfs 三包、config 硬項、LTO 模式、PCSPKR 停用、Spleen 字形、ZFS 模組）

手動觸發：
```
gh workflow run build.yml --ref pacman -f lto=thin
```

本機直接建置（需要快照目錄與 pacman）：
```
git clone -b zen1th https://github.com/Capricornus007/linux-zen1th.git linux-zen1th
cp pkgbuild/PKGBUILD linux-zen1th/PKGBUILD
cd linux-zen1th && makepkg -fs
```

## 版本與設定

- 核心 release＝`核心版本 + localversion` 串接 `-zen1th.g<快照sha>`，例如
  `7.4.0-xanmod2-next-20261221-zen1th.g89e22e01706e`。
- `pkgver()` 由同一份 core release 把 `-` 換成 `.` 得到，並自檢等於 `make -s kernelrelease`。
- PC 喇叭 `pcspkr` 停用：`CONFIG_PCSPKR_PLATFORM`（需 `CONFIG_EXPERT=y` 才能關）、
  `CONFIG_INPUT_PCSPKR`、`CONFIG_SND_PCSP` 全部關閉，產物若出現 pcspkr 模組即紅。
- 本分支的 `PKGBUILD` 仍以獨立 split 套件 `linux-zen1th-zfs` 建置 OpenZFS 核心模組
  （OpenZFS master ＋ `ci/zfs/*.patch`）；apk 主分支則使用 `CONFIG_ZFS=y` 核心內建。
- Spleen 英數字形／cjktty CJK 字體與 apk 主分支相同（由快照內的 `ci/fonts/` 併入）。
