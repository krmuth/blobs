#!/usr/bin/env python3
"""Extract the app's 6 `PICT` resources and disassemble their QuickDraw
opcode streams (Phase 1b, first pass: see how much is plain PackBits/
DirectBits bitmap data vs. real vector drawing, before reaching for an
emulator).

Usage:
    DeRez -only PICT "extracted/Blobs!/Blobs!" > /tmp/pict_dump.r
    python3 tools/pict_dump.py /tmp/pict_dump.r

Writes raw resource bytes to extracted/res/PICT_<id>.bin and prints an
opcode-by-opcode walk of each picture to stdout.

Opcode table and field layouts are from the public QuickDraw PICT format
(Apple's "Imaging with QuickDraw", Inside Macintosh) -- there is no
proprietary Blobs!-specific logic here, only the standard 1984-vintage
picture opcode set.
"""
import re
import struct
import sys
from pathlib import Path

RES_RE = re.compile(r"data 'PICT' \((\d+)\)\s*\{(.*?)\n\};", re.S)
HEX_LINE_RE = re.compile(r'\$"([0-9A-Fa-f ]+)"')


def extract_resources(rez_text: str) -> dict[int, bytes]:
    out = {}
    for m in RES_RE.finditer(rez_text):
        rid = int(m.group(1))
        hex_digits = "".join(HEX_LINE_RE.findall(m.group(2))).replace(" ", "")
        out[rid] = bytes.fromhex(hex_digits)
    return out


# --- opcode table -----------------------------------------------------
# name, and a function(data, pos) -> length_in_bytes_of_this_opcode's_operand
# (not counting the 2-byte opcode word itself). Fixed-size ops just use a
# constant; variable ops read a size field out of `data`.
def _u16(data, pos):
    return struct.unpack_from(">H", data, pos)[0]


def _region_len(data, pos):
    return _u16(data, pos)  # rgnSize includes the 2 size bytes themselves


def _poly_len(data, pos):
    return _u16(data, pos)  # polySize includes the 2 size bytes themselves


def _long_comment_len(data, pos):
    # kind(2) + size(2) + size bytes of data
    size = struct.unpack_from(">H", data, pos + 2)[0]
    return 4 + size


def _pixmap_bounds_len(data, pos, has_baseaddr: bool, has_colortable: bool):
    # PackBitsRect/DirectBitsRect-family payload: (optional 4-byte baseAddr
    # placeholder for Direct*), pixMap record (46 bytes after baseAddr,
    # since baseAddr(4)+rowBytes(2)+bounds(8)+pmVersion(2)+packType(2)+
    # packSize(4)+hRes(4)+vRes(4)+pixelType(2)+pixelSize(2)+cmpCount(2)+
    # cmpSize(2)+planeBytes(4)+pmTable(4)+pmReserved(4) = 50 bytes total
    # incl. baseAddr), then optional colorTable, then srcRect+dstRect+mode
    # (8+8+2=18), then the packed scanline data itself -- whose total length
    # we can't know without walking rowBytes per scanline, so this returns
    # only the *fixed header* length; the caller walks scanlines separately.
    off = pos
    off += 4  # baseAddr (placeholder in resources; real ptr only at runtime)
    rowbytes_field = struct.unpack_from(">H", data, off)[0]
    row_bytes = rowbytes_field & 0x7FFF
    off += 2 + 8 + 2 + 2 + 4 + 4 + 4 + 2 + 2 + 2 + 2 + 4 + 4 + 4  # rest of pixMap
    header_len = off - pos
    if has_colortable:
        ct_size = struct.unpack_from(">H", data, off + 6)[0]  # ctSize: count-1
        ct_len = 8 + (ct_size + 1) * 8
        header_len += ct_len
    header_len += 18  # srcRect + dstRect + mode
    return header_len, row_bytes


def _packbits_scanlines_len(data, pos, bounds_top, bounds_left, bounds_bottom, bounds_right, row_bytes):
    rows = bounds_bottom - bounds_top
    off = pos
    if row_bytes < 8:
        # unpacked, fixed row_bytes per row, no per-row size prefix
        return rows * row_bytes
    for _ in range(rows):
        if row_bytes > 250:
            n = struct.unpack_from(">H", data, off)[0]
            off += 2 + n
        else:
            n = data[off]
            off += 1 + n
    return off - pos


