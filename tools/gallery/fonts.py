"""Fetch two pinned Simplified Chinese fonts into the disposable Windows job."""
from hashlib import sha1
from pathlib import Path
from urllib.request import urlopen

REVISION = "165c01b46ea533872e002e0785ff17e44f6d97d8"
ROOT = f"https://raw.githubusercontent.com/notofonts/noto-cjk/{REVISION}/Sans/OTF/SimplifiedChinese/"
BLOBS = {
    "Regular": "dc15562470b4f842321894787a0d066879ccff8b",
    "Bold": "ff4c0450e8a5bf0290fbb6013a72dc61a10e8e56",
}


def main():
    destination = Path("build/fonts")
    destination.mkdir(parents=True, exist_ok=True)
    for weight, expected in BLOBS.items():
        name = f"NotoSansCJKsc-{weight}.otf"
        with urlopen(ROOT + name, timeout=90) as request:
            content = request.read(20_000_000)
        # Compare with the Git blob ID at the pinned revision.
        blob_id = sha1(b"blob %d\0" % len(content) + content).hexdigest()
        if expected != blob_id or not content.startswith(b"OTTO"):
            raise ValueError(f"Unexpected font data for {name}")
        (destination / name).write_bytes(content)


if __name__ == "__main__":
    main()
