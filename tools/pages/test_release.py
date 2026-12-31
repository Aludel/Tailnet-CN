"""Small synthetic fixtures for the release-to-page boundary."""
import json
from copy import deepcopy
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

import build_site as site


class ReleaseTests(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.destination = Path(temp.name)
        self.tag = "v2.8.1"
        self.names = ["Tailnet-CN-2.8.1-" + value for value in site.PLATFORMS.values()]
        self.data = {1: b"Apple example", 2: b"Windows example"}
        rows = [sha256(self.data[i]).hexdigest() + "  " + name for i, name in enumerate(self.names, 1)]
        self.data[3] = ("\n".join(rows) + "\n").encode("ascii")
        self.release = {
            "id": 41, "tag_name": self.tag, "draft": False, "prerelease": False,
            "published_at": "2026-01-01T00:00:00Z",
            "assets": [
                {"id": i, "name": name, "state": "uploaded", "size": len(self.data[i]),
                 "browser_download_url": f"{site.WEB}/releases/download/{self.tag}/{name}",
                 "digest": "sha256:" + sha256(self.data[i]).hexdigest()}
                for i, name in enumerate([*self.names, site.SUMS], 1)
            ],
        }

    def stage(self):
        with patch.object(site, "get", side_effect=lambda path, size: self.data[int(path.split("/")[-1])]):
            return site.stage_release(self.destination, *site.release_info(self.release))

    def test_verified_bytes_and_manifest(self):
        digest = self.stage()
        raw = (self.destination / "manifest.json").read_bytes()
        self.assertEqual(digest, sha256(raw).hexdigest())
        manifest = json.loads(raw)
        self.assertEqual(manifest["tag"], self.tag)
        for i, key in enumerate(site.PLATFORMS, 1):
            item = manifest["files"][key]
            self.assertEqual(item["name"], self.names[i-1])
            self.assertEqual((self.destination / item["name"]).read_bytes(), self.data[i])
            self.assertEqual(item["size"], len(self.data[i]))
            self.assertEqual(item["sha256"], sha256(self.data[i]).hexdigest())

    def test_reject_draft_prerelease_and_non_version_tags(self):
        for changes in ({"draft": True}, {"prerelease": True}, {"published_at": None},
                        {"tag_name": "v2.8.1-rc.1"}, {"tag_name": "../current"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                site.release_info({**self.release, **changes})

    def test_require_complete_stable_assets(self):
        for change in ({"name": "Tailnet-CN-2.8.0-macOS-arm64.dmg"}, {"digest": None},
                       {"state": "starter"}, {"size": 0}, {"size": site.MAX_BYTES + 1},
                       {"browser_download_url": "https://example.invalid/unrelated"}):
            release = deepcopy(self.release)
            release["assets"][0].update(change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                site.release_info(release)
        assets = self.release["assets"]
        for group in (assets[1:], assets + [assets[0]]):
            with self.assertRaises(ValueError):
                site.release_info({**self.release, "assets": group})

    def test_reject_duplicate_malformed_missing_or_unrelated_rows(self):
        first, second = self.data[3].splitlines(keepends=True)
        _, files, _ = site.release_info(self.release)
        for invalid in (first, first + second + first, first + second[1:],
                        first + second.replace(b"2.8.1", b"2.8.0"), first + second + b"\n"):
            with self.assertRaises(ValueError):
                site.parse_checksums(invalid, files)

    def test_reject_truncation_and_same_length_mismatch_including_checksums(self):
        for i, original in list(self.data.items()):
            for damaged in (original[1:], b"!" + original[1:]):
                self.data[i] = damaged
                with self.subTest(asset=i), self.assertRaises(ValueError):
                    self.stage()
                self.assertFalse((self.destination / "manifest.json").exists())
            self.data[i] = original

    def test_reject_valid_asset_if_checksums_disagree(self):
        self.data[1] = b"Changed panel"
        self.release["assets"][0].update(size=len(self.data[1]), digest="sha256:" + sha256(self.data[1]).hexdigest())
        with self.assertRaisesRegex(ValueError, "does not match SHA256SUMS"):
            self.stage()

    def test_automatic_deploy_matches_main_tag_and_signal(self):
        event = self.destination / "event.json"
        comparison = {"base_commit": {"sha": "a" * 40}, "behind_by": 0, "status": "ahead"}
        with patch.dict(site.os.environ, GITHUB_EVENT_NAME="workflow_run", GITHUB_EVENT_PATH=str(event)):
            for tag, sha in [(self.tag, "a" * 40), ("v2.8.0", "a" * 40), (self.tag, "b" * 40)]:
                event.write_text(json.dumps({"workflow_run": {"display_title": tag, "head_sha": sha}}))
                with patch.object(site, "get", side_effect=[self.release, comparison]):
                    if (tag, sha) == (self.tag, "a" * 40):
                        self.assertEqual(site.snapshot()[2], self.tag)
                    else:
                        with self.assertRaises(ValueError):
                            site.snapshot()
            with patch.object(site, "get", side_effect=[self.release, {**comparison, "behind_by": 1}]):
                with self.assertRaisesRegex(ValueError, "on main"):
                    site.snapshot()
