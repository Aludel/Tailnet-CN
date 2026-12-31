"""Stage only the latest published Tailnet CN release and reviewed web assets."""
import json
import os
import re
import shutil
from hashlib import sha256
from pathlib import Path
from string import Template
from urllib.error import URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

REPO = "Aludel/Tailnet-CN"
API = f"https://api.github.com/repos/{REPO}"
WEB = f"https://github.com/{REPO}"
ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "site"
DEST = ROOT / "build" / "pages"
PLATFORMS = {"macos": "macOS-arm64.dmg", "windows": "Windows-x64-Setup.exe"}
SUMS = "SHA256SUMS.txt"
MAX_BYTES = 50 * 1024 * 1024


class ReleaseRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        dest = urlsplit(newurl)
        if dest.scheme != "https" or dest.netloc not in {
            "release-assets.githubusercontent.com", "objects.githubusercontent.com"
        }:
            raise ValueError("Unexpected release asset redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def get(endpoint, size=None):
    accept = "application/octet-stream" if size else "application/vnd.github+json"
    request = Request(API + endpoint, headers={"Accept": accept, "User-Agent": "TailnetCN-Pages"})
    # GitHub may redirect asset downloads. Do not forward credentials to the CDN.
    request.add_unredirected_header("Authorization", "Bearer " + os.environ["GH_TOKEN"])
    with build_opener(ReleaseRedirect).open(request, timeout=60) as response:
        if response.status != 200:
            raise ValueError("Unexpected GitHub response")
        if size:
            return response.read(size + 1)
        return json.load(response)


def release_info(release):
    tag = release["tag_name"]
    if (release["draft"] is not False or release["prerelease"] is not False
            or not release["published_at"] or not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag)):
        raise ValueError("Expected a published stable version")
    files = {platform: f"Tailnet-CN-{tag[1:]}-{suffix}" for platform, suffix in PLATFORMS.items()}
    required = {SUMS, *files.values()}
    assets = {}
    for asset in release["assets"]:
        name = asset["name"]
        if (name not in required or name in assets or asset["state"] != "uploaded"
                or asset["browser_download_url"] != f"{WEB}/releases/download/{tag}/{name}"
                or type(asset["id"]) is not int or asset["id"] <= 0
                or type(asset["size"]) is not int or not 0 < asset["size"] <= (8192 if name == SUMS else MAX_BYTES)
                or not re.fullmatch("sha256:[a-f0-9]{64}", asset["digest"] or "")):
            raise ValueError("Unexpected, duplicate or incomplete release asset")
        assets[name] = (asset["id"], asset["size"], asset["digest"][7:])
    if assets.keys() != required:
        raise ValueError("Incomplete release")
    return tag, files, assets


def snapshot():
    release = get("/releases/latest")
    tag, files, assets = release_info(release)
    # Do not stage a tag from an unrelated branch, even on a manual re-run.
    comparison = get(f"/compare/{tag}...main?per_page=1")
    if comparison["behind_by"] or comparison["status"] not in ("ahead", "identical"):
        raise ValueError("The release must be on main")
    commit = comparison["base_commit"]["sha"]
    if os.environ["GITHUB_EVENT_NAME"] == "workflow_run":
        signal = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())["workflow_run"]
        if signal["head_sha"] != commit or signal["display_title"] != tag:
            raise ValueError("The release event does not match the latest stable tag and commit")
    return release["id"], commit, tag, files, assets


def download(asset):
    asset_id, size, digest = asset
    data = get(f"/releases/assets/{asset_id}", size)
    if len(data) != size or sha256(data).hexdigest() != digest:
        raise ValueError("Release asset size or digest mismatch")
    return data


def parse_checksums(data, files):
    checksums = {}
    for line in data.decode("ascii").splitlines():
        match = re.fullmatch(r"([a-fA-F0-9]{64})  (.+)", line)
        if not match or match[2] not in files.values() or match[2] in checksums:
            raise ValueError("Unexpected or duplicate SHA256SUMS entry")
        checksums[match[2]] = match[1].lower()
    if checksums.keys() != set(files.values()):
        raise ValueError("Missing SHA256SUMS entry")
    return checksums


def stage_release(destination, tag, files, assets):
    sums = download(assets[SUMS])
    expected = parse_checksums(sums, files)
    manifest = {"tag": tag, "files": {}}
    for platform, name in files.items():
        _, size, digest = assets[name]
        if digest != expected[name]:
            raise ValueError("Release digest does not match SHA256SUMS")
        data = download(assets[name])
        (destination / name).write_bytes(data)
        manifest["files"][platform] = {"name": name, "size": size, "sha256": digest}
        print(f"Verified {name} ({size} bytes) against GitHub and SHA256SUMS")
    (destination / SUMS).write_bytes(sums)
    raw = (json.dumps(manifest, indent=2) + "\n").encode("ascii")
    (destination / "manifest.json").write_bytes(raw)
    return sha256(raw).hexdigest()


def main():
    initial = snapshot()
    _, _, tag, files, assets = initial
    release_dir = DEST / "releases" / tag
    DEST.mkdir(parents=True, exist_ok=False)
    release_dir.mkdir(parents=True)
    manifest_digest = stage_release(release_dir, tag, files, assets)
    values = {"tag": tag, "manifest": manifest_digest, "repo": WEB}
    for platform, name in files.items():
        values[platform + "_size"] = f"{assets[name][1] / 1_000_000:.2f} MB"
        image = ROOT / "docs" / "images" / f"{platform}-devices.png"
        shutil.copyfile(image, DEST / image.name)
    for filename in ("mark.svg", "style.css", "download.js", "icons-license.txt"):
        source = SOURCE / filename
        shutil.copyfile(source, DEST / filename)
        values[filename.split(".")[0]] = filename + "?v=" + sha256(source.read_bytes()).hexdigest()[:16]
    markup = Template((SOURCE / "index.html").read_text(encoding="utf-8")).substitute(values)
    (DEST / "index.html").write_text(markup, encoding="utf-8")
    if initial != snapshot():
        raise ValueError("The release changed during the build")
    print(f"Staged {tag} from the latest published release")


if __name__ == "__main__":
    try:
        main()
    except URLError:
        raise SystemExit("Could not fetch the complete release from GitHub") from None
