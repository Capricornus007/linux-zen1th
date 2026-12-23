#!/usr/bin/env python3
"""把核心版本（kernelversion／kernelrelease／快照 sha／提交時間）轉成合法的 apk 版本字串。

apk-tools 的版本語法（src/version.c）：
  digit{.digit}...{letter}{_suffix{#}}...{~hash}{-r#}
可用 _alpha/_beta/_pre/_rc/_cvs/_svn/_git/_hg/_p 等後綴；
`~hash` 在 apk 本身合法，但 GitHub release 的 asset 名稱會把 `~` 換成 `.`
（2026-12-23 實測 test~tilde.txt → test.tilde.txt），會導致索引指向不存在的檔名、
清理步驟誤刪新包。因此這裡完全不用 `~`，改用純數字：
  kernelrelease 7.4.0-xanmod2-next-20261221-zen1th.gca6ab4e64891
  →               7.4.0.20261221.<commit時間戳>.<sha轉十進位>-r1
例如 7.4.0.20261221.1798000000.222559650334865-r1。
時間戳讓同一天的新快照一定更大（apk 升級排序安全），sha 十進位確保版本與快照一一對應。
rc 核心的 -rcN 會轉成 apk 合法後綴 _rcN，放在 sha 數字之後。
"""
import re
import sys


def main() -> int:
    if len(sys.argv) < 4:
        print("usage: apk-version.py <kernelrelease> <kernelversion> <short-sha> [rev] [commit-ts]", file=sys.stderr)
        return 2
    krel, kv, sha = sys.argv[1], sys.argv[2], sys.argv[3]
    rev = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else "1"
    ctime = sys.argv[5] if len(sys.argv) > 5 and sys.argv[5] else "0"

    # kernelversion 可能帶 -rcN；拆成數字基幹與 apk 後綴
    m = re.fullmatch(r"([0-9]+(?:\.[0-9]+)*)(?:-rc([0-9]+))?", kv)
    if not m:
        print(f"不支援的 kernelversion 格式：{kv}", file=sys.stderr)
        return 1
    base = m.group(1)
    suffix = f"_rc{m.group(2)}" if m.group(2) else ""

    if not re.fullmatch(r"[0-9a-fA-F]{4,40}", sha):
        print(f"不合法的快照 sha：{sha}", file=sys.stderr)
        return 1
    if not re.fullmatch(r"[0-9]+", ctime):
        print(f"不合法的提交時間戳：{ctime}", file=sys.stderr)
        return 1
    sha_dec = int(sha, 16)

    # 上游 next 日期（localversion-next 內容 -next-YYYYMMDD）
    m = re.search(r"(?:^|-)next-([0-9]{8})(?:-|$)", krel)
    if m:
        base += "." + m.group(1)
    base += f".{int(ctime)}.{sha_dec}"

    print(f"{base}{suffix}-r{rev}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
