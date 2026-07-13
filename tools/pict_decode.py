#!/usr/bin/env python3
"""
pict_decode.py — decode the app's 6 'PICT' (splash/background) resources to PNG.

Phase 1b. tools/pict_dump.py's opcode walk showed all 6 resources share one
trivial, identical structure: VersionOp -> HeaderOp -> DefHilite -> Clip ->
DirectBitsRgn -> OpEndPic. Each is really just a single 16-bit-per-pixel
(1-5-5-5 RGB) direct bitmap, PackBits-compressed (packType 3), with a clip
region equal to the full frame (i.e. no actual clipping). No emulator route
needed -- this is a plain, decodable bitmap format, same spirit as cicn_decode.py.

Reads the resource fork directly (no DeRez step required), decodes each
PICT's DirectBitsRgn pixel data, and writes:

  game/assets/backgrounds/pict_<id>.png
  game/assets/backgrounds/manifest.json

No third-party deps — PNG is written with the stdlib zlib.
"""
import json
import os
import struct
import sys
import zlib

# ---------- resource fork parsing (same format cicn_decode.py reads) -------

def parse_resource_fork(path):
    d = open(path, "rb").read()
    if len(d) < 16:
        raise SystemExit(f"{path}: resource fork empty/missing "
                         f"({len(d)} bytes) — re-extract from Blobs.sit")
    data_off, map_off, data_len, map_len = struct.unpack(">IIII", d[:16])
    m = d[map_off:map_off + map_len]
    type_list_off = struct.unpack(">H", m[24:26])[0]
    tl = m[type_list_off:]
    ntypes = struct.unpack(">h", tl[:2])[0] + 1
    out, off = {}, 2
    for _ in range(ntypes):
        typ = tl[off:off + 4].decode("mac_roman")
        cnt = struct.unpack(">H", tl[off + 4:off + 6])[0] + 1
        ref_off = struct.unpack(">H", tl[off + 6:off + 8])[0]
        off += 8
        items = []
        for i in range(cnt):
            e = tl[ref_off + i * 12: ref_off + i * 12 + 12]
            rid = struct.unpack(">h", e[:2])[0]
            p = data_off + struct.unpack(">I", b"\x00" + e[5:8])[0]
            ln = struct.unpack(">I", d[p:p + 4])[0]
            items.append((rid, d[p + 4:p + 4 + ln]))
        out[typ] = items
    return out

# ---------- PackBits (Apple's classic run-length codec) --------------------
# For pixel sizes above 8 bits, QuickDraw's PackBits runs are counted in
# whole pixel-sized *units*, not individual bytes (confirmed by hand-tracing
# PICT 129's first row: as byte-wise runs it undershoots at 66/382 bytes and
# the final "literal" run reads off the end of the row; as 2-byte-unit runs
# -- 4 + 128 + 57 + 2 = 191 units * 2 bytes -- it lands on exactly 382).

def unpack_bits(data, pos, expected_len, unit_size=1):
    out = bytearray()
    while len(out) < expected_len:
        flag = data[pos]
        pos += 1
        if flag < 0x80:                       # literal run of flag+1 units
            n = flag + 1
            out += data[pos:pos + n * unit_size]
            pos += n * unit_size
        elif flag > 0x80:                     # repeat next unit (257-flag) times
            n = 257 - flag
            out += data[pos:pos + unit_size] * n
            pos += unit_size
        # flag == 0x80 is a documented no-op, nothing to emit
    if len(out) != expected_len:
        raise ValueError(f"PackBits row length mismatch: got {len(out)}, expected {expected_len}")
    return bytes(out), pos

# ---------- PICT decoding ---------------------------------------------------
# Opcode offsets are hardcoded rather than walked generically: pict_dump.py
# confirmed all 6 resources share this exact fixed opcode sequence, so a
# small strict parser (that raises loudly on any deviation) is simpler and
# safer than a full PICT interpreter for input we've already characterized.