# opcode -> ("name", fixed_len_or_None)
FIXED = {
    0x0000: ("NOP", 0),
    0x0002: ("BkPat", 8),
    0x0003: ("TxFont", 2),
    0x0004: ("TxFace", 2),  # 1 data byte + 1 pad byte in practice
    0x0005: ("TxMode", 2),
    0x0006: ("SpExtra", 4),
    0x0007: ("PnSize", 4),
    0x0008: ("PnMode", 2),
    0x0009: ("PnPat", 8),
    0x000A: ("FillPat", 8),
    0x000B: ("OvSize", 4),
    0x000C: ("Origin", 4),
    0x000D: ("TextSize", 2),
    0x000E: ("FgColor", 4),
    0x000F: ("BkColor", 4),
    0x0010: ("TxRatio", 8),
    0x0015: ("PnLocHFrac", 2),
    0x0016: ("ChExtra", 2),
    0x001A: ("RGBFgCol", 6),
    0x001B: ("RGBBkCol", 6),
    0x001C: ("HiliteMode", 0),
    0x001D: ("HiliteColor", 6),
    0x001E: ("DefHilite", 0),
    0x001F: ("OpColor", 6),
    0x0020: ("Line", 8),
    0x0021: ("LineFrom", 4),
    0x0022: ("ShortLine", 6),
    0x0023: ("ShortLineFrom", 2),
    0x0030: ("frameRect", 8),
    0x0031: ("paintRect", 8),
    0x0032: ("eraseRect", 8),
    0x0033: ("invertRect", 8),
    0x0034: ("fillRect", 8),
    0x0038: ("frameSameRect", 0),
    0x0039: ("paintSameRect", 0),
    0x003A: ("eraseSameRect", 0),
    0x003B: ("invertSameRect", 0),
    0x003C: ("fillSameRect", 0),
    0x0040: ("frameRRect", 8),
    0x0041: ("paintRRect", 8),
    0x0042: ("eraseRRect", 8),
    0x0043: ("invertRRect", 8),
    0x0044: ("fillRRect", 8),
    0x0048: ("frameSameRRect", 0),
    0x0049: ("paintSameRRect", 0),
    0x004A: ("eraseSameRRect", 0),
    0x004B: ("invertSameRRect", 0),
    0x004C: ("fillSameRRect", 0),
    0x0050: ("frameOval", 8),
    0x0051: ("paintOval", 8),
    0x0052: ("eraseOval", 8),
    0x0053: ("invertOval", 8),
    0x0054: ("fillOval", 8),
    0x0058: ("frameSameOval", 0),
    0x0059: ("paintSameOval", 0),
    0x005A: ("eraseSameOval", 0),
    0x005B: ("invertSameOval", 0),
    0x005C: ("fillSameOval", 0),
    0x0060: ("frameArc", 12),
    0x0061: ("paintArc", 12),
    0x0062: ("eraseArc", 12),
    0x0063: ("invertArc", 12),
    0x0064: ("fillArc", 12),
    0x0068: ("frameSameArc", 4),
    0x0069: ("paintSameArc", 4),
    0x006A: ("eraseSameArc", 4),
    0x006B: ("invertSameArc", 4),
    0x006C: ("fillSameArc", 4),
    0x00A0: ("ShortComment", 2),
    0x00FF: ("OpEndPic", 0),
    0x0C00: ("HeaderOp", 24),
    0x0011: ("VersionOp", 2),
}
REGION_OPS = {0x0001: "Clip",
              0x0070: "framePoly", 0x0071: "paintPoly", 0x0072: "erasePoly",
              0x0073: "invertPoly", 0x0074: "fillPoly",
              0x0080: "frameRegion", 0x0081: "paintRegion", 0x0082: "eraseRegion",
              0x0083: "invertRegion", 0x0084: "fillRegion"}
SAME_NOARG_OPS = {0x0078: "frameSamePoly", 0x0079: "paintSamePoly", 0x007A: "eraseSamePoly",
                   0x007B: "invertSamePoly", 0x007C: "fillSamePoly",
                   0x0088: "frameSameRegion", 0x0089: "paintSameRegion", 0x008A: "eraseSameRegion",
                   0x008B: "invertSameRegion", 0x008C: "fillSameRegion"}
