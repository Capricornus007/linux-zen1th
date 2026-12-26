#!/usr/bin/env python3
"""把核心版本轉成合法的 apk 版本字串（AUR 風格：X.Y.rN 或 X.Y.rN.g<7位hash>）。

背景（2026-12-25 使用者最終指示）：「我不想再看到 -r0」、「我要 2.0.r6.ga17a017 這種
AUR 風格」——不再使用 apk 原生的 `-rN`、`_git`、`~hash`，也不寫 `_gitYYYYMMDD`。

apk-tools 的版本語法（src/version.c）與本倉 apk-tools 補丁（aur-style-version.patch）：
- 驗證／比較時，`.r[0-9]+` 會轉成 `_p[0-9]+`（post release），
  `.g[hex]+` 會轉成 `~[hex]`（hash）；metadata 保留原始字串。
- 因此 `2.0.r6.ga17a017` 在 xiaoxin 的 apk 可以正常驗證、比較、安裝，
  且排序為 `2.0.r6.ga17a017` > `2.0.r6` > `2.0_git...` > `2.0-rN`。

本核心的對應：
  kernelrelease 7.4.0-xanmod2-next-20261221-zen1th
  → 基幹 7.4.0 + next 日期 20261221 + `.r<APK_REV>`（+ `.g<commit>`）
  → 例如 7.4.0.20261221.r5.gabc1234
- 數字基幹 = kernelversion（`make -s kernelversion`，例如 7.4.0；-rcN 轉成 _rcN）
- next 日期 = kernelrelease 的 `-next-YYYYMMDD`（取自 localversion-next）
- `.rN` = apk 套件修訂號（APK_REV，預設 1）
- `.g<7hex>` = 核心快照 git commit 前 7 碼（可省略）
"""
import re
import sys


def main() -> int:
    if len(sys.argv) < 3:
        print(
            "usage: apk-version.py <kernelrelease> <kernelversion> [rev] [commit]",
            file=sys.stderr,
        )
        return 2
    krel, kv = sys.argv[1], sys.argv[2]
    rev = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else "1"
    commit = sys.argv[4] if len(sys.argv) > 4 else ""

    # kernelversion 可能帶 -rcN；拆成數字基幹與 apk 後綴
    m = re.fullmatch(r"([0-9]+(?:\.[0-9]+)*)(?:-rc([0-9]+))?", kv)
    if not m:
        print(f"不支援的 kernelversion 格式：{kv}", file=sys.stderr)
        return 1
    base = m.group(1)
    suffix = f"_rc{m.group(2)}" if m.group(2) else ""

    # 上游 next 日期（localversion-next 內容 -next-YYYYMMDD）
    m = re.search(r"(?:^|-)next-([0-9]{8})(?:-|$)", krel)
    if m:
        base += "." + m.group(1)

    if not re.fullmatch(r"[0-9]+", rev):
        print(f"不合法的修訂號：{rev}", file=sys.stderr)
        return 1

    gh = ""
    if commit:
        commit = commit.lower()
        if not re.fullmatch(r"[0-9a-f]{7,40}", commit):
            print(f"不合法的提交哈希：{commit}", file=sys.stderr)
            return 1
        gh = ".g" + commit[:7]

    print(f"{base}{suffix}.r{rev}{gh}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
