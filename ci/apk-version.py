#!/usr/bin/env python3
"""把核心版本（kernelversion／kernelrelease／快照 sha）轉成合法的 apk 版本字串。

apk-tools 的版本語法（src/version.c）：
  digit{.digit}...{letter}{_suffix{#}}...{~hash}{-r#}
只接受 _alpha/_beta/_pre/_rc/_cvs/_svn/_git/_hg/_p 這些後綴，
不接受任意字串或 '-'（除了開頭 -rN 修訂號）。
所以 kernelrelease 的 localversion 文字無法原樣放進 apk 版本，
本程式取「數字版本 + 上游 next 日期 + 快照 sha（~hash）」，例如：
  kernelrelease 7.4.0-xanmod2-next-20261221-zen1th.g89e22e01706e
  →              7.4.0.20261221~89e22e01706e-r1
rc 核心的 -rcN 會轉成 apk 合法後綴 _rcN（日期放後綴之前）。
"""
import re
import sys


def main() -> int:
    if len(sys.argv) < 4:
        print("usage: apk-version.py <kernelrelease> <kernelversion> <short-sha> [rev]", file=sys.stderr)
        return 2
    krel, kv, sha = sys.argv[1], sys.argv[2], sys.argv[3]
    rev = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else "1"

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

    if not re.fullmatch(r"[0-9a-fA-F]{4,40}", sha):
        print(f"不合法的快照 sha：{sha}", file=sys.stderr)
        return 1

    print(f"{base}{suffix}~{sha.lower()}-r{rev}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