def decode_pict(d):
    pic_size, top, left, bottom, right = struct.unpack_from(">Hhhhh", d, 0)
    pos = 10

    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x0011:
        raise ValueError(f"expected VersionOp at {pos}, got 0x{op:04X}")
    pos += 2 + 2

    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x0C00:
        raise ValueError(f"expected HeaderOp at {pos}, got 0x{op:04X}")
    pos += 2 + 24

    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x001E:
        raise ValueError(f"expected DefHilite at {pos}, got 0x{op:04X}")
    pos += 2

    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x0001:
        raise ValueError(f"expected Clip at {pos}, got 0x{op:04X}")
    pos += 2
    clip_len = struct.unpack_from(">H", d, pos)[0]
    pos += clip_len + (clip_len % 2)

    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x009B:
        raise ValueError(f"expected DirectBitsRgn at {pos}, got 0x{op:04X}")
    pos += 2

    pos += 4  # baseAddr placeholder (only meaningful at runtime)
    row_bytes = struct.unpack_from(">H", d, pos)[0] & 0x7FFF
    pos += 2
    b_top, b_left, b_bottom, b_right = struct.unpack_from(">hhhh", d, pos)
    pos += 8
    pm_version, pack_type = struct.unpack_from(">hh", d, pos)
    pos += 4
    pos += 4  # packSize
    pos += 8  # hRes, vRes
    pixel_type, pixel_size, cmp_count, cmp_size = struct.unpack_from(">hhhh", d, pos)
    pos += 8
    pos += 12  # planeBytes, pmTable, pmReserved

    if pixel_type != 16 or pixel_size != 16 or cmp_count != 3 or cmp_size != 5:
        raise ValueError(f"unsupported pixel format: type={pixel_type} size={pixel_size} "
                         f"cmpCount={cmp_count} cmpSize={cmp_size} (expected 1-5-5-5 RGB)")
    if pack_type != 3:
        raise ValueError(f"unsupported packType {pack_type} (expected 3, RLE for 16-bit)")

    pos += 8 + 8 + 2  # srcRect, dstRect, transfer mode

    rgn_len = struct.unpack_from(">H", d, pos)[0]
    pos += rgn_len + (rgn_len % 2)  # mask region for this blit == full bounds here; no extra masking needed

    w, h = b_right - b_left, b_bottom - b_top
    rgba = bytearray(w * h * 4)
    for y in range(h):
        if row_bytes > 250:
            n = struct.unpack_from(">H", d, pos)[0]
            pos += 2
        else:
            n = d[pos]
            pos += 1
        row, pos = unpack_bits(d, pos, row_bytes, unit_size=2)  # pixelSize==16, checked above
        for x in range(w):
            v = struct.unpack_from(">H", row, x * 2)[0]
            r5, g5, b5 = (v >> 10) & 0x1F, (v >> 5) & 0x1F, v & 0x1F
            o = (y * w + x) * 4
            rgba[o:o + 4] = bytes((r5 * 255 // 31, g5 * 255 // 31, b5 * 255 // 31, 255))

    if pos % 2:  # opcodes are always word-aligned; pad a trailing odd byte
        pos += 1
    op = struct.unpack_from(">H", d, pos)[0]
    if op != 0x00FF:
        raise ValueError(f"expected OpEndPic at {pos}, got 0x{op:04X} (pixel data may be misaligned)")

    return {"w": w, "h": h, "rgba": bytes(rgba)}

# ---------- PNG output (same minimal writer as cicn_decode.py) -------------

def write_png(path, w, h, rgba):
    def chunk(typ, data):
        return (struct.pack(">I", len(data)) + typ + data +
                struct.pack(">I", zlib.crc32(typ + data) & 0xffffffff))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)  # 8-bit RGBA
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)  # filter: none
        raw += rgba[y * stride:(y + 1) * stride]
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
                chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))

# ---------- main -------------------------------------------------------------

def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    rsrc = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        root, "extracted", "Blobs!", "Blobs!", "..namedfork", "rsrc")
    outdir = os.path.join(root, "game", "assets", "backgrounds")
    os.makedirs(outdir, exist_ok=True)

    res = parse_resource_fork(rsrc)
    picts = res.get("PICT", [])
    print(f"Found {len(picts)} PICT resources in {rsrc}\n")

    manifest = []
    for rid, data in sorted(picts, key=lambda x: x[0]):
        try:
            pic = decode_pict(data)
        except Exception as e:
            print(f"  PICT {rid}: DECODE FAILED ({e})")
            continue
        write_png(os.path.join(outdir, f"pict_{rid}.png"), pic["w"], pic["h"], pic["rgba"])
        manifest.append({"id": rid, "w": pic["w"], "h": pic["h"]})
        print(f"  PICT {rid}: {pic['w']}x{pic['h']} -> pict_{rid}.png")

    json.dump(manifest, open(os.path.join(outdir, "manifest.json"), "w"), indent=2)
    print(f"\nWrote {len(manifest)} PNGs + manifest to game/assets/backgrounds/")

if __name__ == "__main__":
    main()
