#!/usr/bin/env python3
"""以 Linux 核心 unpack_to_rootfs 的方式解開 initramfs。

一個 initramfs 是「串接的資料流」，每一段可以是：
  - 未壓縮的 newc cpio（070701／070702），可能不只一段；
  -  zstd／gzip／xz 壓縮的資料，解開後又是上述內容。
核心會逐段解析直到資料結束（init/initramfs.c 的 Reset 狀態）。
此腳本照同樣順序解到 destdir，只用標準庫＋zstd 命令列。

用法：unpack-initramfs.py <image> <destdir>
"""
import lzma
import os
import subprocess
import sys
import zlib

ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"
GZIP_MAGIC = b"\x1f\x8b"
XZ_MAGIC = b"\xfd7zXZ\x00"
CPIO_MAGIC = (b"070701", b"070702")


def zstd_frame_len(data, off):
    """回傳從 off 起一個（或多個連續）zstd frame 的長度，非 zstd 回 None。"""
    start = off
    while data[off:off + 4] == ZSTD_MAGIC:
        p = off + 4
        if p >= len(data):
            return None
        fhd = data[p]
        p += 1
        fcs = fhd >> 6
        single = (fhd >> 5) & 1
        checksum = (fhd >> 2) & 1
        dict_id = fhd & 3
        if not single:
            p += 1  # Window_Descriptor
        p += [0, 1, 2, 4][dict_id]
        if fcs == 0:
            p += 1 if single else 0
        else:
            p += [0, 2, 4, 8][fcs]
        while True:
            if p + 3 > len(data):
                return None
            hdr = int.from_bytes(data[p:p + 3], "little")
            p += 3
            last = hdr & 1
            btype = (hdr >> 1) & 3
            size = hdr >> 3
            p += 1 if btype == 1 else size
            if p > len(data):
                return None
            if last:
                break
        if checksum:
            p += 4
        off = p
    return off - start


def decompress(data):
    """嘗試解壓 data 開頭的一個壓縮流，回傳 (解開的位元組, 消耗的長度) 或 None。"""
    if data[:4] == ZSTD_MAGIC:
        n = zstd_frame_len(data, 0)
        if not n:
            return None
        p = subprocess.run(["zstd", "-dc"], input=data[:n], capture_output=True)
        return (p.stdout, n) if p.returncode == 0 else None
    if data[:2] == GZIP_MAGIC:
        d = zlib.decompressobj(31)
        try:
            out = d.decompress(data) + d.flush()
        except zlib.error:
            return None
        return out, len(data) - len(d.unused_data)
    if data[:6] == XZ_MAGIC:
        d = lzma.LZMADecompressor()
        try:
            out = d.decompress(data)
        except lzma.LZMAError:
            return None
        return out, len(data) - len(d.unused_data)
    return None


def extract(data, root, depth=0, prefix=""):
    """依序解析一段資料流（cpio／壓縮段混排），回傳是否全部解析成功。"""
    links = {}
    off = 0
    ok = True
    while off < len(data):
        if data[off] == 0:
            off += 1
            continue
        if data[off:off + 6] in CPIO_MAGIC:
            count = 0
            while off + 110 <= len(data) and data[off:off + 6] in CPIO_MAGIC:
                fields = [int(data[off + 6 + i * 8:off + 14 + i * 8], 16) for i in range(13)]
                ino, mode, nlink, filesize, namesize = fields[0], fields[1], fields[4], fields[6], fields[11]
                dev = (fields[7], fields[8])
                name = data[off + 110:off + 110 + namesize].rstrip(b"\0").decode("utf-8", "replace")
                body_off = (off + 110 + namesize + 3) & ~3
                body = data[body_off:body_off + filesize]
                off = (body_off + filesize + 3) & ~3
                count += 1
                if name == "TRAILER!!!":
                    break
                if not name or name.startswith("/") or ".." in name.split("/"):
                    continue
                path = os.path.join(root, name)
                kind = mode & 0o170000
                if kind == 0o040000:
                    os.makedirs(path, exist_ok=True)
                elif kind == 0o120000:
                    os.makedirs(os.path.dirname(path), exist_ok=True)
                    if not os.path.lexists(path):
                        os.symlink(body.decode("utf-8", "replace"), path)
                elif kind == 0o100000:
                    os.makedirs(os.path.dirname(path), exist_ok=True)
                    key = (dev, ino, mode)
                    if filesize == 0 and nlink > 1 and key in links:
                        if os.path.lexists(path):
                            os.unlink(path)
                        os.link(links[key], path)
                    else:
                        with open(path, "wb") as out:
                            out.write(body)
                        os.chmod(path, mode & 0o7777)
                        links.setdefault(key, path)
                else:
                    os.makedirs(os.path.dirname(path), exist_ok=True)
                    if not os.path.exists(path):
                        os.close(os.open(path, os.O_CREAT | os.O_WRONLY, 0o600))
            print("%scpio segment: %d entries, next=%d" % (prefix, count, off))
            continue
        dec = decompress(data[off:])
        if dec:
            body, used = dec
            print("%scompressed segment: %d -> %d B" % (prefix, used, len(body)))
            if not extract(body, root, depth + 1, prefix + "  "):
                ok = False
            off += used
            continue
        print("%sjunk at offset %d: %s" % (prefix, off, data[off:off + 16].hex()))
        return False
    return ok


def main():
    image, root = sys.argv[1], sys.argv[2]
    os.makedirs(root, exist_ok=True)
    data = open(image, "rb").read()
    ok = extract(data, root)
    found = os.path.exists(os.path.join(root, "init"))
    print("init:", "OK" if found else "MISSING")
    return 0 if ok and found else 1


if __name__ == "__main__":
    sys.exit(main())
