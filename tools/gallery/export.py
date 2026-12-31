"""Publish only reviewed views and essential PNG chunks, never a whole directory."""
import argparse
import binascii
import ipaddress
import json
from pathlib import Path
import re
import struct
import zlib

DOC_NETS = [ipaddress.ip_network(s) for s in (
    "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "2001:db8::/32")]
SIGNATURE = b"\x89PNG\r\n\x1a\n"


def check_inputs():
    by_os = {}
    for platform in ("macos", "windows"):
        raw = json.loads(Path(f"build/demo/{platform}.json").read_text(encoding="utf-8"))
        if raw["User"] != {"1": {"LoginName": "demo@example.invalid", "DisplayName": "模拟用户"}}:
            raise ValueError("Unexpected mock account")
        if raw["Health"] or set(raw["Peer"]) != {"peer", "phone", "lab", "tablet"}:
            raise ValueError("Unexpected mock network")
        display = raw["GalleryFiles"]
        if len(display) != 3 or any(
            not re.fullmatch(r"[\u4e00-\u9fff]{2,10}\.(jpg|pdf|zip)", entry["name"])
            or not 0 < entry["bytes"] <= 10 * 1024 * 1024 for entry in display
        ):
            raise ValueError("Unexpected sample list")
        known = set()
        for device in [raw["Self"], *raw["Peer"].values()]:
            name = device["HostName"]
            if not re.fullmatch(r"[a-z]+-(mac|pc|phone|lab|pad)-\d\d", name):
                raise ValueError("Unexpected mock hostname")
            if not re.fullmatch(name + r"\.demo-[a-f0-9]{4}\.example\.invalid\.", device["DNSName"]):
                raise ValueError("Unexpected mock domain")
            if len(device["TailscaleIPs"]) != 2:
                raise ValueError("Missing mock address")
            for value, cls in zip(device["TailscaleIPs"], (ipaddress.IPv4Address, ipaddress.IPv6Address)):
                addr = cls(value)
                if addr in known or not any(addr in network for network in DOC_NETS):
                    raise ValueError("Address must be unique and reserved for documentation")
                known.add(addr)
        by_os[platform] = raw
    if by_os["macos"]["GalleryFiles"] != by_os["windows"]["GalleryFiles"]:
        raise ValueError("Both platforms need the same example files")
    for left, right in (("macos", "windows"), ("windows", "macos")):
        for field in ("HostName", "DNSName", "TailscaleIPs", "OS"):
            if by_os[left]["Self"][field] != by_os[right]["Peer"]["peer"][field]:
                raise ValueError("Screenshots must show the same two computers")


def clean_png(data):
    if not data.startswith(SIGNATURE):
        raise ValueError("Invalid PNG")
    offset = len(SIGNATURE)
    output = bytearray(SIGNATURE)
    width = height = 0
    image = bytearray()
    while offset + 12 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, offset)
        end = offset + size + 12
        if end > len(data):
            raise ValueError("Truncated PNG")
        checksum = struct.unpack_from(">I", data, end-4)[0]
        if binascii.crc32(data[offset+4:end-4]) & 0xffffffff != checksum:
            raise ValueError("Damaged PNG")
        if kind == b"IHDR":
            width, height = struct.unpack_from(">II", data, offset+8)
            if not (320 <= width <= 4096 and 160 <= height <= 4096):
                raise ValueError("Unexpected image dimensions")
        if kind == b"IDAT":
            image.extend(data[offset+8:end-4])
        # Exclude text, EXIF, timestamps and ICC profiles.
        if kind in (b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND"):
            output.extend(data[offset:end])
        if kind == b"IEND":
            if not width or len(image) < 2500 or len(set(zlib.decompress(image))) < 16:
                raise ValueError("Blank or incomplete view")
            return output, width, height
        offset = end
    raise ValueError("Missing IEND")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=["macos", "windows"])
    parser.add_argument("--reference", action="store_true", help="Include the native 1x comparison")
    args = parser.parse_args()
    check_inputs()
    folder = Path("build/export")
    folder.mkdir(parents=True, exist_ok=args.reference)
    source = Path("build/reference" if args.reference else "build/gallery")
    for section in ("devices", "confirm", "retry"):
        name = f"{args.platform}-{section}.png"
        content, width, height = clean_png((source / name).read_bytes())
        if args.reference:
            name = "1x-" + name
        (folder / name).write_bytes(content)
        print(f"{name}  {width} × {height}  {len(content)} bytes")


if __name__ == "__main__":
    main()
