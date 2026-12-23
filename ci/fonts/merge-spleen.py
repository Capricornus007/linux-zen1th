#!/usr/bin/env python3
"""Merge Spleen halfwidth glyphs into cjktty's CJK console fonts.

The kernel CJK console fonts (lib/fonts/font_cjk_16x16.h /
font_cjk_32x32.h, from the cjktty patches) are flat arrays of 131072
cells:

  16x16: cell = 16 bytes = 16 rows x 1 byte  (8x16 pixels)
  32x32: cell = 64 bytes = 32 rows x 2 bytes (16x32 pixels)

  cells 0..255      : 8-bit character table (character code -> glyph)
  cells 256..511    : reserved/zero (unicode 0x80..0xFF is drawn from
                       the 8-bit table, so these slots are never addressed)
  cells 2*u, 2*u+1 : unicode table for u = 0x100..0xFFFF (left/right
                       half of a 16/32 px wide glyph)

The cjktty 32x32 font ships Terminus for its halfwidth glyphs (the 16x16
font ships Unifont). This script replaces the glyphs that Spleen has
(ASCII, Latin-1, Latin Extended-A, box drawing, block elements, Braille,
etc.; Spleen has no CJK glyphs) with the Spleen 16x32 / 8x16 glyphs, and
keeps the cjktty CJK glyphs untouched.

Usage:
  merge-spleen.py --check <font_cjk_16x16.h> <font_cjk_32x32.h> <spleen-8x16.bdf> <spleen-16x32.bdf>
  merge-spleen.py         <font_cjk_16x16.h> <font_cjk_32x32.h> <spleen-8x16.bdf> <spleen-16x32.bdf>
"""
import sys

CELLS = 131072
RESERVED = (256, 512)
CJK_SAMPLE = 0x4E2D  # 中: must stay non-blank (cjktty data intact)
# Ranges owned by the cjktty CJK data. Spleen must not contain any of these;
# if it ever does, the script stops instead of overwriting CJK cells.
CJK_RANGES = (
    (0x2E80, 0x9FFF),    # CJK radicals, kana, bopomofo, CJK unified ideographs
    (0xAC00, 0xD7AF),    # Hangul syllables
    (0xF900, 0xFAFF),    # CJK compatibility ideographs
    (0xFE30, 0xFE4F),    # CJK compatibility forms
    (0xFF00, 0xFFEF),    # halfwidth/fullwidth forms
    (0x20000, 0x2FFFF),  # CJK extension B+
)


def die(msg):
    print("merge-spleen: ERROR: " + msg, file=sys.stderr)
    sys.exit(1)


def parse_bdf(path, width, height):
    """Return {codepoint: bytes} for a BDF font with the given box size."""
    rowbytes = (width + 7) // 8
    glyphs = {}
    enc = None
    rows = []
    in_bitmap = False
    font_w = font_h = None
    with open(path, "r", encoding="latin-1") as f:
        for raw in f:
            line = raw.strip()
            if line.startswith("FONTBOUNDINGBOX"):
                p = line.split()
                font_w, font_h = int(p[1]), int(p[2])
            elif line.startswith("ENCODING"):
                enc = int(line.split()[1])
            elif line == "BITMAP":
                in_bitmap = True
                rows = []
            elif line == "ENDCHAR":
                in_bitmap = False
                if enc is not None and enc >= 0:
                    if len(rows) != height:
                        die("%s: glyph U+%04X has %d rows, expected %d"
                            % (path, enc, len(rows), height))
                    data = bytearray()
                    for r in rows:
                        if len(r) != rowbytes * 2:
                            die("%s: glyph U+%04X row %r is not %d bytes"
                                % (path, enc, r, rowbytes))
                        data += bytes.fromhex(r)
                    glyphs[enc] = bytes(data)
                enc = None
            elif in_bitmap:
                rows.append(line)
    if font_w != width or font_h != height:
        die("%s: expected %dx%d, got %sx%s"
            % (path, width, height, font_w, font_h))
    if not glyphs:
        die("%s: no glyphs parsed" % path)
    return glyphs


def parse_h(path):
    data = bytearray()
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("0x"):
                data.extend(int(x, 16) for x in s.split(",") if x)
    return data


def check_layout(path, data, cell_size):
    if len(data) != CELLS * cell_size:
        die("%s: data is %d bytes, expected %d"
            % (path, len(data), CELLS * cell_size))
    lo, hi = RESERVED
    if any(data[lo * cell_size:hi * cell_size]):
        die("%s: reserved cells %d..%d are not all zero; font layout changed"
            % (path, lo, hi - 1))
    off = 2 * CJK_SAMPLE * cell_size
    if not any(data[off:off + 2 * cell_size]):
        die("%s: CJK sample U+%04X is blank; cjktty font data is broken"
            % (path, CJK_SAMPLE))