BITMAP_OPS = {0x0098: ("PackBitsRect", False, False), 0x0099: ("PackBitsRgn", False, True),
              0x009A: ("DirectBitsRect", True, False), 0x009B: ("DirectBitsRgn", True, True)}
TEXT_OPS = {0x0028: "LongText", 0x0029: "DHText", 0x002A: "DVText", 0x002B: "DHDVText"}


def walk_opcodes(data: bytes, rid: int) -> None:
    pic_size, top, left, bottom, right = struct.unpack_from(">Hhhhh", data, 0)
    pos = 10
    print(f"\n=== PICT {rid}: picSize field={pic_size} frame=({top},{left})-({bottom},{right}) "
          f"[{right - left}x{bottom - top}px] total_bytes={len(data)} ===")
    op_counts: dict[str, int] = {}
    while pos < len(data):
        op = _u16(data, pos)
        start = pos
        pos += 2
        if op == 0x00FF:
            print(f"  {start:5d}  0x{op:04X}  OpEndPic")
            break
        name = None
        length = None
        if op in FIXED:
            name, length = FIXED[op]
        elif op in REGION_OPS:
            name = REGION_OPS[op]
            length = _region_len(data, pos) if "Region" in name else _poly_len(data, pos)
        elif op in SAME_NOARG_OPS:
            name, length = SAME_NOARG_OPS[op], 0
        elif op in TEXT_OPS:
            name = TEXT_OPS[op]
            # point/dh/dv prefix varies; count byte is right before the text
            prefix = {0x0028: 4, 0x0029: 1, 0x002A: 1, 0x002B: 2}[op]
            count = data[pos + prefix]
            length = prefix + 1 + count
        elif op == 0x00A1:
            name, length = "LongComment", _long_comment_len(data, pos)
        elif op in BITMAP_OPS:
            bname, has_base, has_rgn = BITMAP_OPS[op]
            has_colortable = not has_base  # PackBits* carries a color table; Direct* doesn't
            header_len, row_bytes = _pixmap_bounds_len(data, pos, has_base, has_colortable)
            b_top, b_left, b_bottom, b_right = struct.unpack_from(">hhhh", data, pos + (4 if has_base else 0) + 2)
            scan_pos = pos + header_len
            rgn_len = 0
            if has_rgn:
                rgn_len = _region_len(data, scan_pos)
                if rgn_len % 2:  # regions are padded to an even length
                    rgn_len += 1
                scan_pos += rgn_len
            scan_len = _packbits_scanlines_len(data, scan_pos, b_top, b_left, b_bottom, b_right, row_bytes)
            length = header_len + rgn_len + scan_len
            name = f"{bname} (bounds {b_right - b_left}x{b_bottom - b_top}px, rowBytes={row_bytes}, {scan_len}B pixel data)"
        else:
            print(f"  {start:5d}  0x{op:04X}  ** unknown opcode, stopping walk (see raw dump for the rest) **")
            break
        print(f"  {start:5d}  0x{op:04X}  {name}  ({length}B)")
        key = name.split(" ")[0]
        op_counts[key] = op_counts.get(key, 0) + 1
        pos += length
        if pos % 2:  # opcodes are always word-aligned; pad a trailing odd byte
            pos += 1
    print(f"  -- opcode tally: {op_counts}")


def main() -> None:
    rez_path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/tmp/pict_dump.r")
    text = rez_path.read_text(encoding="mac_roman", errors="replace")
    resources = extract_resources(text)
    out_dir = Path(__file__).resolve().parent.parent / "extracted" / "res"
    out_dir.mkdir(parents=True, exist_ok=True)
    for rid in sorted(resources):
        raw = resources[rid]
        (out_dir / f"PICT_{rid}.bin").write_bytes(raw)
    print(f"Extracted {len(resources)} PICT resources: {sorted(resources)}")
    for rid in sorted(resources):
        try:
            walk_opcodes(resources[rid], rid)
        except Exception as e:
            print(f"\n=== PICT {rid}: FAILED to fully walk ({e}) ===")


if __name__ == "__main__":
    main()
