#!/usr/bin/env python3
"""
cicn_decode.py — decode classic Mac 'cicn' (color icon) resources to PNG.

Reads the resource fork of the original Blobs! app, extracts every 'cicn'
resource, decodes the PixMap + mask + color table into RGBA, and writes:

  assets/sprites/cicn_<id>.png     one transparent PNG per sprite
  assets/sprites/_contact_sheet.png  all sprites tiled, 4x, on a checker
  assets/sprites/manifest.json     id, size, bit depth, colors per sprite

No third-party deps — PNG is written with the stdlib zlib.

cicn layout (Inside Macintosh: Imaging With QuickDraw, "Color Icon"):
  PixMap  iconPMap   (50 bytes)   header for the color pixel data
  BitMap  iconMask   (14 bytes)   1-bit transparency mask
  BitMap  iconBMap   (14 bytes)   1-bit black & white fallback
  Handle  iconData   ( 4 bytes)   placeholder, ignored
  <mask data> <bw bitmap data> <color table> <pixmap data>
"""
import struct, zlib, json, os, sys

# ---------- resource fork parsing ----------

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

# ---------- cicn decoding ----------

def _bits(row, x, depth):
    """Read a `depth`-bit big-endian sample at column x from one packed row."""
    if depth == 8:
        return row[x]
    if depth == 4:
        return (row[x >> 1] >> 4) if x & 1 == 0 else (row[x >> 1] & 0xF)
    if depth == 2:
        return (row[x >> 2] >> (6 - 2 * (x & 3))) & 0x3
    if depth == 1:
        return (row[x >> 3] >> (7 - (x & 7))) & 0x1
    raise ValueError(f"unsupported pixel depth {depth}")

def decode_cicn(d):
    # iconPMap (PixMap) --------------------------------------------------
    pm_rowbytes = struct.unpack_from(">H", d, 4)[0] & 0x3FFF
    _, _, pm_h, pm_w = (lambda t, l, b, r: (t, l, b - t, r - l))(
        *struct.unpack_from(">hhhh", d, 6))
    depth = struct.unpack_from(">H", d, 32)[0]
    # iconMask (BitMap) at 50 --------------------------------------------
    mask_rowbytes = struct.unpack_from(">H", d, 54)[0]
    mt, ml, mb, mr = struct.unpack_from(">hhhh", d, 56)
    mask_h, mask_w = mb - mt, mr - ml
    # iconBMap (BitMap) at 64 --------------------------------------------
    bmap_rowbytes = struct.unpack_from(">H", d, 68)[0]
    bt, _, bb, _ = struct.unpack_from(">hhhh", d, 70)
    bmap_h = bb - bt
    # data section (skip 4-byte iconData handle placeholder at 78) -------
    off = 82
    mask = d[off: off + mask_rowbytes * mask_h]; off += mask_rowbytes * mask_h
    off += bmap_rowbytes * bmap_h                      # skip B&W bitmap
    # color table --------------------------------------------------------
    ct_size = struct.unpack_from(">h", d, off + 6)[0]; off += 8
    pal = {}
    for _ in range(ct_size + 1):
        value, r, g, b = struct.unpack_from(">HHHH", d, off); off += 8
        pal[value] = (r >> 8, g >> 8, b >> 8)
    pal_by_pos = list(pal.values())
    # pixel data ---------------------------------------------------------
    pm = d[off: off + pm_rowbytes * pm_h]

    def color(idx):
        if idx in pal:
            return pal[idx]
        return pal_by_pos[idx] if idx < len(pal_by_pos) else (0, 0, 0)

    rgba = bytearray(pm_w * pm_h * 4)
    for y in range(pm_h):
        prow = pm[y * pm_rowbytes:(y + 1) * pm_rowbytes]
        mrow = mask[y * mask_rowbytes:(y + 1) * mask_rowbytes] if y < mask_h else b""
        for x in range(pm_w):
            opaque = mrow and x < mask_w and _bits(mrow, x, 1)
            o = (y * pm_w + x) * 4
            if opaque:
                r, g, b = color(_bits(prow, x, depth))
                rgba[o:o + 4] = bytes((r, g, b, 255))
            # else stays 0,0,0,0 (transparent)
    return {"w": pm_w, "h": pm_h, "depth": depth, "rgba": bytes(rgba)}

def strip_border_bg(w, h, rgba, thresh=240):
    """Make the sprite's background transparent by flood-filling near-white
    OPAQUE pixels inward from the border. The original 32x32 blob tiles have an
    opaque white square behind them (they sat in the app's white board cells);
    this lifts that box while preserving the blob's *enclosed* white eyes, which
    the border flood never reaches. A no-op on already-transparent sprites."""
    from collections import deque

    def is_bg(i):
        return rgba[i + 3] != 0 and rgba[i] >= thresh and rgba[i + 1] >= thresh and rgba[i + 2] >= thresh

    seen = bytearray(w * h)
    q = deque()
    for x in range(w):
        q.append((x, 0)); q.append((x, h - 1))
    for y in range(h):
        q.append((0, y)); q.append((w - 1, y))
    while q:
        x, y = q.popleft()
        if x < 0 or x >= w or y < 0 or y >= h:
            continue
        cell = y * w + x
        if seen[cell]:
            continue
        seen[cell] = 1
        i = cell * 4
        if not is_bg(i):
            continue
        rgba[i + 3] = 0                      # background -> transparent
        q.append((x + 1, y)); q.append((x - 1, y))
        q.append((x, y + 1)); q.append((x, y - 1))
    return rgba


