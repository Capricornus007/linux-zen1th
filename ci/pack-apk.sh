#!/bin/sh
# 把 build-apk.sh 的 staging 打包成已簽章的 apk（apk-tools v3 格式）並建立索引。
#
# 用法：pack-apk.sh <stage-root> <out-dir> <apk-tool> <sign-key> <keys-dir>
#   sign-key ：PEM RSA 私鑰（與 xiaoxin /etc/apk/keys/*.rsa.pub 同一把）
#   keys-dir ：放對應公鑰的目錄（apk mkndx 驗簽用，必須是絕對路徑）
set -eu

STAGE=${1:?stage-root}
OUT=${2:?out-dir}
APK=${3:?apk-tool}
KEY=${4:?sign-key}
KEYS=${5:?keys-dir}

fail() { echo "ERROR: $*" >&2; exit 1; }

KREL=$(sed -n 's/^KERNEL_RELEASE=//p' "$STAGE/info.txt")
VER=$(sed -n 's/^APK_VERSION=//p' "$STAGE/info.txt")
[ -n "$KREL" ] || fail "讀不到 staging/info.txt 的 KERNEL_RELEASE"
[ -n "$VER" ] || fail "讀不到 staging/info.txt 的 APK_VERSION"

case "$KEYS" in /*) ;; *) fail "keys-dir 必須是絕對路徑：$KEYS";; esac
[ -f "$KEY" ] || fail "找不到簽章私鑰：$KEY"
[ -d "$KEYS" ] || fail "找不到公鑰目錄：$KEYS"

rm -rf "$OUT"
mkdir -p "$OUT"

IMG="$OUT/linux-zen1th${HW_SUFFIX}-$VER.apk"
MOD="$OUT/linux-zen1th${HW_SUFFIX}-modules-$VER.apk"
HDR="$OUT/linux-zen1th${HW_SUFFIX}-headers-$VER.apk"
PKG="linux-zen1th${HW_SUFFIX}"

echo "=== 打包 $PKG $VER（image）==="
"$APK" --keys-dir "$KEYS" mkpkg --files "$STAGE/img" --sign-key "$KEY" \
  --info name:"$PKG" --info version:"$VER" --info arch:x86_64 \
  --info origin:"$PKG" --info maintainer:"root <root@xiaoxin>" \
  --info description:"Linux kernel $KREL image, System.map and config (ZFS builtin)" \
  --info license:GPL-2.0-only \
  --info url:https://github.com/Capricornus007/linux-zen1th \
  -o "$IMG"

echo "=== 打包 $PKG-modules $VER（modules）==="
"$APK" --keys-dir "$KEYS" mkpkg --files "$STAGE/mods" --sign-key "$KEY" \
  --info name:"$PKG-modules" --info version:"$VER" --info arch:x86_64 \
  --info origin:"$PKG" --info maintainer:"root <root@xiaoxin>" \
  --info description:"Linux kernel $KREL loadable modules" \
  --info license:GPL-2.0-only \
  --info url:https://github.com/Capricornus007/linux-zen1th \
  --info depends:"$PKG=$VER" \
  -o "$MOD"

echo "=== 打包 linux-zen1th-headers $VER（headers）==="
"$APK" --keys-dir "$KEYS" mkpkg --files "$STAGE/hdr" --sign-key "$KEY" \
  --info name:linux-zen1th-headers --info version:"$VER" --info arch:x86_64 \
  --info origin:linux-zen1th --info maintainer:"root <root@xiaoxin>" \
  --info description:"Linux kernel $KREL headers and scripts for building external modules" \
  --info license:GPL-2.0-only \
  --info url:https://github.com/Capricornus007/linux-zen1th \
  --info depends:"linux-zen1th=$VER" \
  -o "$HDR"

echo "=== 建立 Packages.adb（apk v3 索引）==="
"$APK" --keys-dir "$KEYS" mkndx --sign-key "$KEY" \
  -o "$OUT/Packages.adb" "$IMG" "$MOD" "$HDR"

echo "=== 驗簽與索引自檢 ==="
"$APK" --keys-dir "$KEYS" verify "$IMG" || fail "image 驗簽失敗"
"$APK" --keys-dir "$KEYS" verify "$MOD" || fail "modules 驗簽失敗"
"$APK" --keys-dir "$KEYS" verify "$HDR" || fail "headers 驗簽失敗"
idx=$("$APK" --keys-dir "$KEYS" adbdump "$OUT/Packages.adb")
printf '%s\n' "$idx" | grep -q 'name: linux-zen1th$' || fail "索引缺 linux-zen1th"
printf '%s\n' "$idx" | grep -q 'name: linux-zen1th-modules$' || fail "索引缺 linux-zen1th-modules"
printf '%s\n' "$idx" | grep -q 'name: linux-zen1th-headers$' || fail "索引缺 linux-zen1th-headers"
printf '%s\n' "$idx" | grep -q "version: $VER$" || fail "索引版本不是 $VER"
if printf '%s\n' "$idx" | grep -q 'UNTRUSTED signature'; then
  fail "索引簽章未被公鑰信任"
fi

ls -l "$OUT"
echo "PACK OK：$VER"