def cell_for(cp):
    return cp if cp <= 0xFF else 2 * cp


def apply_spleen(data, cell_size, spleens):
    """Write Spleen glyphs into a flat cjktty font array. Returns count."""
    changed = 0
    for cp, glyph in sorted(spleens.items()):
        if cp > 0xFFFF:
            continue
        cell = cell_for(cp)
        if len(glyph) != cell_size:
            die("glyph U+%04X size %d != cell size %d"
                % (cp, len(glyph), cell_size))
        off = cell * cell_size
        data[off:off + cell_size] = glyph
        if cp > 0xFF:
            # zero the right half so a width-1 glyph cannot show stale data
            off += cell_size
            data[off:off + cell_size] = bytes(cell_size)
        changed += 1
    return changed


def check_spleen(data, cell_size, spleens):
    bad = []
    for cp, glyph in sorted(spleens.items()):
        if cp > 0xFFFF:
            continue
        off = cell_for(cp) * cell_size
        if data[off:off + cell_size] != glyph:
            bad.append(cp)
    return bad


def check_cjk_ranges(spleens):
    overlap = [cp for cp in sorted(spleens)
               if any(lo <= cp <= hi for lo, hi in CJK_RANGES)]
    if overlap:
        die("Spleen contains CJK codepoints %s; refusing to overwrite CJK cells"
            % ", ".join("U+%04X" % cp for cp in overlap[:10]))


def check_only_spleen_changed(before, after, cell_size, spleens):
    """Verify the merge changed exactly the Spleen cells and nothing else."""
    targets = set()
    for cp in spleens:
        if cp > 0xFFFF:
            continue
        cell = cell_for(cp)
        targets.add(cell)
        if cp > 0xFF:
            targets.add(cell + 1)
    changed = 0
    for cell in range(CELLS):
        off = cell * cell_size
        if before[off:off + cell_size] == after[off:off + cell_size]:
            continue
        changed += 1
        if cell not in targets:
            die("cell %d changed but is not a Spleen cell "
                "(refusing to touch CJK/non-Spleen data)" % cell)
    return changed


def format_cell(cell):
    lines = []
    for i in range(0, len(cell), 16):
        lines.append(",".join("0x%02x" % b for b in cell[i:i + 16]) + ",")
    return lines


def write_h(path, data, cell_size):
    out = ["/* SPDX-License-Identifier: GPL-2.0 */\n"]
    for cp in range(256):
        off = cp * cell_size
        out.append("/* %d 0x%x */\n" % (cp, cp))
        out.extend(l + "\n" for l in format_cell(data[off:off + cell_size]))
    lo, hi = RESERVED
    out.append("/* %d..%d reserved (unicode 0x80..0xff uses the 8-bit table) */\n"
               % (lo, hi - 1))
    for cell in range(lo, hi):
        off = cell * cell_size
        out.extend(l + "\n" for l in format_cell(data[off:off + cell_size]))
    for cp in range(0x100, 0x10000):
        off = 2 * cp * cell_size
        out.append("/* %d 0x%x */\n" % (cp, cp))
        out.extend(l + "\n" for l in format_cell(data[off:off + 2 * cell_size]))
    with open(path, "w", encoding="ascii") as f:
        f.writelines(out)


def main():
    args = sys.argv[1:]
    check = False
    if args and args[0] == "--check":
        check = True
        args = args[1:]
    if len(args) != 4:
        die("usage: %s [--check] <font_cjk_16x16.h> <font_cjk_32x32.h> "
            "<spleen-8x16.bdf> <spleen-16x32.bdf>" % sys.argv[0])
    f16, f32, b16, b32 = args
    s16 = parse_bdf(b16, 8, 16)
    s32 = parse_bdf(b32, 16, 32)
    check_cjk_ranges(s16)
    check_cjk_ranges(s32)
    print("spleen-8x16: %d glyphs, spleen-16x32: %d glyphs (no CJK codepoints)"
          % (len(s16), len(s32)))
    for path, cell_size, sp in ((f16, 16, s16), (f32, 64, s32)):
        data = parse_h(path)
        check_layout(path, data, cell_size)
        if check:
            bad = check_spleen(data, cell_size, sp)
            if bad:
                die("%s: %d Spleen glyphs missing (first: U+%04X)"
                    % (path, len(bad), bad[0]))
            print("OK %s: all %d Spleen glyphs present" % (path, len(sp)))
        else:
            before = bytes(data)
            n = apply_spleen(data, cell_size, sp)
            changed = check_only_spleen_changed(before, data, cell_size, sp)
            write_h(path, data, cell_size)
            print("merged %s: %d Spleen glyphs (%d cells changed, only Spleen cells)"
                  % (path, n, changed))
    if check:
        print("OK: Spleen glyphs verified")


if __name__ == "__main__":
    main()