# ---------- PNG output ----------

def write_png(path, w, h, rgba):
    def chunk(typ, data):
        return (struct.pack(">I", len(data)) + typ + data +
                struct.pack(">I", zlib.crc32(typ + data) & 0xffffffff))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)  # 8-bit RGBA
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)                                    # filter: none
        raw += rgba[y * stride:(y + 1) * stride]
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
                chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))

def scale_nn(spr, s):
    w, h, src = spr["w"], spr["h"], spr["rgba"]
    dst = bytearray(w * s * h * s * 4)
    for y in range(h * s):
        sy = y // s
        for x in range(w * s):
            so = (sy * w + x // s) * 4
            do = (y * w * s + x) * 4
            dst[do:do + 4] = src[so:so + 4]
    return w * s, h * s, bytes(dst)

def contact_sheet(sprites, scale=4, cols=8, pad=6):
    cw = max(s["w"] for s in sprites) * scale + pad
    ch = max(s["h"] for s in sprites) * scale + pad
    rows = (len(sprites) + cols - 1) // cols
    W, H = cols * cw + pad, rows * ch + pad
    sheet = bytearray(W * H * 4)
    for i in range(W * H):                               # checker background
        x, y = i % W, i // W
        v = 210 if ((x // 8) + (y // 8)) & 1 else 240
        sheet[i * 4:i * 4 + 4] = bytes((v, v, v, 255))
    for i, spr in enumerate(sprites):
        sw, sh, sd = scale_nn(spr, scale)
        ox = pad + (i % cols) * cw + (cw - pad - sw) // 2
        oy = pad + (i // cols) * ch + (ch - pad - sh) // 2
        for y in range(sh):
            for x in range(sw):
                so = (y * sw + x) * 4
                if sd[so + 3] == 0:
                    continue                             # keep checker showing
                do = ((oy + y) * W + ox + x) * 4
                sheet[do:do + 4] = sd[so:so + 4]
    return W, H, bytes(sheet)

def top_colors(spr, k=4):
    freq = {}
    d = spr["rgba"]
    for i in range(0, len(d), 4):
        if d[i + 3]:
            c = (d[i], d[i + 1], d[i + 2])
            freq[c] = freq.get(c, 0) + 1
    ranked = sorted(freq.items(), key=lambda kv: -kv[1])
    return [("#%02x%02x%02x" % c, n) for c, n in ranked[:k]], sum(freq.values())

# ---------- main ----------

def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    rsrc = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        root, "extracted", "Blobs!", "Blobs!", "..namedfork", "rsrc")
    outdir = os.path.join(root, "game", "assets", "sprites")
    os.makedirs(outdir, exist_ok=True)

    res = parse_resource_fork(rsrc)
    cicns = res.get("cicn", [])
    print(f"Found {len(cicns)} cicn resources in {rsrc}\n")

    manifest, decoded = [], []
    sizes = {}
    for rid, data in sorted(cicns, key=lambda x: x[0]):
        try:
            spr = decode_cicn(data)
        except Exception as e:                           # noqa: keep going
            print(f"  cicn {rid}: DECODE FAILED ({e})")
            continue
        spr["rgba"] = bytes(strip_border_bg(spr["w"], spr["h"], bytearray(spr["rgba"])))
        write_png(os.path.join(outdir, f"cicn_{rid}.png"),
                  spr["w"], spr["h"], spr["rgba"])
        cols, opaque = top_colors(spr)
        decoded.append(spr)
        sizes[(spr["w"], spr["h"])] = sizes.get((spr["w"], spr["h"]), 0) + 1
        manifest.append({"id": rid, "w": spr["w"], "h": spr["h"],
                         "depth": spr["depth"], "opaque_px": opaque,
                         "top_colors": cols})

    if decoded:
        W, H, sheet = contact_sheet(decoded)
        write_png(os.path.join(outdir, "_contact_sheet.png"), W, H, sheet)
    json.dump(manifest, open(os.path.join(outdir, "manifest.json"), "w"), indent=2)

    print("Size distribution:")
    for (w, h), n in sorted(sizes.items()):
        print(f"  {w:>3}x{h:<3} : {n} sprite(s)")
    print(f"\nWrote {len(decoded)} PNGs + contact sheet + manifest to assets/sprites/")

if __name__ == "__main__":
    main()
