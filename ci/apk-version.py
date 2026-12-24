#!/usr/bin/env python3
"""把核心版本轉成合法的 apk 版本字串（不含提交哈希）。

apk-tools 的版本語法（src/version.c）：
  digit{.digit}...{letter}{_suffix{#}}...{-r#}
可用 _alpha/_beta/_pre/_rc/_cvs/_svn/_git/_hg/_p 等後綴。
`~hash` 在 apk 本身合法，但 GitHub release 的 asset 名稱會把 `~` 換成 `.`，
而且使用者 2026-12-23 要求版本字串不要再出現提交哈希，所以只用數字：
  kernelrelease 7.4.0-xanmod2-next-20261221-zen1th
  →               7.4.0.20261221-r1
- 數字基幹 = kernelversion（`make -s kernelversion`，例如 7.4.0；-rcN 會轉成 _rcN 放在日期之前）
- next 日期 = kernelrelease 的 `-next-YYYYMMDD`（取自 localversion-next）
- 最後 `-rN` = apk 套件修訂號（APK_REV，預設 1）

apk 版本字串只允許數字與有限的後綴，不能直接放 `7.4.0-xanmod2-next-…`，
所以用「核心數字版本.上游next日期-r修訂號」來對應核心 release。
"""
import re
import sys


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: apk-version.py <kernelrelease> <kernelversion> [rev]", file=sys.stderr)
        return 2
    krel, kv = sys.argv[1], sys.argv[2]
    rev = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else "1"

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

    print(f"{base}{suffix}-r{rev}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
