"""Create the two views of one fictional network. No network or host discovery."""
import argparse
import ipaddress
import json
from pathlib import Path
import random
import secrets

# Documentation prefixes only (RFC 5737 and RFC 3849).
TEST_NETS = ("192.0.2", "198.51.100", "203.0.113")
NAMES = ("atlas", "cobalt", "luna", "aurora", "cedar", "mango", "orbit",
         "harbor", "olive", "indigo", "canyon", "maple", "willow", "dune")
# Display metadata only. No corresponding files are created or opened.
FILES = (
    {"name": "海边的日落.jpg", "bytes": 1_572_864},
    {"name": "项目说明.pdf", "bytes": 524_288},
    {"name": "设计稿.zip", "bytes": 3_145_728},
)
MACHINES = (
    ("macos", "mac", "macOS"),
    ("windows", "pc", "windows"),
    ("phone", "phone", "iOS"),
    ("lab", "lab", "linux"),
    ("tablet", "pad", "iOS"),
)


def make_devices(rng):
    group = rng.randrange(0x1000, 0xffff)
    domain = f"demo-{group:04x}.example.invalid"
    nouns = rng.sample(NAMES, len(MACHINES))
    hosts = rng.sample(range(10, 240), len(MACHINES))
    devices = {}
    for (key, suffix, system), noun, host in zip(MACHINES, nouns, hosts):
        name = f"{noun}-{suffix}-{rng.randint(10, 99)}"
        ipv4 = ipaddress.IPv4Address(f"{rng.choice(TEST_NETS)}.{host}")
        ipv6 = ipaddress.IPv6Address(f"2001:db8:{group:x}::{rng.randrange(1,65536):x}:{host:x}")
        active = key in ("macos", "windows", "lab")
        devices[key] = {
            "UserID": 1, "HostName": name, "DNSName": f"{name}.{domain}.",
            "OS": system, "TailscaleIPs": [str(ipv4), str(ipv6)],
            "Online": key != "tablet", "Active": active,
            "TaildropTarget": 1, "ExitNodeOption": key == "lab",
            "CurAddr": f"{ipv4}:41641" if active else "",
            "RxBytes": rng.randrange(500_000, 9_000_000) if active else 0,
            "TxBytes": rng.randrange(500_000, 9_000_000) if active else 0,
        }
    return devices


def for_platform(devices, platform):
    peer = "windows" if platform == "macos" else "macos"
    others = {}
    for key, device in devices.items():
        if key == platform:
            continue
        role = "peer" if key == peer else key
        others[role] = dict(device, ID=role)
    return {
        "Version": "1.106.0-demo", "BackendState": "Running", "Health": [],
        "User": {"1": {"LoginName": "demo@example.invalid", "DisplayName": "模拟用户"}},
        "Self": dict(devices[platform], ID="self", Active=False, CurAddr=""),
        "Peer": others,
        "GalleryFiles": FILES,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, help="Use the same number for both runners")
    parser.add_argument("--out", type=Path, default=Path("build/demo"))
    args = parser.parse_args()
    seed = args.seed if args.seed is not None else secrets.randbits(62)
    inputs = make_devices(random.Random(seed))
    args.out.mkdir(exist_ok=True, parents=True)
    for platform in ("macos", "windows"):
        payload = for_platform(inputs, platform)
        (args.out / f"{platform}.json").write_text(
            json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
    print(f"Demo seed: {seed}")


if __name__ == "__main__":
    main()
