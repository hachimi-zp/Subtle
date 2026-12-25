#!/usr/bin/env python3
"""Generate a clean, native-looking macOS AppIcon.icns for SubType using CoreGraphics via Swift or PNG."""
import struct
import zlib
import math
import subprocess
import tempfile
from pathlib import Path


def write_png(path: Path, width: int, height: int, rgba: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw_rows = bytearray()
    stride = width * 4
    for y in range(height):
        raw_rows.append(0)  # filter type 0
        raw_rows.extend(rgba[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw_rows), 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def rounded_rect_sdf(px: float, py: float, cx: float, cy: float, hw: float, hh: float, r: float) -> float:
    dx = abs(px - cx) - (hw - r)
    dy = abs(py - cy) - (hh - r)
    qx = max(dx, 0.0)
    qy = max(dy, 0.0)
    return math.hypot(qx, qy) + min(max(dx, dy), 0.0) - r


def render_icon(size: int) -> bytes:
    buf = bytearray(size * size * 4)
    s = float(size)
    cx = cy = s * 0.5
    pad = s * 0.08
    hw = hh = (s * 0.5) - pad
    radius = s * 0.21

    for y in range(size):
        py = y + 0.5
        t_y = y / max(1.0, s - 1.0)
        for x in range(size):
            px = x + 0.5
            d = rounded_rect_sdf(px, py, cx, cy, hw, hh, radius)
            if d > 1.2:
                continue

            alpha = max(0.0, min(1.0, 0.5 - d))

            # Deep cinema slate gradient
            r = 22.0 + (1.0 - t_y) * 20.0
            g = 27.0 + (1.0 - t_y) * 24.0
            b = 39.0 + (1.0 - t_y) * 32.0

            # Subtle inner highlight border
            if -2.2 * (s / 128.0) < d < 0.0:
                r = min(255.0, r + 26.0)
                g = min(255.0, g + 28.0)
                b = min(255.0, b + 36.0)

            # Soft ambient warm glow at bottom
            glow_dist = math.hypot((px - cx) / (s * 0.42), (py - s * 0.72) / (s * 0.26))
            if glow_dist < 1.0:
                gf = (1.0 - glow_dist) ** 2 * 0.22
                r = r * (1.0 - gf) + 255.0 * gf
                g = g * (1.0 - gf) + 210.0 * gf
                b = b * (1.0 - gf) + 110.0 * gf

            # Top muted Chinese-line bar (whisper silver)
            d_top = rounded_rect_sdf(px, py, cx, s * 0.40, s * 0.24, s * 0.042, s * 0.042)
            if d_top < 1.0:
                fa = max(0.0, min(1.0, 0.5 - d_top)) * 0.42
                r = r * (1.0 - fa) + 225.0 * fa
                g = g * (1.0 - fa) + 232.0 * fa
                b = b * (1.0 - fa) + 245.0 * fa

            # Bottom cinema subtitle pill container
            d_pill = rounded_rect_sdf(px, py, cx, s * 0.62, s * 0.30, s * 0.105, s * 0.065)
            if d_pill < 1.0:
                fa = max(0.0, min(1.0, 0.5 - d_pill)) * 0.26
                r = r * (1.0 - fa) + 255.0 * fa
                g = g * (1.0 - fa) + 255.0 * fa
                b = b * (1.0 - fa) + 255.0 * fa

            # Left white subtitle word segment
            d_en1 = rounded_rect_sdf(px, py, s * 0.36, s * 0.62, s * 0.10, s * 0.036, s * 0.036)
            if d_en1 < 1.0:
                fa = max(0.0, min(1.0, 0.5 - d_en1)) * 0.94
                r = r * (1.0 - fa) + 250.0 * fa
                g = g * (1.0 - fa) + 250.0 * fa
                b = b * (1.0 - fa) + 255.0 * fa

            # Right warm-gold highlighted idiomatic chunk
            d_en2 = rounded_rect_sdf(px, py, s * 0.61, s * 0.62, s * 0.12, s * 0.036, s * 0.036)
            if d_en2 < 1.0:
                fa = max(0.0, min(1.0, 0.5 - d_en2)) * 0.98
                r = r * (1.0 - fa) + 255.0 * fa
                g = g * (1.0 - fa) + 216.0 * fa
                b = b * (1.0 - fa) + 115.0 * fa

            idx = (y * size + x) * 4
            buf[idx] = int(max(0, min(255, r)))
            buf[idx + 1] = int(max(0, min(255, g)))
            buf[idx + 2] = int(max(0, min(255, b)))
            buf[idx + 3] = int(max(0, min(255, alpha * 255.0)))

    return bytes(buf)


def write_ico(path: Path, png_blobs: list[tuple[int, bytes]]) -> None:
    """Write a modern PNG-compressed Windows .ico containing multiple sizes."""
    header = struct.pack("<HHH", 0, 1, len(png_blobs))
    entries = bytearray()
    offset = 6 + 16 * len(png_blobs)
    for sz, blob in png_blobs:
        dim = 0 if sz >= 256 else sz
        entries.extend(struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(blob), offset))
        offset += len(blob)
    out = bytearray(header)
    out.extend(entries)
    for _, blob in png_blobs:
        out.extend(blob)
    path.write_bytes(bytes(out))


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    out_icns = root / "macos" / "Resources" / "AppIcon.icns"
    out_icns.parent.mkdir(parents=True, exist_ok=True)
    out_ico = root / "windows" / "Subtle.App" / "Resources" / "AppIcon.ico"
    out_ico.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "AppIcon.iconset"
        iconset.mkdir()
        specs = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
        ]
        cache: dict[int, bytes] = {}
        png_cache: dict[int, bytes] = {}
        for filename, sz in specs:
            if sz not in cache:
                cache[sz] = render_icon(sz)
            target = iconset / filename
            write_png(target, sz, sz, cache[sz])
            if sz not in png_cache:
                png_cache[sz] = target.read_bytes()

        # Generate Windows multi-res .ico (16, 32, 64, 128, 256)
        ico_blobs = [(sz, png_cache[sz]) for sz in (16, 32, 64, 128, 256)]
        write_ico(out_ico, ico_blobs)
        print(f"Generated {out_ico}")

        # Generate Android mipmap launcher icons (hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192)
        android_res = root / "android" / "app" / "src" / "main" / "res"
        android_specs = [
            ("mipmap-hdpi", 72),
            ("mipmap-xhdpi", 96),
            ("mipmap-xxhdpi", 144),
            ("mipmap-xxxhdpi", 192),
        ]
        for folder, sz in android_specs:
            mdir = android_res / folder
            mdir.mkdir(parents=True, exist_ok=True)
            rgba = render_icon(sz)
            write_png(mdir / "ic_launcher.png", sz, sz, rgba)
            write_png(mdir / "ic_launcher_round.png", sz, sz, rgba)
        print(f"Generated Android mipmap icons under {android_res}")

        # Generate macOS .icns when iconutil is present
        if subprocess.run(["which", "iconutil"], capture_output=True).returncode == 0:
            subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out_icns)], check=True)
            print(f"Generated {out_icns}")


if __name__ == "__main__":
    main()
