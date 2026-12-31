"""Build a two-node mark with only the Python standard library.

All images are derived from geometry, never from an installed application.
"""
from functools import lru_cache
from math import hypot
from pathlib import Path
import argparse
import struct
import zlib


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data +
            struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff))


def rounded(x, y, size, radius):
    dx, dy = abs(x) - size + radius, abs(y) - size + radius
    return hypot(max(0, dx), max(0, dy)) + min(0, max(dx, dy)) - radius


def mark(x, y):
    # Two inset terminal nodes and their common diagonal connection.
    a, b = hypot(x+19, y-15), hypot(x-19, y+15)
    segment = min(1, max(0, ((x+19)*38-(y-15)*30)/2344))
    line = hypot(x+19-38*segment, y-15+30*segment)-4.1
    ring = min(abs(a-11.2), abs(b-11.2))-4.0
    return min(ring, max(line, 10-min(a, b)))


def coverage(distance, scale):
    return min(1.0, max(0.0, .5 - distance*scale))


def rgba(x, y, size, mode):
    scale = size / 100
    if not mode:
        alpha = coverage(rounded(x, y, 44, 20), scale)
        if not alpha:
            return (0, 0, 0, 0)
        t = (x+y+88) / 176
        bg = (41+22*t, 74+72*t, 183+54*t)
        ink = coverage(mark(x, y), scale)
        return (*(round(c+(255-c)*ink) for c in bg), round(alpha*255))
    theme, state = mode
    ink = 35 if theme == "light" else 245
    alpha = coverage(mark(x*.79, y*.79), scale/.79)
    if state == "off":
        alpha *= .52
    if state in ("login", "exit", "warning"):
        distance = hypot(x-27, y-24)
        if distance < 17:
            badge = {"login": (230, 160, 46), "exit": (67, 147, 255),
                     "warning": (234, 71, 77)}[state]
            return (*badge, round(255*coverage(distance-12, scale)))
    return (ink, ink, ink, round(alpha*255))


@lru_cache(None)
def png(size, mode=None):
    rows = bytearray()
    grid = [(i+.5)*100/size-50 for i in range(size)]
    for y in grid:
        rows.append(0)
        for x in grid:
            rows.extend(rgba(x, y, size, mode))
    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def ico(path, mode=None):
    sizes = (16, 20, 24, 32, 48, 64) if mode else (16, 24, 32, 48, 64, 128, 256)
    head = bytearray(struct.pack("<HHH", 0, 1, len(sizes)))
    data = bytearray()
    for n in sizes:
        image = png(n, mode)
        head.extend(struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32,
                                len(image), 6+16*len(sizes)+len(data)))
        data.extend(image)
    path.write_bytes(head + data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("windows", "macos"))
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    root = args.destination
    if args.platform == "macos":
        folder = root / "AppIcon.iconset"
        folder.mkdir(exist_ok=True, parents=True)
        for side in (16, 32, 128, 256, 512):
            for factor, tag in [(1, ""), (2, "@2x")]:
                name = f"icon_{side}x{side}{tag}.png"
                (folder / name).write_bytes(png(side*factor))
    else:
        root.mkdir(exist_ok=True, parents=True)
        ico(root / "TailnetCN.ico")
        for theme in ("light", "dark"):
            for state in ("on", "off", "exit", "warning", "login"):
                ico(root / f"tray-{theme}-{state}.ico", (theme,state))


if __name__ == "__main__":
    main()
